import AppKit
import SwiftUI

extension App {
    /// Exercise the actual launcher and its native filter offscreen, using the
    /// sample application catalog and the diagnostic preferences suite.
    @MainActor func checkLauncherActions() async throws {
        let defaults = launcherPreferences.defaults
        let saved = defaults.data(forKey: "launcher.usage")
        let recent = defaults.stringArray(forKey: "launcher.recent-apps")
        defer {
            defaults.set(saved, forKey: "launcher.usage")
            defaults.set(recent, forKey: "launcher.recent-apps")
        }
        let model = LauncherModel()
        let apps = ApplicationCatalog.shared.applications
        let safari = "app:/Applications/Safari.app"
        let notes = "app:/System/Applications/Notes.app"
        model.usage = LauncherUsage()
        model.usage.record(safari)
        model.usage.record(safari)
        model.usage.record(notes)
        model.showingCommands = true
        let calculator = CalculatorModel()
        let host = NSHostingView(rootView: LauncherView(model: model, catalog: .shared, manager: .shared,
                                                       calculator: calculator, preview: true))
        host.sizingOptions = []
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 464), styleMask: .borderless,
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.contentView = host
        func capture(_ name: String, dark: Bool = false) async throws {
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let height = model.actionsHeight ?? (72 + model.searchHeight(calculator, count: model.results(apps: apps).count))
            panel.setContentSize(NSSize(width: 600, height: height))
            try await Task.sleep(for: .milliseconds(450))
            host.layoutSubtreeIfNeeded()
            precondition(!panel.isVisible)
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(
                to: URL(fileURLWithPath: "/tmp/switcharoo-actions-" + name + ".png"))
        }
        func shortcut(_ key: String, _ flags: NSEvent.ModifierFlags = .command) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: 0)!
            precondition(model.handleShortcut(event))
        }
        func submitFilter(_ text: String) async throws {
            guard let input = LauncherSearchField.activeField(in: host, identifier: "actions-filter") else { throw WorkspaceError("Missing Actions filter") }
            let delegate = input.delegate as! LauncherSearchField.Coordinator
            input.stringValue = text
            delegate.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: input))
            try await Task.sleep(for: .milliseconds(150))
            precondition(delegate.control(input, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        }
        precondition(model.results(apps: apps).first?.id == safari)
        model.selectedID = safari
        shortcut("k")
        try await capture("menu")
        precondition(model.actionItem?.id == safari && LauncherSearchField.activeField(in: host, identifier: "launcher-search") == nil)
        model.hide(suspend: true)
        model.open(.search, resume: true)
        precondition(model.actionItem?.id == safari)
        try await submitFilter("favorite")
        precondition(model.actionItem == nil && model.usage.favorites == [safari])
        model.selectedID = notes
        shortcut("p", [.command, .shift])
        precondition(model.usage.favorites == [safari, notes])
        try await capture("results")
        model.query = "saf"
        model.selectedID = safari
        defaults.set(["/Applications/Safari.app", "/System/Applications/Notes.app"], forKey: "launcher.recent-apps")
        shortcut("k")
        try await capture("dark", dark: true)
        try await submitFilter("reset")
        precondition(model.actionItem == nil && model.query == "saf")
        precondition(!model.usage.hasRanking(safari) && model.usage.hasRanking(notes))
        precondition(defaults.stringArray(forKey: "launcher.recent-apps") == ["/System/Applications/Notes.app"])
        let restored = LauncherModel()
        precondition(restored.usage == model.usage && restored.results(apps: apps).first?.id == safari)
        shortcut("p", [.command, .shift])
        model.query = ""
        precondition(model.results(apps: apps).first?.id == notes)
        model.showingCommands = false
        try await capture("compact")
        shortcut("k")
        try await capture("bar")
        try await submitFilter("manage")
        try await capture("favorites")
        guard model.actionItem?.id == LauncherModel.favoritesContext.id else {
            throw WorkspaceError("Manage Favorites did not open: " + (model.actionItem?.id ?? "nil"))
        }
        try await submitFilter("safari")
        guard model.usage.favorites == [notes, safari] else { throw WorkspaceError("Favorite toggle failed") }
        shortcut("k")
        precondition(model.actionItem == nil && model.query.isEmpty && !model.showingCommands)
        print("Inline Actions, native filtering, Favorites, ranking reset, legacy recents and persistence passed")
    }
}
