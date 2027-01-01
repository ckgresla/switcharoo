import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement

extension App {
    // MARK: Window management actions ------------------------------------------

    private func axWindowFor(_ r: WindowRecord) -> AXUIElement? {
        axWindow(r.pid, r.windowID)
    }

    private func selectedRecord() -> WindowRecord? {
        guard selected >= 0, selected < rows.count, rows[selected].commandID == nil else { return nil }
        return rows[selected]
    }

    /// Append a windowID to the dismissed list, removing any prior occurrence
    /// so it lands at the end (most-recently-dismissed).
    private func markDismissed(_ wid: CGWindowID) {
        // 0 is the app-level sentinel and is shared by every windowless app, so
        // recording it would sink unrelated apps to the bottom together.
        guard wid != 0 else { return }
        dismissedWindowIDs.removeAll(where: { $0 == wid })
        dismissedWindowIDs.append(wid)
    }

    /// Move windows whose IDs are in dismissedWindowIDs to the end of the
    /// list, preserving dismissal order (oldest dismissed first, newest last).
    private func sortDismissedToBottom(_ rs: [WindowRecord]) -> [WindowRecord] {
        guard !dismissedWindowIDs.isEmpty else { return rs }
        let dismissedSet = Set(dismissedWindowIDs)
        var nondismissed: [WindowRecord] = []
        var dismissed: [WindowRecord] = []
        for r in rs {
            if dismissedSet.contains(r.windowID) { dismissed.append(r) } else { nondismissed.append(r) }
        }
        // Sort the dismissed group by their position in dismissedWindowIDs —
        // earlier-dismissed first, so most-recently-dismissed lands at the very bottom.
        let order: [CGWindowID: Int] = Dictionary(
            uniqueKeysWithValues: dismissedWindowIDs.enumerated().map { ($0.element, $0.offset) })
        dismissed.sort { (order[$0.windowID] ?? .max) < (order[$1.windowID] ?? .max) }
        return nondismissed + dismissed
    }

    @objc func minimizeHighlighted(_ sender: Any?) {
        guard panel?.presented == true else {
            NSApp.keyWindow?.miniaturize(nil)
            return
        }
        guard let r = selectedRecord() else { return }
        if r.pid == ProcessInfo.processInfo.processIdentifier,
            let own = ToolWindowHost.shared.nativeWindow(r.windowID)
        {
            own.miniaturize(nil)
            markDismissed(r.windowID)
            keepPanelOpen()
            refresh()
            return
        }
        guard let win = axWindowFor(r) else { return }
        AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
        markDismissed(r.windowID)
        keepPanelOpen()
        refresh()
    }

    @objc func openPrefs(_ sender: Any?) { LauncherController.shared.showSettings() }
    @objc func openLauncher(_ sender: Any?) { LauncherController.shared.toggle() }

    @objc func handleQuit(_ sender: Any?) {
        handleCommandQ(in: NSApp.keyWindow)
    }

    // Only the explicit status menu command should quit the background app.
    func handleCommandQ(in window: NSWindow?) {
        if let window, window !== panel {
            if window === LauncherController.shared.panel {
                LauncherController.shared.dismiss(restoreFocus: true, suspend: true)
            } else if window.styleMask.contains(.closable), window.attachedSheet == nil {
                window.performClose(nil)
            }
            return
        }
        guard panel?.presented == true, let r = selectedRecord() else { return }
        if r.pid == ProcessInfo.processInfo.processIdentifier {
            guard let own = ToolWindowHost.shared.nativeWindow(r.windowID) else { return }
            own.performClose(nil)
        } else {
            markTerminating(r.pid)
            _ = NSRunningApplication(processIdentifier: r.pid)?.terminate()
        }
        keepPanelOpen()
        refresh()
    }

    /// Optimistically treat a pid as gone. If the actual terminate ends up
    /// refusing (e.g. unsaved-work prompt), we clear the mark after a few
    /// seconds so the app reappears in the list.
    private func markTerminating(_ pid: pid_t) {
        terminatingPids.insert(pid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            self?.terminatingPids.remove(pid)
            if self?.panel.presented == true { self?.refresh() }
        }
    }

    @objc func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        setLaunchAtLogin(SMAppService.mainApp.status != .enabled)
        sender.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
    }

    func setLaunchAtLogin(_ on: Bool) {
        let svc = SMAppService.mainApp
        do {
            if on {
                if svc.status != .enabled { try svc.register() }
            } else if svc.status == .enabled {
                try svc.unregister()
            }
            switcharooLog("Launch at Login → \(svc.status == .enabled ? "enabled" : "disabled")")
        } catch {
            switcharooLog("setLaunchAtLogin(\(on)) failed: \(error)")
        }
    }

    @objc func hideHighlighted(_ sender: Any?) {
        guard panel?.presented == true else {
            NSApp.hide(nil)
            return
        }
        guard let r = selectedRecord() else { return }
        // Hide affects the entire app — mark every window for that pid.
        for wid in allRows.filter({ $0.pid == r.pid }).map(\.windowID) {
            markDismissed(wid)
        }
        _ = NSRunningApplication(processIdentifier: r.pid)?.hide()
        keepPanelOpen()
        refresh()
    }

    @objc func forceQuitHighlighted(_ sender: Any?) {
        guard panel?.presented == true else { return }
        guard let r = selectedRecord() else { return }
        if r.pid == ProcessInfo.processInfo.processIdentifier {
            guard let own = ToolWindowHost.shared.nativeWindow(r.windowID) else { return }
            own.performClose(nil)
            keepPanelOpen()
            refresh()
            return
        }
        markTerminating(r.pid)
        _ = NSRunningApplication(processIdentifier: r.pid)?.forceTerminate()
        keepPanelOpen()
        refresh()
    }

    /// Re-claim focus after an action that hides/minimizes another app. We
    /// (1) use the deprecated `ignoringOtherApps` activate — the modern API
    /// won't steal focus from a .regular app to an .accessory one — and
    /// (2) set a suppression window so the resignKey observer re-activates
    /// us if macOS yanks focus away again post-action.
    private func keepPanelOpen() {
        ignoreResignKeyUntil = CACurrentMediaTime() + 0.8
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        if !quickMode { panel.makeFirstResponder(view.searchField) }
    }

    /// Re-fetch windows and re-apply the current query. Used after a window
    /// management action so the list reflects the new state.
    func refresh() {
        if view.searchField.stringValue.hasPrefix(">") {
            applyQuery(view.searchField.stringValue)
            return
        }
        let raw = listWindows().filter { !terminatingPids.contains($0.pid) }
        allRows = sortDismissedToBottom(raw)
        let q = view.searchField.stringValue
        let filtered = filterWindows(allRows, query: q)
        page(filtered, at: pageStart + selected)
        sizeAndPosition()
        view.needsDisplay = true
    }

    func promptAX() {
        let opts: CFDictionary = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    func buildPanel() {
        view = SwitcherView(frame: NSRect(x: 0, y: 0, width: 720, height: 200))
        view.searchField.delegate = self
        panel = SwitcherPanel(
            contentRect: view.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.contentView = view
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.acceptsMouseMovedEvents = true  // for hover-to-highlight

        // Dismiss when the panel loses key focus (user clicked outside, or
        // activated another app via the dock / Cmd-Tab / Spotlight). We do NOT
        // dismiss if our own app is still active — that means focus moved to
        // another window of ours (e.g. Preferences) or to a brief internal
        // field-editor shuffle, neither of which should kill the panel.
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel, queue: .main
        ) { [weak self] _ in
            guard let self, self.panel.presented else { return }
            // Defer one tick so NSApp.isActive reflects the post-event state.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.panel.presented else { return }
                // During the suppression window (right after a management
                // action), aggressively re-steal focus so keystrokes go
                // back to the panel, not the newly-frontmost app.
                if CACurrentMediaTime() < self.ignoreResignKeyUntil {
                    NSApp.activate(ignoringOtherApps: true)
                    self.panel.makeKeyAndOrderFront(nil)
                    if !self.quickMode {
                        self.panel.makeFirstResponder(self.view.searchField)
                    }
                    return
                }
                if NSApp.isActive { return }
                switcharooLog(
                    "resignKey: auto-dismissing panel — frontmost=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")"
                )
                self.dismissPanel()
            }
        }
    }

    func onHotkey(_ n: Notification) {
        let id = (n.userInfo?["id"] as? UInt32) ?? HK_FORWARD
        let quick = (id == HK_QUICK_FORWARD || id == HK_QUICK_REVERSE)
        let reverse = (id == HK_REVERSE || id == HK_QUICK_REVERSE)
        switcharooLog("onHotkey id=\(id) quick=\(quick) reverse=\(reverse) wasVisible=\(panel.presented)")
        if !panel.presented {
            show(startReversed: reverse, quick: quick)
        } else {
            cycle(reverse: reverse)
        }
    }

    func show(startReversed: Bool, quick: Bool = false) {
        if !panel.presented {
            let launcher = LauncherController.shared
            if launcher.isVisible {
                previousFocus.inherit(from: launcher.previousFocus)
            } else {
                previousFocus.capture(fallbackPID: WindowManager.shared.lastExternalPID)
            }
        }
        LauncherController.shared.dismiss()
        quickMode = quick
        view.quickMode = quick
        view.refreshThemeColors()

        let raw = listWindows().filter { !terminatingPids.contains($0.pid) }
        allRows = sortDismissedToBottom(raw)
        view.searchField.stringValue = ""
        view.query = ""
        view.axTrusted = AXIsProcessTrusted()
        page(allRows, at: startReversed ? allRows.count - 1 : 1)
        sizeAndPosition()
        view.needsDisplay = true
        let sourceApp = NSWorkspace.shared.frontmostApplication
        NSApp.activate()
        panel.revealWindow(key: true)
        // In search mode, focus the text field. In quick mode, don't — there's
        // no field to type into, and panel itself receives Tab via the hotkey.
        if !quick { panel.makeFirstResponder(view.searchField) }
        switcharooLog(
            "show: quick=\(quick) rows=\(rows.count) selected=\(selected) sourceApp=\(sourceApp?.localizedName ?? "?") isActive=\(NSApp.isActive) panelKey=\(panel.isKeyWindow)"
        )
        // The ordering itself is the evidence for MRU problems: index 1 should
        // be the app you were just in. Marked with * is the preselected row.
        switcharooLog(
            "show rows: "
                + rows.enumerated().map {
                    "\($0.offset)\($0.offset == selected ? "*" : "")=\($0.element.appName)#\($0.element.windowID)"
                }.joined(separator: " "))
        // Cooperative activation is asynchronous and can be silently denied:
        // NSApp.isActive/panelKey can both read true while the WindowServer
        // still has the previous app frontmost, which means keystrokes never
        // reach us. Sample the settled state to catch that split-brain.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            let f = NSWorkspace.shared.frontmostApplication
            let ours = f?.processIdentifier == ProcessInfo.processInfo.processIdentifier
            switcharooLog(
                "show+150ms: frontmost=\(f?.localizedName ?? "?") panelOwnsFocus=\(ours ? "Y" : "**N**") isActive=\(NSApp.isActive) panelKey=\(self.panel.isKeyWindow) panelVisible=\(self.panel.presented)"
            )
        }

        // Race: with a fast tap (press + release Cmd+Tab in <1 frame), the
        // user can release Cmd between the CGEventTap intercept and this
        // method actually running. The flagsChanged monitor missed the event
        // because the panel wasn't visible yet — catch it here.
        if quick && !AppShortcuts.shared.quickModifierHeld(NSEvent.modifierFlags) {
            commit()
            return
        }

        WindowIndex.shared.refresh()
        if !quick { startLiveRefresh() }
    }

    /// Begin polling AX for title changes on currently-listed rows. Cheap:
    /// a few AX attribute reads every 0.4s, only while the panel is up.
    func startLiveRefresh() {
        liveRefreshTimer?.invalidate()
        let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.refreshLiveTitles()
        }
        // .common so the timer fires while the user is typing in the field.
        RunLoop.main.add(t, forMode: .common)
        liveRefreshTimer = t
    }

    func stopLiveRefresh() {
        liveRefreshTimer?.invalidate()
        liveRefreshTimer = nil
    }

    private func refreshLiveTitles() {
        guard panel.presented, !view.query.hasPrefix(">") else { return }
        // Freeze ordering for release-to-commit. A late reply must not retarget a tap.
        guard !quickMode else { return }
        WindowIndex.shared.refresh()
        let previous = rows.indices.contains(selected) ? rows[selected] : nil
        let updated = sortDismissedToBottom(listWindows().filter { !terminatingPids.contains($0.pid) })
        guard !allRows.elementsEqual(updated, by: {
            $0.pid == $1.pid && $0.windowID == $1.windowID && $0.title == $1.title && $0.appName == $1.appName
        }) else { return }
        allRows = updated
        let filtered = filterWindows(allRows, query: view.query)
        let next =
            previous.flatMap { old in
                filtered.firstIndex { $0.pid == old.pid && $0.windowID == old.windowID }
                    ?? filtered.firstIndex { $0.pid == old.pid }
            } ?? 0
        let oldRows = rows
        page(filtered, at: next)
        if oldRows.count != rows.count { sizeAndPosition() }
        for item in rows where item.windowID != 0 {
            if let old = oldRows.first(where: { $0.windowID == item.windowID }), old.title != item.title {
                view.rowFlashUntil[item.windowID] = CACurrentMediaTime() + view.flashDuration
                startFlashAnimation()
            }
        }
        view.needsDisplay = true
    }

    /// Briefly drive 30fps redraws so the per-row flash on title change
    /// actually animates instead of snapping. Stops once all flashes expire.
    private func startFlashAnimation() {
        flashAnimationTimer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] tm in
            guard let self else {
                tm.invalidate()
                return
            }
            let now = CACurrentMediaTime()
            // Drop expired entries to keep the dict small.
            self.view.rowFlashUntil = self.view.rowFlashUntil.filter { $0.value > now }
            self.view.needsDisplay = true
            if self.view.rowFlashUntil.isEmpty {
                tm.invalidate()
                self.flashAnimationTimer = nil
            }
        }
        RunLoop.main.add(t, forMode: .common)
        flashAnimationTimer = t
    }

    func cycle(reverse: Bool) {
        guard !rows.isEmpty else { return }
        guard !matches.isEmpty else { return }
        let next = (pageStart + selected + (reverse ? -1 : 1) + matches.count) % matches.count
        let oldCount = rows.count
        page(matches, at: next)
        if oldCount != rows.count { sizeAndPosition() }
        view.needsDisplay = true
    }

    // Clear the logical selection immediately. Reopening cancels the old
    // dismissal before it can clear a newly populated view.
    func dismissPanel() {
        guard panel.presented else { return }
        stopLiveRefresh()
        quickMode = false
        selected = -1
        rows = []
        allRows = []
        matches = []
        pageStart = 0
        panel.dismissWindow { [weak self] in
            self?.view.selected = -1
            self?.view.rows = []
            self?.view.query = ""
            self?.view.searchField.stringValue = ""
        }
    }

    func commit() {
        // Late key/field-editor callbacks must never activate an abandoned row.
        guard panel.presented, selected >= 0, selected < rows.count else { return }
        if selected >= 0, selected < rows.count, let id = rows[selected].commandID {
            if id.hasPrefix("tool:") {
                dismissPanel()
                DispatchQueue.main.async { WindowManager.shared.executeAction(id) }
            } else {
                WindowManager.shared.executeAction(id)
                dismissPanel()
            }
            return
        }
        let pick = (selected < rows.count) ? rows[selected] : nil
        let pickDesc =
            pick.map { "\($0.appName) wid=\($0.windowID) \"\($0.title)\"" }
            ?? "**none**"
        switcharooLog(
            "commit: selected=\(selected)/\(rows.count) pick=\(pickDesc) query=\"\(view.searchField.stringValue)\" frontmost=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?") isActive=\(NSApp.isActive) panelKey=\(panel.isKeyWindow)"
        )
        // Raise BEFORE dismissing. Ordering the panel out drops our only
        // window, which starts macOS deactivating us — and an app that is no
        // longer active is refused when it asks to activate another one. Doing
        // it in this order means we still hold activation when we ask.
        if let pick {
            // Picking a previously-dismissed window cancels its "dismissed"
            // status so it returns to normal MRU position next time.
            dismissedWindowIDs.removeAll(where: { $0 == pick.windowID })
            raise(pick)
        }
        dismissPanel()
        if let pick {
            // Did the target actually end up frontmost? This is the line to
            // look at when a switch "didn't take".
            let pid = pick.pid
            let name = pick.appName
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                let f = NSWorkspace.shared.frontmostApplication
                let ok = f?.processIdentifier == pid
                switcharooLog(
                    "commit+400ms: target=\(name) frontmost=\(f?.localizedName ?? "?") targetIsFrontmost=\(ok ? "Y" : "**N**")"
                )
            }
        }
    }

    func cancel() {
        guard panel.presented else { return }
        switcharooLog("cancel: panel cancelled (Esc / cancelOperation)")
        dismissPanel()
        if previousFocus.applicationPID != nil { previousFocus.restore() } else { NSApp.hide(nil) }
    }

    /// Show the panel, then render its content view to /tmp/switcharoo-ui.png.
    /// Self-rendering (cacheDisplay) needs no Screen Recording permission.
    /// The 0.6s delay lets the live-title pass and first draw settle.
    func snapPanel() {
        show(startReversed: false, quick: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self,
                let rep = self.view.bitmapImageRepForCachingDisplay(in: self.view.bounds)
            else { return }
            self.view.cacheDisplay(in: self.view.bounds, to: rep)
            guard let data = rep.representation(using: .png, properties: [:]) else { return }
            try? data.write(to: URL(fileURLWithPath: "/tmp/switcharoo-ui.png"))
            switcharooLog("snap → /tmp/switcharoo-ui.png (\(data.count) bytes)")
        }
    }

    func applyQuery(_ q: String) {
        let filtered: [WindowRecord]
        if q.hasPrefix(">") {
            let term = String(q.dropFirst()).trimmingCharacters(in: .whitespaces).lowercased()
            let manager = WindowManager.shared
            var actions = SwitcharooTool.allCases.filter { $0 != .schedule && (term.isEmpty || $0.keywords.contains(term)) }.map {
                ("tool:\($0.id)", $0.title)
            }
            actions += manager.configuration.commands.filter {
                $0.enabled && (term.isEmpty || ($0.name + " " + $0.alias).lowercased().contains(term))
            }.map { ($0.id, $0.name) }
            actions += manager.configuration.scenes.filter { term.isEmpty || $0.name.lowercased().contains(term) }
                .map { ("scene:\($0.id.uuidString)", $0.name) }
            filtered = actions.map {
                WindowRecord(
                    windowID: 0, pid: ProcessInfo.processInfo.processIdentifier, appName: "Window", title: $0.1,
                    icon: NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: nil),
                    commandID: $0.0)
            }
        } else {
            filtered = filterWindows(allRows, query: q)
        }
        view.query = q
        page(filtered, at: 0)
        sizeAndPosition()
        view.needsDisplay = true
    }

    // MARK: NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        applyQuery(view.searchField.stringValue)
    }

    /// Mouse-driven: hover over a row sets it as the selection.
    func setSelected(_ i: Int) {
        guard i >= 0, i < rows.count, i != selected else { return }
        selected = i
        view.selected = i
        view.needsDisplay = true
    }

    /// Mouse-driven: click a row to commit immediately.
    func commit(atRow i: Int) {
        guard i >= 0, i < rows.count else { return }
        selected = i
        commit()
    }

    func control(
        _ control: NSControl, textView: NSTextView,
        doCommandBy commandSelector: Selector
    ) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            cancel()
            return true
        case #selector(NSResponder.insertNewline(_:)),
            #selector(NSResponder.insertLineBreak(_:)):
            commit()
            return true
        case #selector(NSResponder.moveDown(_:)):
            cycle(reverse: false)
            return true
        case #selector(NSResponder.moveUp(_:)):
            cycle(reverse: true)
            return true
        case #selector(NSResponder.insertTab(_:)):
            cycle(reverse: false)
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            cycle(reverse: true)
            return true
        default:
            return false
        }
    }

    func sizeAndPosition() {
        let h = view.panelSize.height
        let w = view.panelSize.width
        guard let scr = NSScreen.main?.visibleFrame else { return }
        // Top of panel sits ~22% down from the top of the usable area, so the
        // whole panel lands roughly in the top third of the screen.
        let topY = min(scr.maxY, max(scr.maxY - scr.height * 0.22, scr.minY + h + 12))
        let frame = NSRect(x: scr.midX - w / 2, y: topY - h, width: w, height: h)
        panel.setFrame(frame, display: false)
        view.frame = NSRect(origin: .zero, size: frame.size)
    }

}
