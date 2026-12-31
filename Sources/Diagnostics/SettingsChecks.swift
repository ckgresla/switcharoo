import AppKit
import SwiftUI

extension App {
    @MainActor func checkWindowMotion() async {
        let window = NSPanel(contentRect: .init(x: 40, y: 40, width: 600, height: 72),
                             styleMask: .borderless, backing: .buffered, defer: false)
        let content = NSHostingView(rootView: Text("Test"))
        content.sizingOptions = []
        window.contentView = content
        let frame = window.frame
        for style in PanelMotion.allCases {
            precondition(style.previewAmount(at: style.duration + 0.1) == 1)
            precondition(style.previewAmount(at: style.duration + style.exitDuration + 0.52) == 0)
            precondition(style.previewAmount(at: style.previewDuration + 0.02) == 1)
            if style != .instant {
                precondition(style.previewAmount(at: style.duration / 2) == style.progress(0.5))
            }
            var completions = 0
            window.presentation.run(window, entering: true, style: style) { completions += 1 }
            if style == .instant { precondition(completions == 1) }
            try? await Task.sleep(for: .seconds(style.duration + 0.065))
            precondition(completions == 1 && window.alphaValue == 1 && !window.presentation.closing)
            window.presentation.run(window, entering: false, style: style) { completions += 1 }
            if style != .instant {
                precondition(window.ignoresMouseEvents && window.presentation.closing)
                window.presentation.run(window, entering: true, style: .instant)
                precondition(completions == 1 && !window.presentation.closing && !window.ignoresMouseEvents)
                window.presentation.run(window, entering: false, style: style) { completions += 1 }
            }
            try? await Task.sleep(for: .seconds(style.duration + 0.065))
            precondition(completions == 2 && !window.presentation.closing && !window.ignoresMouseEvents)
            precondition(!window.isVisible && window.frame == frame && window.contentView?.layer?.filters?.isEmpty != false)
        }
        print("All window motion modes passed hidden open, close, interruption and cleanup checks")
    }

    /// Drive the real field delegate. Never order the panel in or post global events.
    @MainActor func offscreenSettingsChecks() async {
        func verify(_ condition: Bool, line: UInt = #line) {
            if !condition { fatalError("Settings regression at line \(line)") }
        }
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
            try? await Task.sleep(nanoseconds: 260_000_000)
            host.layoutSubtreeIfNeeded()
            verify(!panel.isVisible)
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
            verify(delegate.control(field, textView: NSTextView(), doCommandBy: selector))
        }
        func vim(_ key: String, flags: NSEvent.ModifierFlags = .control) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: key == "j" ? 38 : 40)!
            guard let move = event.vimListMove else { verify(flags != .control); return }
            verify(flags == .control && move == (key == "j" ? 1 : -1))
            command(move > 0 ? #selector(NSResponder.moveDown(_:)) : #selector(NSResponder.moveUp(_:)))
        }
        await settle()
        vim("j", flags: [])
        vim("k", flags: [.control, .command])
        verify(!model.filterPinned && model.settingsFilter.isEmpty)
        model.filterPinned = true
        await settle()
        command(#selector(NSResponder.cancelOperation(_:)))
        verify(!model.filterPinned && model.route == .settings)
        vim("j")
        vim("j")
        vim("k")
        await settle()
        command(#selector(NSResponder.moveRight(_:)))
        await settle()
        verify(Workspace.shared.config.motion == .glide)
        command(#selector(NSResponder.moveLeft(_:)))
        await settle()
        command(#selector(NSResponder.moveDown(_:)))
        await settle()
        let original = Workspace.shared.currentRadius
        command(#selector(NSResponder.moveLeft(_:)))
        await settle()
        verify(Workspace.shared.currentRadius == original - 1)
        command(#selector(NSResponder.moveRight(_:)))
        await settle()
        verify(Workspace.shared.currentRadius == original)
        type("search")
        await settle()
        command(#selector(NSResponder.moveDown(_:)))
        await settle()
        command(#selector(NSResponder.insertNewline(_:)))
        await settle()
        verify(model.settingsSection == "Search" && model.settingsFilter.isEmpty)
        type("calculator")
        await settle()
        command(#selector(NSResponder.insertNewline(_:)))
        await settle()
        verify(!Workspace.shared.config.sources.contains(.calculator))
        command(#selector(NSResponder.insertNewline(_:)))
        verify(Workspace.shared.config.sources.contains(.calculator))
        for _ in 0..<3 {
            command(#selector(NSResponder.cancelOperation(_:)))
            await settle()
        }
        verify(model.route == .search && model.query == "unfinished")
        model.navigate(.settings)
        await settle()
        type("window management")
        await settle()
        command(#selector(NSResponder.insertNewline(_:)))
        await settle()
        verify(model.settingsSection == "Window Management" && model.route == .settings)
        type("right half")
        await settle()
        command(#selector(NSResponder.insertNewline(_:)))
        await settle()
        let windows = WMPreferencesState.shared
        model.hide(suspend: true)
        await settle()
        verify(model.suspended)
        model.open(model.route, resume: model.suspended)
        await settle()
        verify(!model.suspended && model.settingsSection == "Window Management" && model.settingsFilter == "right half")
        verify(windows.editing && windows.draft.commands.first(where: { $0.id == windows.selection })?.name == "Right Half")
        model.back()
        await settle()
        verify(!windows.editing && model.settingsFilter == "right half")
        model.back()
        model.back()
        await settle()
        verify(model.settingsSection == "General" && model.query == "unfinished")
        print("Window Management native filter, editor, suspend/resume and back navigation passed")
        print("Offscreen native Settings passed (filter, arrow, Return, toggles, Esc, retained query)")
    }
}
