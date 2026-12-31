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
    private var icons: [pid_t: (NSRunningApplication, NSImage)] = [:]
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
        // Prime WindowServer and AppKit metadata after startup, before a hotkey.
        DispatchQueue.main.async { _ = self.rows() }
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
        guard let windows = axWindows(pid), !windows.isEmpty else { return nil }
        var entries = [Entry]()
        for window in windows {
            AXUIElementSetMessagingTimeout(window, 0.08)
            guard let id = axID(window) else { continue }
            let values = axValues(window, [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute,
                "AXFullScreen", kAXMainAttribute, kAXCloseButtonAttribute, kAXMinimizeButtonAttribute])
            guard let role = values[kAXRoleAttribute] as? String else { continue }
            let title = values[kAXTitleAttribute] as? String ?? ""
            let full = values["AXFullScreen"] as? Bool == true
            let standard = WindowEligibility.document(role: role, subrole: values[kAXSubroleAttribute] as? String,
                fullscreen: full, main: values[kAXMainAttribute] as? Bool == true,
                hasTitle: !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                hasControls: values[kAXCloseButtonAttribute] != nil || values[kAXMinimizeButtonAttribute] != nil)
            entries.append(Entry(id: id, title: title, fullscreen: full, standard: standard))
        }
        return entries.isEmpty ? nil : entries
    }
    func refresh(only: pid_t? = nil) {
        guard AXIsProcessTrusted() else { return }
        icons = icons.filter { !$0.value.0.isTerminated }
        snapshots = snapshots.filter { !$0.value.app.isTerminated }
        for app in apps {
            let pid = app.processIdentifier
            guard only == nil || only == pid, busy.insert(pid).inserted else { continue }
            if icons[pid] == nil, let icon = app.icon { icons[pid] = (app, icon) }
            if only == nil, let snap = snapshots[pid], CACurrentMediaTime() - snap.stamp < 0.32 {
                busy.remove(pid)
                continue
            }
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
        var confirmed = [pid_t: [CGWindowID: Entry]]()
        var hasDocuments = Set<pid_t>()
        for (pid, snap) in recent {
            for entry in snap.entries {
                confirmed[pid, default: [:]][entry.id] = entry
                if entry.standard { hasDocuments.insert(pid) }
            }
        }
        var seen = Set<CGWindowID>()
        var visible = [WindowRecord]()
        var other = [pid_t: [WindowRecord]]()
        let own = ProcessInfo.processInfo.processIdentifier
        func row(_ app: NSRunningApplication, _ id: CGWindowID, _ title: String) -> WindowRecord {
            let pid = app.processIdentifier
            if icons[pid]?.0 != app, let icon = app.icon { icons[pid] = (app, icon) }
            return WindowRecord(
                windowID: id, pid: app.processIdentifier, appName: app.localizedName ?? "Application",
                title: title, icon: icons[pid]?.1)
        }
        // A single ordered WindowServer snapshot contains both sets. Preserve
        // relative visible z-order and group the rest by activation recency.
        let list = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in list {
            guard info[kCGWindowLayer as String] as? Int == 0,
                let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                let id = info[kCGWindowNumber as String] as? CGWindowID, id != 0,
                !seen.contains(id) else { continue }
            let onScreen = info[kCGWindowIsOnscreen as String] as? Bool == true
            let item: WindowRecord
            if pid == own, let window = ToolWindowHost.shared.nativeWindow(id) {
                item = WindowRecord(windowID: id, pid: pid, appName: "Switcharoo", title: window.title,
                                    icon: NSApp.applicationIconImage)
            } else {
                guard let app = lookup[pid] else { continue }
                let title = info[kCGWindowName as String] as? String ?? ""
                let entry = confirmed[pid]?[id]
                if let entry {
                    guard entry.standard else { continue }
                } else {
                    let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
                    let size = CGSize(width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
                    guard WindowEligibility.unconfirmed(size: size,
                        alpha: info[kCGWindowAlpha as String] as? Double ?? 1,
                        hasTitle: !title.isEmpty, hasDocuments: hasDocuments.contains(pid),
                        fresh: recent[pid].map { now - $0.stamp < 1 } ?? false, onScreen: onScreen)
                    else { continue }
                }
                item = row(app, id, entry?.title.nonEmpty ?? title)
            }
            seen.insert(id)
            if onScreen { visible.append(item) } else { other[pid, default: []].append(item) }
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
            if let snap = recent[pid] {
                for e in snap.entries where e.standard
                    && WindowEligibility.keepMissing(fullscreen: e.fullscreen, age: now - snap.stamp)
                    && seen.insert(e.id).inserted {
                    result.append(row(app, e.id, e.title))
                    represented.insert(pid)
                }
            }
            if !represented.contains(pid), recent[pid] == nil || hasDocuments.contains(pid) {
                result.append(row(app, 0, ""))
            }
        }
        let meaningful = Set(result.filter { !$0.title.isEmpty || confirmed[$0.pid]?[$0.windowID] != nil }.map(\.pid))
        var blank = Set<pid_t>()
        return result.filter {
            if !$0.title.isEmpty || confirmed[$0.pid]?[$0.windowID] != nil { return true }
            return !meaningful.contains($0.pid) && blank.insert($0.pid).inserted
        }
    }
}
extension String {
    fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}

func listWindows() -> [WindowRecord] { WindowIndex.shared.rows() }
