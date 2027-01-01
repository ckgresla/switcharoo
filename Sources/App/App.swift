import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement

// MARK: - App ------------------------------------------------------------------
final class App: NSObject, NSApplicationDelegate, NSTextFieldDelegate {
    var panel: SwitcherPanel!
    var view: SwitcherView!
    var allRows: [WindowRecord] = []
    var matches: [WindowRecord] = []
    var pageStart = 0
    func page(_ filtered: [WindowRecord], at index: Int) {
        matches = filtered
        let cursor = max(0, min(filtered.count - 1, index))
        pageStart = cursor / DISPLAY_LIMIT * DISPLAY_LIMIT
        rows = Array(filtered.dropFirst(pageStart).prefix(DISPLAY_LIMIT))
        selected = cursor - pageStart
        view.rows = rows
        view.selected = selected
    }
    var rows: [WindowRecord] = []
    var selected: Int = 0
    let previousFocus = LauncherFocus()
    var quickMode: Bool = false  // true → "release Cmd to commit" flow
    var modifierMonitor: Any?
    var keyMonitor: Any?
    var searchHotkeys: [EventHotKeyRef] = []
    var searchShortcutIssue: String?
    var settingsMenuItem: NSMenuItem?
    var launcherMenuItem: NSMenuItem?
    /// Polls AX titles while the panel is visible so e.g. Spotify track
    /// changes appear live in the row without dismissing/reopening.
    var liveRefreshTimer: Timer?
    /// Drives ~30fps redraws during a "zlip" flash on title change.
    var flashAnimationTimer: Timer?
    /// Windows the user explicitly dismissed via Cmd+M / Cmd+H from the
    /// switcher, in dismissal order (oldest first, newest last). These are
    /// sunk to the bottom of the listing — most-recently-dismissed at the
    /// very bottom, since they're the least likely target on the next press.
    var dismissedWindowIDs: [CGWindowID] = []
    /// Pids whose terminate() / forceTerminate() we just called. Filtered out
    /// of the row list optimistically so the dying app disappears instantly,
    /// without waiting for macOS to actually kill the process.
    var terminatingPids: Set<pid_t> = []
    /// Mach-time deadline — ignore panel-resign-key dismissals until this
    /// passes. Set after hide/minimize/forceQuit so the panel stays open
    /// even though macOS shifts focus to the next .regular app.
    var ignoreResignKeyUntil: TimeInterval = 0

    /// External invocation: `open "switcharoo://show"` or `switcharoo://quick`. Lets
    /// other tools (Raycast Quicklinks, Alfred, BTT, shell scripts) trigger
    /// the panel without owning a hotkey. `switcharoo://snap` shows the panel
    /// and renders it to /tmp/switcharoo-ui.png — self-rendering needs no
    /// Screen Recording permission, handy for README screenshots.
    func application(_ sender: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "switcharoo" {
            switch url.host {
            case "show": show(startReversed: false, quick: false)
            case "quick": show(startReversed: false, quick: true)
            case "snap": snapPanel()
            case "login-on": setLaunchAtLogin(true)
            case "login-off": setLaunchAtLogin(false)
            default: WindowManager.shared.handleURL(url)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MenuShade.shared.showAll()
        MenuRecovery.shared.stop()
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        SwitcharooAppearance.saved.apply()
        guard !runDiagnostic() else { return }
        MenuRecovery.shared.start()
        ActivationMRU.shared.start()
        promptAX()
        WindowIndex.shared.start()
        installMenu()
        buildPanel()
        installHotkeys()
        installCmdTabTap()
        WindowManager.shared.start()
        LauncherController.shared.start()
        AppShortcuts.shared.start()
        Desktop.shared.start()
        updateShortcutMenu()
        _ = CountdownModel.shared

        NotificationCenter.default.addObserver(
            forName: .switcharooHotkey, object: nil, queue: .main
        ) { [weak self] n in
            self?.onHotkey(n)
        }

        // Clean up terminatingPids when the OS confirms the app actually died,
        // and re-render so the panel is up-to-date instantly.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] n in
            guard let self,
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else { return }
            self.terminatingPids.remove(app.processIdentifier)
            if self.panel.presented { self.refresh() }
        }

        // In quick mode, releasing Command commits the current selection —
        // the canonical Cmd-Tab feel. Called synchronously on the main runloop
        // so a fast tap commits without an extra runloop hop.
        modifierMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged]) { [weak self] ev in
            guard let self else { return ev }
            if self.panel.presented && self.quickMode
                && !AppShortcuts.shared.quickModifierHeld(ev.modifierFlags)
            {
                self.commit()
            }
            return ev
        }

        // Vim-style Ctrl+J / Ctrl+K to move down / up. Handled here rather
        // than via the text-field delegate so it works identically in search
        // mode (field editor has focus) and quick mode (panel has focus).
        // Returning nil swallows the event so Ctrl+J doesn't insert a newline
        // into the search field.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] ev in
            guard let self else { return ev }
            if AppShortcuts.shared.recording { return ev }
            if NSApp.keyWindow != nil, AppShortcuts.shared.matches(.settings, event: ev) {
                self.openPrefs(nil)
                return nil
            }
            if let window = NSApp.keyWindow, ev.window == nil || ev.window === window {
                if let explorer = (window as? ExplorerWindow)?.session, explorer.handle(ev) { return nil }
                if window === LauncherController.shared.panel {
                    let launcher = LauncherController.shared.model
                    if let explorer = launcher.explorer, explorer.handle(ev) { return nil }
                    if launcher.scope == .files, launcher.handleShortcut(ev) { return nil }
                }
            }
            guard self.panel.presented, let direction = ev.vimListMove else { return ev }
            self.cycle(reverse: direction < 0)
            return nil
        }
    }

}
