import AppKit
import SwiftUI

/// Renders both existing switcher modes from the same sample rows and production view.
enum LauncherDiagnostics {
    static let timers = CountdownModel.sample()
    static let exampleFiles: [SearchHit] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [("Documents/Design/Studio lighting.pdf", SearchHit.Kind.name),
                ("Library/Mobile Documents/com~apple~CloudDocs/Design/Studio references", .name),
                ("Downloads/Studio floor plan.png", .name),
                ("Documents/Projects/Field notes.md", .content),
                ("Documents/Spaces/Workshop layout.pdf", .related)]
            .map { SearchHit(file: home.appendingPathComponent($0.0, isDirectory: false), kind: $0.1,
                             folder: $0.0.hasSuffix("references")) }
    }()
    /// Documentation captures use production views offscreen, with sample data and
    /// isolated launcher preferences. No hotkeys, calendar access, or focus changes.
    static func renderReadme() {
        renderSwitcherModes()
        ApplicationCatalog.shared.refresh()
        CalculatorEngine.shared.prewarm()
        let model = LauncherModel()
        model.usage = LauncherUsage()
        model.recentApps = []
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
            @MainActor func component<V: View>(_ name: String, _ body: V, width: CGFloat, height: CGFloat) async {
                let host = NSHostingView(rootView: body)
                let surface = NSPanel(
                    contentRect: CGRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless],
                    backing: .buffered, defer: false)
                surface.appearance = NSAppearance(named: .aqua)
                surface.isOpaque = false
                surface.backgroundColor = .clear
                surface.contentView = host
                try? await Task.sleep(nanoseconds: 120_000_000)
                host.layoutSubtreeIfNeeded()
                precondition(!surface.isVisible)
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                    fatalError("No sample surface")
                }
                host.cacheDisplay(in: host.bounds, to: rep)
                try! rep.representation(using: .png, properties: [:])!.write(
                    to: URL(fileURLWithPath: "/tmp/switcharoo-readme-" + name + ".png"))
            }
            @MainActor func capture(
                _ name: String, _ height: CGFloat = 600, dark: Bool = false, fast: Bool = false
            ) async {
                panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let width: CGFloat =
                    [.search, .settings, .dictation, .snippets, .timers, .calculator].contains(model.route) ? 600 : 700
                panel.setContentSize(.init(width: width, height: height))
                try? await Task.sleep(nanoseconds: fast ? 38_000_000 : 330_000_000)
                precondition(!panel.isVisible)
                view.layoutSubtreeIfNeeded()
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(
                    to: URL(fileURLWithPath: "/tmp/switcharoo-readme-" + name + ".png"))
            }
            if CommandLine.arguments.contains("--adaptive-preview") {
                Workspace.shared.edit { $0.motion = .instant }
                model.navigate(.calculator)
                for (label, query) in [("empty", ""), ("date-answer", "today"), ("sine", "sin(x)"),
                                       ("compare", "sin(x); cos(x)"), ("circle", "x²+y²=4"),
                                       ("parameter", "a*x² + b"), ("unit", "8 km in mi")] {
                    model.query = query
                    try? await Task.sleep(for: .milliseconds(450))
                    precondition(calculator.query == query)
                    if calculator.plotting {
                        precondition(calculator.graph.curves.first?.points.isEmpty == false && calculator.answer == nil)
                    } else if !query.isEmpty {
                        precondition(calculator.canCopy && calculator.graph.curves.isEmpty)
                    }
                    await capture(label, calculator.workspaceHeight)
                    await capture(label + "-dark", calculator.workspaceHeight, dark: true)
                }
                model.navigate(.search)
                model.query = "sin(x)"
                await capture("inline-graph", 416)
                model.query = "toggle system appearance"
                await capture("toggle-system", LauncherPlacement.barSize.height + 112)
                model.query = "what in tarnation"
                await capture("free-text", LauncherPlacement.barSize.height + 112)
                precondition(model.composerIntent(calculator, apps: ApplicationCatalog.shared.applications) == .freeText)
                model.query = "studio"
                precondition(model.cycleScope(1))
                await capture("file-mode", LauncherPlacement.barSize.height + ScopedResults.height)
                await capture("file-mode-dark", LauncherPlacement.barSize.height + ScopedResults.height, dark: true)
                precondition(model.cycleScope(-1) && model.scope == .main && model.query == "studio")
                model.query = ""
                Workspace.shared.edit { $0.motion = .smooth }
                model.navigate(.settings)
                model.openSection("Tab modes")
                await capture("tab-modes", model.settingsHeight)
                model.openSection("Animations")
                try? await Task.sleep(for: .seconds(1.7))
                await capture("animation-stage", model.settingsHeight)
                await capture("animation-stage-dark", model.settingsHeight, dark: true)
                await component("overlay", CompactVoice(voice: .shared, preview: true)
                    .background(.white, in: Capsule()), width: 172, height: 40)
                await component("overlay-dark", CompactVoice(voice: .shared, preview: true)
                    .background(Color(white: 0.137), in: Capsule()).environment(\.colorScheme, .dark), width: 172, height: 40)
                await component("listening", CompactVoice(voice: .shared, preview: true,
                    sample: "Let’s move the design review to Friday morning.")
                    .background(.white, in: RoundedRectangle(cornerRadius: 24)), width: 392, height: 116)
                await component("transcribing", CompactVoice(voice: .shared, preview: true, working: true)
                    .background(.white, in: Capsule()), width: LauncherPlacement.voicePill.width, height: LauncherPlacement.voicePill.height)
                await component("processing-live", CompactVoice(voice: .shared, preview: true,
                    sample: "Let’s move the design review to Friday morning.", working: true)
                    .background(.white, in: RoundedRectangle(cornerRadius: 24)), width: 392, height: 116)
                let demoClock = ClockWidget(zone: ClockWidget.systemZone, label: "Music", kind: .music)
                for dark in [false, true] {
                    let theme = dark ? "dark" : "light"
                    await component("music-" + theme, MusicCard(player: .example, clock: demoClock)
                        .environment(\.colorScheme, dark ? .dark : .light),
                        width: demoClock.size.width, height: demoClock.size.height)
                    await component("player-" + theme, MusicCard(player: .example, clock: demoClock, expanded: true)
                        .environment(\.colorScheme, dark ? .dark : .light),
                        width: MusicCard.openSize.width, height: MusicCard.openSize.height)
                }
                model.openSection("General")
                await capture("general-infill", model.settingsHeight)
                await component("widget-picker", WidgetComposer(close: {}).background(.white, in: RoundedRectangle(cornerRadius: 19)),
                    width: 316, height: 450)
                await component("clock-styles", HStack(spacing: 24) {
                    ForEach(WidgetStyle.allCases, id: \.self) { style in
                        ClockFace(clock: ClockWidget(zone: ClockWidget.systemZone, label: "Local", style: style))
                    }
                }.frame(width: 730, height: 158).background(Color(white: 0.93)), width: 730, height: 158)
                print("Offscreen adaptive calculator, voice and clock preview checks passed")
                NSApp.terminate(nil)
                return
            }
            model.usage.pinned = []
            for corner in CornerStyle.allCases {
                Workspace.shared.edit { $0.corners = corner }
                await capture(corner.rawValue, 72)
                await capture(corner.rawValue + "-dark", 72, dark: true)
            }
            Workspace.shared.edit { $0.corners = .rounded }
            await capture("compact", 72)
            Workspace.shared.edit { $0.showTimers = true }
            await capture("active-timer", 72)
            Workspace.shared.edit { $0.showTimers = false }
            model.showingCommands = true
            model.selectedID = model.results(apps: ApplicationCatalog.shared.applications).first?.id ?? ""
            await capture("full", 464)
            model.showingCommands = false
            model.query = "Finder"
            await capture("launcher", 184)
            model.query = "now"
            await capture("now", 72)
            await capture("now-dark", 72, dark: true)
            model.query = "https://example.com"
            await capture("web", 72)
            await capture("web-dark", 72, dark: true)
            model.query = "weather in London"
            await capture("lookup", 72)
            model.query = "1GB"
            await capture("size", 220)
            model.query = "1GB per second"
            await capture("rate", 220)
            model.query = "(1GB per second) in Mb"
            await capture("calculator", 220)
            model.query = ""
            model.navigate(.settings)
            await capture("settings", model.settingsHeight)
            model.filterPinned = true
            await capture("settings-filter-open", model.settingsHeight)
            model.filterPinned = false
            await capture("settings-dark", model.settingsHeight, dark: true)
            model.openSection("Animations")
            await capture("animations", model.settingsHeight)
            model.openSection("General")
            for motion in PanelMotion.allCases {
                Workspace.shared.edit { $0.motion = motion }
                await capture("motion-" + motion.rawValue, model.settingsHeight)
            }
            Workspace.shared.edit { $0.motion = .smooth }
            await capture("radius-default", model.settingsHeight)
            for r in stride(from: 25, through: 7, by: -1) {
                Workspace.shared.previewRadius = Double(r)
                await capture("radius-" + String(r), model.settingsHeight, fast: true)
            }
            Workspace.shared.setRadius(7)
            await capture("radius-flat", model.settingsHeight)
            Workspace.shared.usePreset(.rounded)
            Dictation.shared.scan()
            model.openSection("Voice")
            await capture("voice-settings", model.settingsHeight)
            model.openSection("Vocabulary")
            await capture("vocabulary", model.settingsHeight)
            model.openSection("General")
            model.settingsFilter = "voice"
            await capture("filter", model.settingsHeight)
            model.settingsFilter = ""
            model.openSection("Search")
            await capture("search", model.settingsHeight)
            model.settingsSection = "Menu bar"
            await capture("menu", model.settingsHeight)
            model.openSection("Layout")
            await capture("layout", 72)
            Workspace.shared.setRadius(9)
            await capture("layout-flat", 72)
            for r in 9...32 {
                Workspace.shared.previewRadius = Double(r)
                await capture("grip-" + String(r), 72, fast: true)
            }
            Workspace.shared.setRadius(32)
            await capture("layout-round", 72)
            model.navigate(.search)
            await capture("bar-round", 72)
            model.navigate(.settings)
            Workspace.shared.usePreset(.rounded)
            await component(
                "picker", WidgetComposer(close: {}).background(.white, in: RoundedRectangle(cornerRadius: 19)),
                width: 316, height: 450)
            await component(
                "clock", ClockFace(clock: ClockWidget(zone: "Europe/London", label: "London", kind: .clock)),
                width: 204, height: 78)
            await component(
                "date",
                ClockFace(
                    clock: ClockWidget(zone: "Europe/London", label: "Date", kind: .date, background: false)),
                width: 204, height: 78)
            model.settingsSection = "Shortcuts"
            await capture("shortcuts", model.settingsHeight)
            model.openSection("Window Management")
            await capture("windows", model.settingsHeight)
            await capture("windows-dark", model.settingsHeight, dark: true)
            WMPreferencesState.shared.editing = true
            await capture("editor", model.settingsHeight)
            WMPreferencesState.shared.editing = false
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
            model.document = """
                #+TITLE: Studio notes
                * Before Friday
                - [X] Choose the *cover* for the print edition
                - [ ] Proof the captions in /both/ languages
                ** Print run
                Start with =120 copies= and check the [[https://example.com][layout]].
                #+begin_quote
                Leave the inside cover blank.
                #+end_quote
                #+begin_src swift
                let copies = 120
                #+end_src
                """
            await capture("org")
            let snippet = Snippet(
                title: "Meeting recap",
                text:
                    "Turn the notes below into a short recap.\n\nStart with decisions. Group the next steps by owner, and finish with any open questions."
            )
            let style = Snippet(title: "Writing style", text: "Use plain language and short paragraphs.")
            Workspace.shared.update(
                Snippet(
                    title: "Code review",
                    text: "Check for regressions and missing tests. Put the most important finding first."))
            Workspace.shared.update(style)
            Workspace.shared.update(snippet)
            model.draft = snippet
            model.navigate(.snippets)
            await capture("snippets", 430)
            model.snippetEditor = true
            await capture("writing", 430)
            model.draft.text += "\n\nKeep it under 150 words."
            await capture("edited", 430)
            Workspace.shared.update(model.draft)
            await capture("saved", 430)
            Dictation.shared.scan()
            model.navigate(.dictation)
            await capture("voice", 400)
            Dictation.shared.transcript = "The meeting starts at 9 tomorrow morning."
            await capture("transcript", 400)
            let history = VoiceHistory.shared
            history.items = ["The meeting starts at 9 tomorrow morning.", "Move the design review to Friday and send the agenda.", "Pick up the prints on the way home."].enumerated().map {
                VoiceEntry(id: Int64($0.offset), date: Date().addingTimeInterval(-Double($0.offset) * 5400), text: $0.element)
            }
            history.show()
            await capture("history", 400)
            history.open(history.items[1])
            history.draft += " Include the latest sketches."
            await capture("edit-voice", 400)
            history.visible = false
            await component("recording", CompactVoice(voice: .shared, preview: true).background(.white, in: Capsule()), width: 172, height: 40)
            for (index, line) in ["The meeting starts", "The meeting starts at nine tomorrow morning."].enumerated() {
                await component("live-\(index)", CompactVoice(voice: .shared, preview: true, sample: line)
                    .background(.white, in: RoundedRectangle(cornerRadius: 24)), width: 392, height: 116)
            }
            model.navigate(.schedule)
            await capture("schedule")
            model.navigate(.timers)
            await capture("timers-light", 394)
            await capture("timers", 394, dark: true)
            timers.creating = true
            timers.draftName = "Reading"
            timers.draftDuration = "In two hours and twenty minutes"
            await capture("new-timer-light", timers.panelHeight)
            await capture("new-timer", timers.panelHeight, dark: true)
            timers.draftDuration = "At 7:30 pm"
            await capture("duration", timers.panelHeight, dark: true)
            timers.creating = false
            timers.now = timers.now.addingTimeInterval(1)
            await capture("tick", 394, dark: true)
            if let first = timers.timers.first {
                timers.pause(first.id)
                await capture("paused", 394, dark: true)
            }
            let seconds = TimerDuration.seconds(timers.draftDuration, now: timers.now)!
            precondition(timers.add(name: timers.draftName, minutes: seconds / 60))
            await capture("started", 394, dark: true)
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
        window.isOpaque = false
        window.backgroundColor = .clear
        func capture(_ mode: String, appearance: NSAppearance.Name? = nil) {
            window.appearance = appearance.flatMap { NSAppearance(named: $0) }
            window.setContentSize(view.panelSize)
            view.layoutSubtreeIfNeeded()
            precondition(!window.isVisible)
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("Missing switcher surface") }
            view.cacheDisplay(in: view.bounds, to: rep)
            try! rep.representation(using: .png, properties: [:])!.write(
                to: URL(fileURLWithPath: "/tmp/switcharoo-style-" + mode + ".png"))
        }
        view.quickMode = true
        capture("command-tab")
        capture("quick", appearance: .aqua)
        capture("quick-dark", appearance: .darkAqua)
        view.quickMode = false
        capture("option-tab")
        capture("window-search", appearance: .aqua)
        capture("window-search-dark", appearance: .darkAqua)
        view.query = "notes"
        view.searchField.stringValue = view.query
        view.rows = filterWindows(view.rows, query: view.query)
        capture("window-filter", appearance: .aqua)
        capture("window-filter-dark", appearance: .darkAqua)
    }
}
