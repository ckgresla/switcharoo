import AppKit
import SwiftUI

/// Renders both existing switcher modes from the same sample rows and production view.
enum LauncherDiagnostics {
    /// Documentation captures use production views offscreen, with sample data and
    /// isolated launcher preferences. No hotkeys, calendar access, or focus changes.
    static func renderReadme() {
        renderSwitcherModes()
        ApplicationCatalog.shared.refresh()
        CalculatorEngine.shared.prewarm()
        let model = LauncherModel()
        model.usage = LauncherUsage()
        model.showingCommands = false
        let calculator = CalculatorModel()
        let panel = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: 600, height: 72), styleMask: [.borderless], backing: .buffered,
            defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        let view = NSHostingView(
            rootView: LauncherView(
                model: model, catalog: .shared, manager: .shared, calculator: calculator, preview: true))
        panel.contentView = view
        Task { @MainActor in
            @MainActor func capture(_ name: String, _ height: CGFloat = 600, dark: Bool = false) async {
                panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let width: CGFloat = [.search, .settings, .dictation].contains(model.route) ? 600 : 700
                panel.setContentSize(.init(width: width, height: height))
                try? await Task.sleep(nanoseconds: 300_000_000)
                view.layoutSubtreeIfNeeded()
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(
                    to: URL(fileURLWithPath: "/tmp/switcharoo-readme-" + name + ".png"))
            }
            model.usage.pinned = []
            for corner in CornerStyle.allCases {
                Workspace.shared.edit { $0.corners = corner }
                await capture(corner.rawValue, 72)
                await capture(corner.rawValue + "-dark", 72, dark: true)
            }
            Workspace.shared.edit { $0.corners = .rounded }
            await capture("compact", 72)
            model.query = "Finder"
            await capture("launcher", 180)
            model.query = "now"
            await capture("now", 72)
            await capture("now-dark", 72, dark: true)
            model.query = "https://example.com"
            await capture("web", 72)
            await capture("web-dark", 72, dark: true)
            model.query = "1GB"
            await capture("size", 220)
            model.query = "1GB per second"
            await capture("rate", 220)
            model.query = "(1GB per second) in Mb"
            await capture("calculator", 220)
            model.query = ""
            model.navigate(.settings)
            await capture("settings", model.settingsHeight)
            await capture("settings-dark", model.settingsHeight, dark: true)
            Dictation.shared.scan()
            model.openSection("Voice")
            await capture("voice-settings", model.settingsHeight)
            model.openSection("General")
            model.settingsFilter = "voice"
            await capture("filter", model.settingsHeight)
            model.settingsFilter = ""
            model.openSection("Search")
            await capture("search", model.settingsHeight)
            model.settingsSection = "Menu bar"
            await capture("menu", model.settingsHeight)
            model.openSection("Layout")
            Workspace.shared.addWidget(.clock, label: "London", zone: "Europe/London")
            Workspace.shared.addWidget(.date)
            Workspace.shared.edit { cfg in
                cfg.clocks[0].x = 0.18
                cfg.clocks[0].y = 0.28
                cfg.clocks[1].x = 0.82
                cfg.clocks[1].y = 0.28
                cfg.clocks[1].background = false
            }
            await capture("layout", 550)
            model.settingsSection = "Shortcuts"
            await capture("shortcuts", model.settingsHeight)
            model.navigate(.windowControls)
            await capture("windows")
            WMPreferencesState.shared.editing = true
            await capture("editor")
            model.navigate(.search)
            let note = """
                # A quieter workspace
                The fastest way to keep a thought is to give it **somewhere to land**.

                ## Before the next meeting
                - [x] Collect the notes from yesterday
                - [ ] Compare the two launch flows
                - [ ] Send a short recap to the team

                > Keep the decisions. Leave out the running commentary.

                ## A question for the team
                What should be one shortcut away, even when another app is full screen?
                """
            model.stage(note)
            await capture("paste", 72)
            await capture("paste-dark", 72, dark: true)
            if let item = model.selectedVisibleResult { model.choose(item) }
            await capture("reader")
            let snippet = Snippet(
                title: "Meeting recap",
                text:
                    "Turn the notes below into a short recap.\n\nStart with decisions. Group the next steps by owner, and finish with any open questions."
            )
            Workspace.shared.update(
                Snippet(title: "Writing style", text: "Use plain language and short paragraphs."))
            Workspace.shared.update(snippet)
            model.draft = snippet
            model.navigate(.snippets)
            await capture("snippets")
            model.draft.text += "\n\nUse plain language and short paragraphs."
            await capture("combined")
            Dictation.shared.scan()
            model.navigate(.dictation)
            await capture("voice", 400)
            Dictation.shared.transcript = "The meeting starts at 9 tomorrow morning."
            await capture("transcript", 400)
            model.navigate(.schedule)
            await capture("schedule")
            model.navigate(.timers)
            await capture("timers", dark: true)
            model.settingsSection = "General"
            model.navigate(.settings)
            await capture("dark", model.settingsHeight, dark: true)
            NSApp.terminate(nil)
        }
    }

    static func renderSwitcherModes() {
        let view = SwitcherView(frame: CGRect(x: 0, y: 0, width: SwitcharooSearchMetrics.panelWidth, height: 200))
        let samples = [
            ("ChatGPT", "A conversation", "com.openai.codex"), ("Dia", "A browser tab", "company.thebrowser.dia"),
            ("Emacs", "notes.org", "org.gnu.Emacs"),
        ]
        view.rows = samples.enumerated().map { index, sample in
            let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: sample.2).map {
                NSWorkspace.shared.icon(forFile: $0.path)
            }
            return WindowRecord(
                windowID: UInt32(index + 1), pid: 0, appName: sample.0, title: sample.1, icon: icon)
        }
        view.selected = 0
        let window = NSPanel(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        for quick in [false, true] {
            view.quickMode = quick
            view.setFrameSize(
                CGSize(width: SwitcharooSearchMetrics.panelWidth, height: (quick ? 0 : 50) + 28 + 36 * 3))
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            let mode = quick ? "command-tab" : "option-tab"
            try? rep.representation(using: .png, properties: [:])?.write(
                to: URL(fileURLWithPath: "/tmp/switcharoo-style-" + mode + ".png"))
        }
    }
}
