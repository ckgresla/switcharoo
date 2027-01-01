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
    private var runningApps: [NSRunningApplication]?
    private var runningObserver: NSKeyValueObservation?
    private let queue = OperationQueue()
    private init() {
        queue.maxConcurrentOperationCount = 4
        queue.qualityOfService = .userInitiated
    }
    private var apps: [NSRunningApplication] {
        if let runningApps { return runningApps.filter { !$0.isTerminated } }
        let result = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated
                && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
                && !isSystemHelperPath($0.bundleURL?.path ?? "")
        }
        if runningObserver != nil { runningApps = result }
        return result
    }
    func start() {
        runningObserver = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.runningApps = nil }
        }
        refresh()
        // Prime WindowServer and AppKit metadata after startup, before a hotkey.
        DispatchQueue.main.async { _ = self.rows() }
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification]
        {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.processIdentifier == ProcessInfo.processInfo.processIdentifier { return }
                self?.runningApps = nil
                self?.refresh(only: app?.processIdentifier)
            }
        }
    }
    private static func collect(_ pid: pid_t) -> [Entry]? {
        guard let windows = axWindows(pid) else { return nil }
        if windows.isEmpty { return [] }
        var entries = [Entry]()
        for window in windows {
            AXUIElementSetMessagingTimeout(window, 0.08)
            guard let id = axID(window) else { continue }
            let values = axValues(window, [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute,
                "AXFullScreen", kAXMainAttribute, kAXCloseButtonAttribute, kAXMinimizeButtonAttribute])
            guard let role = values[kAXRoleAttribute] as? String else { continue }
            let title = values[kAXTitleAttribute] as? String ?? ""
            let full = values["AXFullScreen"] as? Bool == true
            let subrole = values[kAXSubroleAttribute] as? String
            let main = values[kAXMainAttribute] as? Bool == true
            let hasTitle = !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let controls = values[kAXCloseButtonAttribute] != nil || values[kAXMinimizeButtonAttribute] != nil
            let standard = WindowEligibility.document(role: role, subrole: subrole, fullscreen: full,
                main: main, hasTitle: hasTitle, hasControls: controls)
                || (role == kAXWindowRole && WindowEligibility.switchableDialog(
                    subrole: subrole, main: main, hasTitle: hasTitle, hasControls: controls))
            entries.append(Entry(id: id, title: title, fullscreen: full, standard: standard))
        }
        return entries.isEmpty ? nil : entries
    }
    func refresh(only: pid_t? = nil) {
        guard AXIsProcessTrusted() else { return }
        icons = icons.filter { !$0.value.0.isTerminated }
        snapshots = snapshots.filter { !$0.value.app.isTerminated }
        let now = CACurrentMediaTime()
        for app in apps {
            let pid = app.processIdentifier
            guard only == nil || only == pid else { continue }
            if only == nil, let snap = snapshots[pid], now - snap.stamp < 0.32 { continue }
            guard busy.insert(pid).inserted else { continue }
            if icons[pid] == nil, let icon = app.icon { icons[pid] = (app, icon) }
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
        var retained = [pid_t: [Entry]]()
        for (pid, snap) in recent {
            for entry in snap.entries {
                confirmed[pid, default: [:]][entry.id] = entry
                if entry.standard && WindowEligibility.keepMissing(fullscreen: entry.fullscreen, age: now - snap.stamp) {
                    retained[pid, default: []].append(entry)
                }
            }
        }
        var seen = Set<CGWindowID>()
        var visible = [(Int, WindowRecord)]()
        var other = [pid_t: [WindowRecord]]()
        var provisional = [pid_t: (candidate: WindowEligibility.Candidate, title: String, order: Int)]()
        var represented = Set<pid_t>()
        let displays = NSScreen.screens.map { $0.frame.size }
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
        for (order, info) in list.enumerated() {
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
                    guard retained[pid] == nil, !represented.contains(pid) else { continue }
                    let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
                    let size = CGSize(width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
                    let candidate = WindowEligibility.Candidate(id: id, size: size,
                        alpha: info[kCGWindowAlpha as String] as? Double ?? 1,
                        hasTitle: !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        onScreen: onScreen, fillsDisplay: displays.contains(size))
                    if candidate.preferred(over: provisional[pid]?.candidate) {
                        provisional[pid] = (candidate, title, order)
                    }
                    continue
                }
                item = row(app, id, entry?.title.nonEmpty ?? title)
            }
            seen.insert(id)
            represented.insert(pid)
            if onScreen { visible.append((order, item)) } else { other[pid, default: []].append(item) }
        }

        for (pid, fallback) in provisional where !represented.contains(pid) {
            guard let app = lookup[pid] else { continue }
            let item = row(app, fallback.candidate.id, fallback.title)
            if fallback.candidate.onScreen { visible.append((fallback.order, item)) }
            else { other[pid] = [item] }
            represented.insert(pid)
        }
        var result = visible.sorted { $0.0 < $1.0 }.map(\.1)
        result += other[own] ?? []
        for app in live.sorted(by: {
            ActivationMRU.shared.rank($0.processIdentifier) < ActivationMRU.shared.rank($1.processIdentifier)
        }) {
            let pid = app.processIdentifier
            result += other[pid] ?? []
            // Other Spaces can omit fullscreen documents from WindowServer.
            for entry in retained[pid] ?? [] where seen.insert(entry.id).inserted {
                result.append(row(app, entry.id, entry.title))
                represented.insert(pid)
            }
            // An AX reply containing only panels is not evidence that the app
            // is closed. Keep exactly one activation target when no window wins.
            if !represented.contains(pid) { result.append(row(app, 0, "")) }
        }
        return result
    }
}
extension String {
    fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}

func listWindows() -> [WindowRecord] { WindowIndex.shared.rows() }
