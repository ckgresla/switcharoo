import AppKit
import SwiftUI

extension LauncherController {
    /// Uses preview preferences and the production view to verify both growth directions.
    func previewAnchoring() {
        guard demo, let screen = panel?.screen ?? NSScreen.main else { return }
        let bounds = screen.visibleFrame
        var observations: [[String: Any]] = []
        func capture(_ name: String) {
            self.snapshot(to: URL(fileURLWithPath: "/tmp/switcharoo-anchor-" + name + ".png"), dark: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard let frame = self.panel?.frame, let bar = self.barFrame else { return }
                observations.append([
                    "state": name, "bar": [bar.minX, bar.minY, bar.width, bar.height],
                    "window": [frame.minX, frame.minY, frame.width, frame.height],
                    "upward": self.model.expandsUpward,
                ])
            }
        }
        func place(low: Bool) {
            self.model.query = ""
            self.calculator.update("")
            self.model.showingCommands = false
            self.barFrame = CGRect(
                x: bounds.midX - 300, y: low ? bounds.minY + 70 : bounds.maxY - 220, width: 600, height: 72)
            self.resize()
        }
        place(low: false)
        capture("compact")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.model.showingCommands = true
            self.resize()
            capture("down")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            self.model.query = "21 + 21"
            self.calculator.update(self.model.query)
            capture("input")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            place(low: true)
            capture("low-compact")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            self.model.showingCommands = true
            self.resize()
            capture("up")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            self.model.showingCommands = false
            self.resize()
            capture("collapsed")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            if let data = try? JSONSerialization.data(withJSONObject: observations, options: .prettyPrinted) {
                try? data.write(to: URL(fileURLWithPath: "/tmp/switcharoo-anchor-frames.json"))
            }
            NSApp.terminate(nil)
        }
    }
    private func captureAlignment(_ view: NSView, name: String) {
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: "/tmp/switcharoo-alignment-" + name + ".png"))
    }
    /// Exercises native editors and real panel handoffs, without posting global keys.
    func runFocusRegression(app: App) {
        var checks: [String: Bool] = [:]
        show(preview: true)
        model.query = ""
        model.showingCommands = false
        resize()
        model.openActions()
        checks["compact actions have bar context"] = model.actionItem?.id == "launcher-bar"
        checks["bar actions do not open a hidden app"] =
            LauncherItemAction.actions(for: LauncherModel.barContext, model: model).map(\.id) == [
                "browse", "favorites", "settings",
            ]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            app.show(startReversed: false)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            checks["launcher hidden after Option-Tab handoff"] = !self.isVisible
            checks["Option-Tab owns key window"] = app.panel.isKeyWindow
            checks["Option-Tab editable and selectable"] =
                app.view.searchField.isEditable && app.view.searchField.isSelectable
            if let editor = app.view.searchField.currentEditor() as? NSTextView {
                checks["Option-Tab owns field editor"] = app.panel.firstResponder === editor
                let rect = app.view.convert(
                    app.panel.convertFromScreen(
                        editor.firstRect(forCharacterRange: NSRange(location: 0, length: 0), actualRange: nil)),
                    from: nil)
                checks["Window Search caret centered in composer"] = abs(rect.midY - app.view.searchHeight / 2) <= 1
                self.captureAlignment(app.view, name: "option-tab")
                editor.insertText(
                    "switcharoo-no-match-8abf", replacementRange: NSRange(location: NSNotFound, length: 0))
                checks["typing filters Option-Tab"] =
                    app.view.query == "switcharoo-no-match-8abf" && app.rows.isEmpty
                editor.selectAll(nil)
                editor.insertText("", replacementRange: NSRange(location: NSNotFound, length: 0))
                checks["clearing restores windows"] = app.view.query.isEmpty && !app.rows.isEmpty
                let start = app.selected
                editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
                checks["down arrow selects next window"] =
                    app.rows.isEmpty ? false : app.selected == (start + 1) % app.rows.count
                editor.doCommand(by: #selector(NSResponder.moveUp(_:)))
                checks["up arrow selects previous window"] = app.selected == start
            } else {
                checks["Option-Tab owns field editor"] = false
            }
            self.show(preview: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            checks["base switcher hidden after launcher handoff"] = !app.panel.presented
            checks["launcher owns its editor"] =
                self.panel?.isKeyWindow == true && self.panel?.firstResponder is SteadyCaretEditor
            if let panel = self.panel, let editor = panel.firstResponder as? NSTextView,
                let view = panel.contentView
            {
                self.captureAlignment(view, name: "main")
                let rect = panel.convertFromScreen(
                    editor.firstRect(forCharacterRange: NSRange(location: 0, length: 0), actualRange: nil))
                checks["caret follows mode icon"] = abs(rect.minX - 63) <= 2
                checks["launcher uses native 20 point text"] = editor.font?.pointSize == 20
                checks["compact launcher and window switcher widths"] =
                    panel.frame.width == LauncherPlacement.barSize.width
                    && app.panel.frame.width == SwitcharooSearchMetrics.panelWidth
                func searchField(in view: NSView) -> NSView? {
                    if view.identifier?.rawValue == "launcher-search" { return view }
                    return view.subviews.compactMap { searchField(in: $0) }.first
                }
                if let field = searchField(in: view) {
                    checks["search field stays in bar"] =
                        field.frame.height == SwitcharooSearchMetrics.fieldHeight && field.frame.width > 240
                        && field.frame.width < panel.frame.width
                    switcharooLog(
                        "search dimensions: main=\(field.frame) option=\(app.view.searchField.frame) mainCaret=\(rect)"
                    )
                } else {
                    checks["search field stays in bar"] = false
                }
                checks["Option-Tab retains its inset"] =
                    app.view.searchField.frame.minX == SwitcharooSearchMetrics.leading
            }
            self.model.showingCommands = true
            self.model.query = "no-result-8abf"
            self.model.selectedID = ""
            self.model.openActions()
            checks["no-result actions have bar context"] = self.model.actionItem?.id == "launcher-bar"
            self.model.actionItem = nil
            self.model.query = ""
            self.model.showingCommands = true
            self.model.selectedID = "timers"
            self.model.openActions()
            checks["visible selection retains item actions"] = self.model.actionItem?.id == "timers"
            self.model.actionItem = nil
            self.dismiss()
            app.show(startReversed: false)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            checks["second Option-Tab opening owns editor"] =
                app.panel.isKeyWindow && app.view.searchField.currentEditor() === app.panel.firstResponder
            if let editor = app.view.searchField.currentEditor() as? NSTextView {
                editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            }
            checks["Escape dismisses Option-Tab"] = !app.panel.presented
            func settingsKey(_ window: NSWindow) -> Bool {
                guard
                    let event = NSEvent.keyEvent(
                        with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, characters: ",",
                        charactersIgnoringModifiers: ",", isARepeat: false, keyCode: 43)
                else { return false }
                return window.performKeyEquivalent(with: event)
            }
            self.show(preview: true)
            checks["Cmd-comma in main opens app settings"] =
                self.panel.map(settingsKey) == true && self.model.route == .settings
            self.model.openSection("Menu bar")
            self.model.settingsFilter = "placement"
            self.toggle()
            self.toggle()
            checks["hotkey retains settings route and filter"] = self.model.route == .settings
                && self.model.settingsSection == "Menu bar" && self.model.settingsFilter == "placement"
            self.model.openSection("Window Management")
            self.model.back()
            checks["window management is a settings subpage"] = self.model.route == .settings
            app.show(startReversed: false)
            checks["Cmd-comma in Option-Tab opens app settings"] =
                settingsKey(app.panel) && self.model.route == .settings && !app.panel.presented
            app.show(startReversed: false)
            app.quickMode = true
            app.view.quickMode = true
            app.panel.makeFirstResponder(app.panel)
            checks["Cmd-comma in Command-Tab opens app settings"] =
                settingsKey(app.panel) && self.model.route == .settings && !app.panel.presented
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) {
            if let view = self.panel?.contentView { self.captureAlignment(view, name: "settings") }
            let suiteName = "switcharoo.shortcut-test." + UUID().uuidString
            let suite = UserDefaults(suiteName: suiteName)!
            let settings = AppShortcuts(defaults: suite)
            let replacement = WMShortcut(keyCode: 17, modifiers: 4352)
            settings.update(.settings, to: replacement)
            checks["app shortcut persists across store reload"] =
                AppShortcuts(defaults: suite).configuration[.settings] == replacement
            settings.update(.launcher, to: replacement)
            checks["duplicate app shortcut rejected without replacement"] =
                settings.configuration[.launcher] == AppShortcutID.launcher.defaultShortcut
                && !settings.message.isEmpty
            suite.removePersistentDomain(forName: suiteName)
            if let panel = self.panel, let content = panel.contentView {
                let recorder = WMRecorderButton(frame: CGRect(x: 0, y: 0, width: 160, height: 28))
                content.addSubview(recorder)
                var recorded: WMShortcut?
                recorder.changed = { recorded = $0 }
                let click = NSEvent.mouseEvent(
                    with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                recorder.mouseDown(with: click)
                checks["click starts recording and suspends shortcuts"] =
                    recorder.recording && AppShortcuts.shared.recording
                let key = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                    windowNumber: panel.windowNumber, context: nil, characters: "\t",
                    charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!
                _ = panel.performKeyEquivalent(with: key)
                checks["recorded shortcut captures key and modifiers"] =
                    recorded == WMShortcut(keyCode: 48, modifiers: 256)
                checks["recording completion resumes shortcuts"] = !AppShortcuts.shared.recording
                recorder.mouseDown(with: click)
                let escape = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}",
                    charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
                _ = panel.performKeyEquivalent(with: escape)
                checks["Escape cancels recording without changing shortcut"] =
                    recorded == WMShortcut(keyCode: 48, modifiers: 256) && !recorder.recording
                recorder.mouseDown(with: click)
                _ = panel.makeFirstResponder(content)
                checks["focus loss ends recording"] = !AppShortcuts.shared.recording
                recorder.removeFromSuperview()
            }
            self.show(preview: true)
            if let editor = self.panel?.firstResponder as? NSTextView {
                editor.selectAll(nil)
                editor.insertText("Finder", replacementRange: NSRange(location: NSNotFound, length: 0))
                self.model.showingCommands = true
                self.model.selectedID = "app:/System/Library/CoreServices/Finder.app"
                editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
                checks["Escape closes populated launcher without clearing query"] =
                    !self.isVisible && self.model.query == "Finder"
                self.show(preview: true)
                checks["reopening restores typed query in native editor"] =
                    (self.panel?.firstResponder as? NSTextView)?.string == "Finder"
                checks["reopening retains expanded state and selected result"] =
                    self.model.showingCommands
                    && self.model.selectedID == "app:/System/Library/CoreServices/Finder.app"
                self.toggle()
                self.toggle()
                checks["hotkey close and reopen retains query"] = self.isVisible && self.model.query == "Finder"
                self.dismiss(restoreFocus: true)
                self.show(preview: true)
                checks["dismiss and reopen retains query"] = self.model.query == "Finder"
                self.model.query = "Timers"
                self.model.choose(
                    .init(
                        id: "timers", title: "Timers", detail: "Timer", symbol: "timer",
                        action: .route(.timers)))
                checks["submitting a tool clears the main query"] =
                    self.model.query.isEmpty && self.model.route == .timers
                self.model.back()
                self.dismiss()
                self.show(preview: true)
                checks["reopening after submission stays clear"] =
                    self.model.query.isEmpty && (self.panel?.firstResponder as? NSTextView)?.string == ""

            } else {
                checks["launcher state regression has native editor"] = false
            }
            self.dismiss(restoreFocus: true)
            let output: [String: Any] = [
                "checks": checks, "passed": checks.values.allSatisfy({ $0 }), "count": checks.count,
            ]
            if let data = try? JSONSerialization.data(withJSONObject: output, options: .prettyPrinted) {
                try? data.write(to: URL(fileURLWithPath: "/tmp/switcharoo-focus-regression.json"))
            }
            NSApp.terminate(nil)
        }
    }
    func previewInteractions() {
        let savedUsage = model.usage
        let savedAppearance = NSApp.appearance
        var observations: [String: Any] = [:]
        func capture(_ name: String) {
            for (index, window) in NSApp.windows.filter({ $0.isVisible }).enumerated() {
                guard let view = window.contentView,
                    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
                else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(
                    to: URL(fileURLWithPath: "/tmp/switcharoo-interaction-" + name + "-" + String(index) + ".png"))
            }
        }
        func key(_ chars: String, _ flags: NSEvent.ModifierFlags) -> Bool {
            guard let panel,
                let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                    windowNumber: panel.windowNumber, context: nil, characters: chars,
                    charactersIgnoringModifiers: chars, isARepeat: false, keyCode: 0)
            else { return false }
            return panel.performKeyEquivalent(with: event)
        }
        model.usage.favorites = []
        model.saveUsage()
        model.showingCommands = false
        resize()
        focusSearch()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            observations["steadyEditor"] = self.panel?.firstResponder is SteadyCaretEditor
            observations["compactHeight"] = self.panel?.frame.height
            capture("caret-a")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { capture("caret-b") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            self.model.showingCommands = true
            self.resize()
            let items = self.model.results(
                apps: ApplicationCatalog.shared.applications)
            if let item = items.first(where: {
                if case .application = $0.action { return true }
                return false
            }) {
                self.model.selectedID = item.id
            }
            observations["commandKHandled"] = key("k", .command)
            observations["actionContext"] = self.model.actionItem?.title
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { capture("actions") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            self.model.actionItem = nil
            observations["favoriteShortcutHandled"] = key("p", [.command, .shift])
            observations["favoriteSelected"] = self.model.usage.favorites.contains(self.model.selectedID)
            self.model.actionItem = LauncherModel.favoritesContext
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { capture("favorites") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
            self.model.actionItem = nil
            let saved = SwitcharooAppearance.saved
            SwitcharooAppearance.dark.apply()
            observations["darkApplied"] = Theme.isDark
            SwitcharooAppearance.light.apply()
            observations["lightApplied"] = !Theme.isDark
            SwitcharooAppearance.system.apply()
            observations["systemInherits"] = NSApp.appearance == nil
            observations["themePreferenceUnchanged"] = saved == SwitcharooAppearance.saved
            NSApp.appearance = savedAppearance
            self.model.navigate(.schedule)
            self.panel?.appearance = NSAppearance(named: .aqua)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { capture("schedule-light") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
            self.model.usage = savedUsage
            self.model.saveUsage()
            if let data = try? JSONSerialization.data(withJSONObject: observations, options: .prettyPrinted) {
                try? data.write(to: URL(fileURLWithPath: "/tmp/switcharoo-interactions.json"))
            }
            NSApp.terminate(nil)
        }
    }
    func snapshot(to url: URL, dark: Bool) {
        panel?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let view = self?.panel?.contentView,
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}

extension LauncherController {
    func runResponsiveness() {
        let launcher = self
        CalculatorEngine.shared.prewarm()
        launcher.show(preview: true)
        Task { @MainActor in
            for _ in 0..<100 where ApplicationCatalog.shared.refreshedAt == nil {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            launcher.model.query = "finder"
            try? await Task.sleep(nanoseconds: 150_000_000)
            let matches = launcher.model.results(
                apps: ApplicationCatalog.shared.applications)
            let finder = matches.contains {
                if case .application(let app) = $0.action { return app.bundleID == "com.apple.finder" }
                return false
            }
            @MainActor func capture(_ name: String) {
                guard let view = launcher.panel?.contentView else { return }
                view.layoutSubtreeIfNeeded()
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(
                    to: URL(fileURLWithPath: "/tmp/switcharoo-responsiveness-" + name + ".png"))
            }
            capture("finder")
            var elapsed: [Double] = []
            for _ in 0..<5 {
                launcher.model.query = ""
                try? await Task.sleep(nanoseconds: 50_000_000)
                let start = CACurrentMediaTime()
                launcher.model.query = "now"
                for _ in 0..<100 {
                    try? await Task.sleep(nanoseconds: 10_000_000)
                    if launcher.calculator.canCopy && launcher.calculator.evaluatedQuery == "now" { break }
                }
                launcher.panel?.contentView?.layoutSubtreeIfNeeded()
                launcher.panel?.displayIfNeeded()
                elapsed.append((CACurrentMediaTime() - start) * 1000)
            }
            capture("now")
            let nowResult = launcher.calculator.answer?.value ?? ""
            launcher.model.query = "https://example.com/a?q=one%20two#part"
            try? await Task.sleep(nanoseconds: 50_000_000)
            let urlItem = launcher.model.selectedVisibleResult
            let urlSelected: Bool
            if case .openURL(let url) = urlItem?.action {
                urlSelected = url.absoluteString == launcher.model.query
            } else {
                urlSelected = false
            }
            let urlActions =
                urlItem.map { LauncherItemAction.actions(for: $0, model: launcher.model).map(\.title) } ?? []
            capture("url")
            let output: [String: Any] = [
                "finderInCompletedCatalog": finder, "nowResult": nowResult, "queryToDisplayMilliseconds": elapsed,
                "medianMilliseconds": elapsed.sorted()[elapsed.count / 2], "urlSelected": urlSelected,
                "urlClearsCalculator": !launcher.calculator.hasContent && !launcher.calculator.canCopy,
                "urlActions": urlActions,
            ]
            if let data = try? JSONSerialization.data(withJSONObject: output, options: .prettyPrinted) {
                try? data.write(to: URL(fileURLWithPath: "/tmp/switcharoo-responsiveness.json"))
            }
            launcher.dismiss(restoreFocus: true)
            NSApp.terminate(nil)
        }
    }
}
