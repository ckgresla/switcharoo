import AppKit
import SwiftUI

extension App {
    /// Drive the real field delegate. Never order the panel in or post global events.
    @MainActor func offscreenSettingsChecks() async {
        let model = LauncherModel()
        model.query = "unfinished"
        model.navigate(.settings)
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: model.settingsHeight), styleMask: .borderless, backing: .buffered,
            defer: false)
        let host = NSHostingView(rootView: LauncherView(model: model, catalog: .shared, manager: .shared,
                                                        calculator: CalculatorModel(), preview: true))
        panel.contentView = host
        func search(_ view: NSView) -> SearchField? {
            if let field = view as? SearchField, field.identifier?.rawValue == "settings-filter" { return field }
            for child in view.subviews { if let found = search(child) { return found } }
            return nil
        }
        func settle() async {
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(nanoseconds: 170_000_000)
            host.layoutSubtreeIfNeeded()
            precondition(!panel.isVisible)
        }
        func type(_ text: String) {
            guard let field = search(host), let delegate = field.delegate as? LauncherSearchField.Coordinator
            else {
                fatalError("Missing native filter")
            }
            field.stringValue = text
            delegate.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        }
        func command(_ selector: Selector) {
            guard let field = search(host), let delegate = field.delegate as? LauncherSearchField.Coordinator
            else {
                fatalError("Missing native filter")
            }
            precondition(delegate.control(field, textView: NSTextView(), doCommandBy: selector))
        }
        await settle()
        precondition(!model.filterPinned && model.settingsFilter.isEmpty)
        model.filterPinned = true
        await settle()
        command(#selector(NSResponder.cancelOperation(_:)))
        precondition(!model.filterPinned && model.route == .settings)
        command(#selector(NSResponder.moveDown(_:)))
        await settle()
        command(#selector(NSResponder.moveRight(_:)))
        await settle()
        precondition(Workspace.shared.config.motion == .glide)
        command(#selector(NSResponder.moveLeft(_:)))
        await settle()
        command(#selector(NSResponder.moveDown(_:)))
        await settle()
        let original = Workspace.shared.currentRadius
        command(#selector(NSResponder.moveLeft(_:)))
        await settle()
        precondition(Workspace.shared.currentRadius == original - 1)
        command(#selector(NSResponder.moveRight(_:)))
        await settle()
        precondition(Workspace.shared.currentRadius == original)
        type("search")
        await settle()
        command(#selector(NSResponder.moveDown(_:)))
        await settle()
        command(#selector(NSResponder.insertNewline(_:)))
        await settle()
        precondition(model.settingsSection == "Search" && model.settingsFilter.isEmpty)
        type("calculator")
        await settle()
        command(#selector(NSResponder.insertNewline(_:)))
        await settle()
        precondition(!Workspace.shared.config.sources.contains(.calculator))
        command(#selector(NSResponder.insertNewline(_:)))
        precondition(Workspace.shared.config.sources.contains(.calculator))
        for _ in 0..<3 {
            command(#selector(NSResponder.cancelOperation(_:)))
            await settle()
        }
        precondition(model.route == .search && model.query == "unfinished")
        model.navigate(.settings)
        await settle()
        type("window management")
        await settle()
        command(#selector(NSResponder.insertNewline(_:)))
        await settle()
        precondition(model.settingsSection == "Window Management" && model.route == .settings)
        type("right half")
        await settle()
        command(#selector(NSResponder.insertNewline(_:)))
        await settle()
        let windows = WMPreferencesState.shared
        model.hide(suspend: true)
        await settle()
        precondition(model.suspended)
        model.open(model.route, resume: model.suspended)
        await settle()
        precondition(!model.suspended && model.settingsSection == "Window Management" && model.settingsFilter == "right half")
        precondition(windows.editing && windows.draft.commands.first(where: { $0.id == windows.selection })?.name == "Right Half")
        model.back()
        await settle()
        precondition(!windows.editing && model.settingsFilter == "right half")
        model.back()
        model.back()
        await settle()
        precondition(model.settingsSection == "General" && model.query == "unfinished")
        print("Window Management native filter, editor, suspend/resume and back navigation passed")
        print("Offscreen native Settings passed (filter, arrow, Return, toggles, Esc, retained query)")
    }
}
