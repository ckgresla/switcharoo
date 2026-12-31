import AppKit
import ApplicationServices

/// The main thread owns the index. Slow apps cannot hold up the hotkey handler.
final class WindowIndex {
    static let shared = WindowIndex()
    struct Entry: Equatable {
        let id: CGWindowID
        let title: String
        let fullscreen: Bool
        let standard: Bool
    }
    struct Snapshot {
        let app: NSRunningApplication
        let entries: [Entry]
        let stamp: TimeInterval
    }
    private var snapshots: [pid_t: Snapshot] = [:]
    private var busy = Set<pid_t>()
    private let queue = OperationQueue()
    private init() {
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
    }
    private var apps: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated
                && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
                && !isSystemHelperPath($0.bundleURL?.path ?? "")
        }
    }
    func start() {
        refresh()
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification]
        {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.processIdentifier == ProcessInfo.processInfo.processIdentifier { return }
                self?.refresh(only: app?.processIdentifier)
            }
        }
    }
    private static func collect(_ pid: pid_t) -> [Entry]? {
        let reply = axQueryWindows(pid)
        guard let windows = reply.windows, !windows.isEmpty || !reply.hadUnresolvable else { return nil }
        return windows.compactMap { window, id in
            guard id != 0 else { return nil }
            AXUIElementSetMessagingTimeout(window, 0.08)
            func value(_ key: String) -> AnyObject? {
                var result: CFTypeRef?
                _ = AXUIElementCopyAttributeValue(window, key as CFString, &result)
                return result
            }
            return Entry(
                id: id, title: value(kAXTitleAttribute) as? String ?? "",
                fullscreen: value("AXFullScreen") as? Bool == true,
                standard: value(kAXSubroleAttribute) as? String == kAXStandardWindowSubrole)
        }
    }
    func refresh(only: pid_t? = nil) {
        guard AXIsProcessTrusted() else { return }
        snapshots = snapshots.filter { !$0.value.app.isTerminated }
        for app in apps {
            let pid = app.processIdentifier
            guard only == nil || only == pid, busy.insert(pid).inserted else { continue }
            queue.addOperation {
                let entries = Self.collect(pid)
                DispatchQueue.main.async {
                    self.busy.remove(pid)
                    guard !app.isTerminated, let entries else { return }
                    self.snapshots[pid] = Snapshot(app: app, entries: entries, stamp: CACurrentMediaTime())
                }
            }
        }
    }

    func rows() -> [WindowRecord] {
        let live = apps
        let lookup = Dictionary(uniqueKeysWithValues: live.map { ($0.processIdentifier, $0) })
        let now = CACurrentMediaTime()
        let recent = snapshots.filter { !$0.value.app.isTerminated && now - $0.value.stamp < 600 }
        var confirmed = [CGWindowID: Entry]()
        for snap in recent.values {
            for entry in snap.entries { confirmed[entry.id] = entry }
        }
        var seen = Set<CGWindowID>()
        var visible = [WindowRecord]()
        var other = [pid_t: [WindowRecord]]()
        let own = ProcessInfo.processInfo.processIdentifier
        func row(_ app: NSRunningApplication, _ id: CGWindowID, _ title: String) -> WindowRecord {
            WindowRecord(
                windowID: id, pid: app.processIdentifier, appName: app.localizedName ?? "Application",
                title: title, icon: app.icon)
        }
        // Only the on-screen query is in front-to-back order.
        for onScreen in [true, false] {
            let options: CGWindowListOption =
                onScreen ? [.optionOnScreenOnly, .excludeDesktopElements] : [.excludeDesktopElements]
            let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
            for info in list {
                guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                    let id = info[kCGWindowNumber as String] as? CGWindowID, id != 0,
                    info[kCGWindowLayer as String] as? Int == 0, !seen.contains(id)
                else { continue }
                let item: WindowRecord
                if pid == own, let window = ToolWindowHost.shared.nativeWindow(id) {
                    item = WindowRecord(
                        windowID: id, pid: pid, appName: "Switcharoo", title: window.title,
                        icon: NSApp.applicationIconImage)
                } else {
                    guard let app = lookup[pid] else { continue }
                    let title = info[kCGWindowName as String] as? String ?? ""
                    // Never suppress a newly created front window because the cache predates it.
                    if !onScreen, let snapshot = recent[pid], confirmed[id] == nil, now - snapshot.stamp < 1 {
                        continue
                    }
                    item = row(app, id, confirmed[id]?.title.nonEmpty ?? title)
                }
                seen.insert(id)
                if onScreen { visible.append(item) } else { other[pid, default: []].append(item) }
            }
        }
        var result = visible
        var represented = Set(visible.map(\.pid))
        result += other[own] ?? []
        for app in live.sorted(by: {
            ActivationMRU.shared.rank($0.processIdentifier) < ActivationMRU.shared.rank($1.processIdentifier)
        }) {
            let pid = app.processIdentifier
            let offscreen = other[pid] ?? []
            result += offscreen
            if !offscreen.isEmpty { represented.insert(pid) }
            // Fullscreen Spaces can omit a window from *both* CG lists.
            if let snap = recent[pid], now - snap.stamp < 2 {
                for e in snap.entries where (e.fullscreen || e.standard) && seen.insert(e.id).inserted {
                    result.append(row(app, e.id, e.title))
                    represented.insert(pid)
                }
            }
            if !represented.contains(pid) { result.append(row(app, 0, "")) }
        }
        let meaningful = Set(result.filter { !$0.title.isEmpty || confirmed[$0.windowID] != nil }.map(\.pid))
        var blank = Set<pid_t>()
        return result.filter {
            if !$0.title.isEmpty || confirmed[$0.windowID] != nil { return true }
            return !meaningful.contains($0.pid) && blank.insert($0.pid).inserted
        }
    }
}
extension String {
    fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}

func listWindows() -> [WindowRecord] { WindowIndex.shared.rows() }
