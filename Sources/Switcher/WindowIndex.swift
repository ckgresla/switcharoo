import AppKit
import ApplicationServices

/// The main thread owns the index. Slow apps cannot hold up the hotkey handler.
final class WindowIndex {
    static let shared = WindowIndex()
    struct Entry {
        let element: AXUIElement?
        var menuItem: AXUIElement? = nil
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
    private struct Surface {
        let id: CGWindowID
        let title: String
        let fillsDisplay: Bool
    }
    private var surfaces: [pid_t: [Surface]] = [:]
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
        // Prime WindowServer before AX so even a cold launch can reconcile Spaces.
        DispatchQueue.main.async {
            _ = self.rows()
            self.refresh()
        }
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
    func element(_ pid: pid_t, _ id: CGWindowID) -> AXUIElement? {
        guard let snap = snapshots[pid], !snap.app.isTerminated else { return nil }
        return snap.entries.first { $0.standard && $0.id == id }?.element
    }

    func menuItem(for row: WindowRecord) -> AXUIElement? {
        guard let snap = snapshots[row.pid], !snap.app.isTerminated else { return nil }
        return snap.entries.first { $0.id == row.windowID && $0.title == row.title }?.menuItem
    }

    private static func collect(_ pid: pid_t, previous: [Entry], surfaces: [Surface]) -> [Entry]? {
        guard var windows = axWindows(pid) else { return nil }
        // Activating either Space can hide the other window from all three
        // attributes. Recheck the actual elements, never just replay old titles.
        let listed = Set(windows)
        for old in previous where old.standard {
            if let element = old.element, !listed.contains(element) { windows.append(element) }
        }
        var visited = Set<CGWindowID>()
        var entries = [Entry]()
        for window in windows {
            AXUIElementSetMessagingTimeout(window, 0.08)
            guard let id = axID(window), visited.insert(id).inserted else { continue }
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
            entries.append(Entry(element: window, id: id, title: title, fullscreen: full, standard: standard))
        }
        // On a cold start the sibling may have never been an AX window here.
        // Match a native Window menu command only when the mapping is unique.
        let fullscreen = entries.contains { $0.standard && $0.fullscreen }
        let unresolved = surfaces.filter { !visited.contains($0.id) && (fullscreen || $0.fillsDisplay) }
        if !unresolved.isEmpty {
            let commands = axWindowMenu(pid)
            let known = Set(entries.map(\.title))
            let titles = commands.map(\.title).filter { !known.contains($0) }
            for surface in unresolved {
                guard let title = WindowEligibility.menuTitle(for: surface.title,
                    unresolved: unresolved.map(\.title), available: titles),
                    let command = commands.first(where: { $0.title == title }) else { continue }
                entries.append(Entry(element: nil, menuItem: command.item, id: surface.id, title: title,
                                     fullscreen: surface.fillsDisplay, standard: true))
            }
        }
        return entries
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
            let previous = snapshots[pid]?.entries ?? []
            let candidates = surfaces[pid] ?? []
            queue.addOperation {
                let entries = Self.collect(pid, previous: previous, surfaces: candidates)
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
                if entry.standard && entry.menuItem == nil && WindowEligibility.keepMissing(fullscreen: entry.fullscreen, age: now - snap.stamp) {
                    retained[pid, default: []].append(entry)
                }
            }
        }
        var seen = Set<CGWindowID>()
        var visible = [(Int, WindowRecord)]()
        var other = [pid_t: [WindowRecord]]()
        var provisional = [pid_t: (candidate: WindowEligibility.Candidate, title: String, order: Int)]()
        var represented = Set<pid_t>()
        var regularDocuments = Set<pid_t>()
        var fullscreenDocuments = Set<pid_t>()
        let displays = NSScreen.screens.map { $0.frame.size }
        surfaces.removeAll(keepingCapacity: true)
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
                if let entry, entry.menuItem == nil {
                    guard entry.standard else { continue }
                    if entry.fullscreen { fullscreenDocuments.insert(pid) }
                    else { regularDocuments.insert(pid) }
                } else {
                    let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
                    let size = CGSize(width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
                    let candidate = WindowEligibility.Candidate(id: id, size: size,
                        alpha: info[kCGWindowAlpha as String] as? Double ?? 1,
                        hasTitle: !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        onScreen: onScreen, fillsDisplay: displays.contains(size))
                    if candidate.eligible {
                        surfaces[pid, default: []].append(Surface(id: id, title: title, fillsDisplay: candidate.fillsDisplay))
                    }
                    // A titled display-sized window can be a separate Space
                    // even when this process already has a desktop window.
                    if let entry {
                        if entry.fullscreen { fullscreenDocuments.insert(pid) }
                        else { regularDocuments.insert(pid) }
                    } else if candidate.isFullscreenDocument {
                        fullscreenDocuments.insert(pid)
                    } else {
                        if candidate.preferred(over: provisional[pid]?.candidate) {
                            provisional[pid] = (candidate, title, order)
                        }
                        continue
                    }
                }
                item = row(app, id, entry?.title.nonEmpty ?? title)
            }
            seen.insert(id)
            represented.insert(pid)
            if onScreen { visible.append((order, item)) } else { other[pid, default: []].append(item) }
        }

        for (pid, fallback) in provisional {
            let missing = retained[pid] ?? []
            guard let app = lookup[pid], fallback.candidate.allowDesktopFallback(
                hasDesktop: regularDocuments.contains(pid) || missing.contains { !$0.fullscreen },
                hasFullscreen: fullscreenDocuments.contains(pid) || missing.contains { $0.fullscreen })
            else { continue }
            let item = row(app, fallback.candidate.id, fallback.title)
            if fallback.candidate.onScreen { visible.append((fallback.order, item)) }
            else { other[pid, default: []].append(item) }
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
