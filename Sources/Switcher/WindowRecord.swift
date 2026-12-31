import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Cross-Space activation MRU -------------------------------------------
// CGWindowList's z-order is only usable for the *current* Space:
// .optionOnScreenOnly is scoped to the active Space, not to "not covered up".
// On a normal Space that's fine — everything the user can switch to is right
// there, correctly z-ordered. Inside a fullscreen Space it collapses: exactly
// one window (the fullscreen app's own) carries usable MRU and every other
// window in the system falls into the unordered bucket, so the switcher loses
// its ordering precisely when you're in a fullscreen app. CoreGraphics has no
// cross-Space MRU to recover, so we track app activation ourselves and use it
// to rank anything that isn't on the current Space.
final class ActivationMRU {
    static let shared = ActivationMRU()
    /// Most-recently-activated first.
    private var pids: [pid_t] = []
    private let selfPid = ProcessInfo.processInfo.processIdentifier

    func start() {
        // Seed so ordering is sane before the user has switched at all. Only
        // the current frontmost app is known for certain; the rest self-corrects
        // as soon as the user starts switching.
        if let front = NSWorkspace.shared.frontmostApplication {
            touch(front.processIdentifier)
        }
        for a in NSWorkspace.shared.runningApplications
        where a.activationPolicy == .regular {
            let pid = a.processIdentifier
            if pid != selfPid, !pids.contains(pid) { pids.append(pid) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] n in
            guard
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication
            else { return }
            self?.touch(app.processIdentifier)
        }
    }

    /// Move a pid to the front of the MRU. Our own pid is never recorded —
    /// showing the panel activates switcharoo, and that must not displace the
    /// app the user was actually in.
    func touch(_ pid: pid_t) {
        guard pid != selfPid else { return }
        pids.removeAll { $0 == pid }
        pids.insert(pid, at: 0)
    }

    /// Lower is more recent. Unknown pids sort last.
    func rank(_ pid: pid_t) -> Int { pids.firstIndex(of: pid) ?? Int.max }
}

// MARK: - Window enumeration ---------------------------------------------------
struct WindowRecord {
    let windowID: CGWindowID
    let pid: pid_t
    let appName: String
    let title: String
    let icon: NSImage?
    var commandID: String? = nil
}

func isSystemHelperPath(_ path: String) -> Bool {
    // XPC services, app extensions, and PrivateFrameworks-hosted helpers
    // (e.g. WebThumbnailExtension) sometimes leak through the activation-policy
    // filter. These aren't user-switchable apps.
    return path.contains("/PrivateFrameworks/")
        || path.hasSuffix(".appex")
        || path.hasSuffix(".xpc")
        || path.contains(".xpc/")
        || path.contains(".appex/")
}

// MARK: - Filtering ------------------------------------------------------------
func filterWindows(_ rows: [WindowRecord], query: String) -> [WindowRecord] {
    if query.isEmpty { return rows }
    let q = query.lowercased()
    return rows.filter { ($0.appName + " " + $0.title).lowercased().contains(q) }
}
