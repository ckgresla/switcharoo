import AppKit
import SwiftUI

extension App {
    @MainActor private func checkMeterLifecycle(_ item: PlayingTrack) {
        final class Meter: PlaybackMeter {
            var pid: pid_t?
            var emit: ((Double?) -> Void)?
            func start(track: PlayingTrack, receive: @escaping (Double?) -> Void) {
                pid = track.pid
                emit = receive
            }
            func stop() { pid = nil; emit = nil }
        }
        let suite = "switcharoo.audio-test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let meter = Meter()
        let player = NowPlaying(meter: meter, defaults: defaults)
        player.receive(item)
        precondition(player.visualizing && meter.pid == nil)
        player.setVisible(true)
        precondition(meter.pid == item.pid)
        meter.emit?(0.7)
        precondition(player.levels.gain > 0)
        var other = item
        other.bundle = "other.player"
        other.pid = 123
        player.receive(other)
        precondition(meter.pid == 123 && player.levels.gain == 0)
        meter.emit?(nil)
        precondition(player.meterUnavailable && player.visualizing)
        player.toggleMeter()
        player.receive(item)
        precondition(meter.pid == nil && !NowPlaying(defaults: defaults).visualizing)
        player.toggleMeter()
        precondition(meter.pid == item.pid && NowPlaying(defaults: defaults).visualizing)
        other.playing = false
        player.receive(other)
        precondition(meter.pid == nil)
        player.receive(item)
        player.setVisible(false)
        precondition(meter.pid == nil)
        print("Meter default, handoff, unavailable audio, opt-out, pause and visibility passed")
    }

    @MainActor private func checkPlaybackAndCorners() {
        let now = Date(timeIntervalSince1970: 500)
        var payload: [String: Any] = [
            "title": "Example", "artist": "Studio", "playing": true,
            "timestampEpochMicros": 496_000_000, "elapsedTimeMicros": 12_000_000,
            "durationMicros": 180_000_000, "playbackRate": 1.5, "processIdentifier": 42,
            "supportedCommands": [["id": 0, "enabled": true], ["id": 24, "enabled": true],
                                  ["id": 4, "enabled": false], ["id": 1, "enabled": true]]
        ]
        let model = NowPlaying()
        let item = PlayingTrack.parse(payload, now: now)!
        checkMeterLifecycle(item)
        precondition(item.current(now) == 18 && item.seek(0.25) == ["seek", "45000000"])
        precondition(item.seek(-1) == ["seek", "0"] && item.seek(.nan) == nil)
        precondition(!item.supports(4) && item.toggle == 1)
        model.receive(item)
        model.receive(nil)
        precondition(model.track?.title == "Example" && model.track?.playing == false && model.track?.seek(1) == nil)
        payload["title"] = "Browser playback"
        payload["bundleIdentifier"] = "test.browser"
        payload["durationMicros"] = 0
        model.receive(PlayingTrack.parse(payload))
        precondition(model.track?.title == "Browser playback" && model.track?.seek(0.5) == nil)
        var peaks = WaveformHistory()
        peaks.add(0.4, fraction: 0.2)
        peaks.add(0.8, fraction: 0.2)
        peaks.add(1.2, fraction: 1)
        precondition(peaks.bins[20] == 0.8 && peaks.bins[50] == 0 && peaks.bins[99] == 1)
        let width = MusicCard.openSize.width - 44
        precondition(PlaybackWave.fraction(at: 0, width: width) == 0)
        precondition(PlaybackWave.fraction(at: width, width: width) == 1)
        precondition(PlaybackWave.fraction(at: width / 2, width: width) == 0.5)
        for p in [0.0, 0.22, 0.5, 0.98, 1.0] {
            let x = PlaybackWave.margin + (width - 2 * PlaybackWave.margin) * p
            precondition(abs(PlaybackWave.fraction(at: x, width: width) - p) < 0.00001)
        }
        let energy = PlaybackEnergy()
        func measure(_ amplitude: Float) -> Double {
            let pcm = (0..<1920).map { amplitude * sin(2 * Float.pi * Float($0) / 48) }
            energy.append(pcm, count: pcm.count)
            return energy.take()
        }
        let quiet = measure(0.018)
        let loud = measure(0.36)
        precondition(quiet > 0 && loud > 3 * quiet && loud <= 1)
        precondition(energy.take() == 0 && measure(0) == 0)
        for _ in 0..<16 { peaks.add(loud, fraction: nil) }
        var wave = PlaybackWave(samples: WaveAmplitudes(peaks), progress: 0.5)
        let positions = (0...100).map { Double($0) / 100 }
        precondition(wave.offset(0.5) == 0)
        precondition(positions.prefix(50).contains { abs(wave.offset($0)) > 0.2 })
        precondition(positions.suffix(50).contains { abs(wave.offset($0)) > 0.2 })
        let steady = wave.samples
        peaks.add(loud, fraction: nil)
        precondition(steady == WaveAmplitudes(peaks))
        for miniature in [true, false] {
            wave.miniature = miniature
            wave.samples = steady
            let high = positions.map { abs(wave.offset($0)) }.max()!
            var changing = peaks
            for _ in 0..<16 { changing.add(quiet, fraction: nil) }
            wave.samples = WaveAmplitudes(changing)
            precondition(positions.map { abs(wave.offset($0)) }.max()! < high / 3)
            for _ in 0..<4 { changing.add(0, fraction: nil) }
            wave.samples = WaveAmplitudes(changing)
            precondition(wave.samples == .zero && positions.allSatisfy { wave.offset($0) == 0 })
        }
        print("Audio-driven waveforms passed (PCM, silence, steady tones and volume changes)")
        for frame in [CGRect(x: -1920, y: 200, width: 1920, height: 1080), CGRect(x: 0, y: 0, width: 1512, height: 982)] {
            let corners = CornerInfill.corners(frame)
            precondition(corners.count == 4 && corners.allSatisfy { frame.contains($0) })
            for corner in corners {
                let view = InfillView(frame: .init(origin: .zero, size: corner.size))
                view.displaySize = frame.size
                view.setBoundsOrigin(.init(x: corner.minX - frame.minX, y: corner.minY - frame.minY))
                let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: image)
                let x = corner.minX == frame.minX ? 1 : image.pixelsWide - 2
                let y = corner.minY == frame.minY ? image.pixelsHigh - 2 : 1
                precondition(image.colorAt(x: x, y: y)!.alphaComponent > 0.9)
                precondition(image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh / 2)!.alphaComponent < 0.1)
            }
        }
        print("Now Playing handoff, seek, playback controls, history gaps and multi-display corner masks passed")
    }

    @MainActor private func checkTemporalTyping() async {
        let phrase = "now minus tomorrow in minutes"
        for pace in [24, 135] {
            let search = LauncherModel()
            let calculator = CalculatorModel()
            var heights: [CGFloat] = []
            func sample() {
                let height = search.searchHeight(calculator, count: 0)
                if height != heights.last { heights.append(height) }
            }
            calculator.didChange = { sample() }
            for character in phrase {
                search.query.append(character)
                sample()  // SwiftUI can render before onChange.
                calculator.update(search.calculatorQuery)
                sample()
                try? await Task.sleep(for: .milliseconds(pace))
                sample()
                if TemporalInput.unfinished(search.query) { precondition(!calculator.canCopy) }
                if search.query.count < "now minus tomorrow".count { precondition(heights == [0], search.query) }
            }
            for _ in 0..<120 where calculator.pending { try? await Task.sleep(for: .milliseconds(20)) }
            sample()
            precondition(heights == [0, 148] && calculator.canCopy, "Unexpected result heights \(heights)")
            precondition(calculator.answer?.kind == "Unit conversion")
            calculator.didChange = nil
            print("Temporal typing at \(pace) ms per key, result heights \(heights), minutes ready")
        }
    }

    private func checkDictationTargets() {
        precondition(!DictationTarget.allowsApp(nil))
        precondition(!DictationTarget.allowsApp("com.apple.finder"))
        precondition(!DictationTarget.allowsApp("com.apple.dock"))
        precondition(DictationTarget.allowsApp("com.openai.codex"))
        func accepts(_ role: String, _ subrole: String = "", enabled: Bool = true,
                     focused: Bool = true, editable: Bool? = nil, writable: String? = nil) -> Bool {
            var values: [String: AnyObject] = [kAXRoleAttribute: role as NSString, kAXSubroleAttribute: subrole as NSString,
                kAXEnabledAttribute: enabled as NSNumber, kAXFocusedAttribute: focused as NSNumber]
            if let editable { values["AXIsEditable"] = editable as NSNumber }
            return DictationTarget.accepts(values) { $0 == writable }
        }
        precondition(!accepts(kAXGroupRole, "AXLandmarkRegion"))
        precondition(!accepts(kAXButtonRole, writable: kAXValueAttribute))
        precondition(!accepts(kAXTextFieldRole, kAXSecureTextFieldSubrole, editable: true))
        precondition(!accepts(kAXTextAreaRole, editable: false, writable: kAXValueAttribute))
        precondition(!accepts(kAXTextFieldRole, enabled: false, editable: true))
        precondition(!accepts(kAXTextFieldRole, focused: false, editable: true))
        precondition(!accepts(kAXTextAreaRole, writable: kAXSelectedTextRangeAttribute))
        precondition(accepts(kAXTextAreaRole, writable: kAXSelectedTextAttribute))
        precondition(accepts(kAXTextFieldRole, writable: kAXValueAttribute))
        precondition(accepts(kAXGroupRole, editable: true))
        let a = DictationTarget(pid: 42, field: AXUIElementCreateApplication(42))
        let b = DictationTarget(pid: 42, field: AXUIElementCreateApplication(43))
        let recorded = TextDelivery.Destination.recorded(a)
        precondition(recorded.accepts(a) && !recorded.accepts(b) && !recorded.accepts(nil))
        precondition(!TextDelivery.Destination.recorded(nil).accepts(a))
        precondition(!TextDelivery.Destination.reviewed.accepts(nil))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("Before", forType: .string)
        TextDelivery.insert("Clipboard only", restore: true, destination: .recorded(nil), board: board)
        precondition(board.string(forType: .string) == "Clipboard only")
        print("Dictation clipboard fallback, Finder exclusion, editable fields and focus changes passed")
    }

    /// No hotkeys, general clipboard writes, microphone access, or global preferences.
    func workspaceChecks() {
        checkDictationTargets()
        precondition(VoiceVocabulary.lines(" Acme \n ACME\n New York \n") == ["Acme", "New York"])
        let packet = try! VoiceVocabulary(words: ["Switcharoo"], fillers: ["hmm"]).packet()
        precondition(packet.count > 4 && packet.dropFirst(4).first == 123)
        precondition((try? VoiceVocabulary(words: Array(repeating: "test", count: 501)).packet()) == nil)
        let board = NSPasteboard.withUniqueName()
        board.setString("Before", forType: .string)
        let saved = ClipboardSnapshot(board: board)!
        board.clearContents()
        board.setString("Dictated", forType: .string)
        saved.restore(on: board, ifUnchanged: board.changeCount)
        precondition(board.string(forType: .string) == "Before")
        let change = board.changeCount
        board.clearContents()
        board.setString("New copy", forType: .string)
        saved.restore(on: board, ifUnchanged: change)
        precondition(board.string(forType: .string) == "New copy")
        board.releaseGlobally()
        let store = Workspace.shared
        let model = LauncherModel()
        precondition(store.directory == nil)
        let app = LaunchableApplication(
            name: "Demo", url: URL(fileURLWithPath: "/Demo.app"), bundleID: "test.demo")
        func matches(_ query: String) -> [LauncherResult] {
            model.query = query
            return model.results(apps: [app])
        }
        precondition(!model.showingCommands)
        model.showingCommands = true
        precondition(!LauncherModel().showingCommands)
        store.edit { $0.fullLauncher = true }
        precondition(LauncherModel().showingCommands)
        store.edit { $0.fullLauncher = false }
        model.resetBrowsing()
        precondition(!model.showingCommands)
        let catalogIDs = Set(matches("").map(\.id))
        precondition(catalogIDs == ["timers", "dictation", "settings", "calculator", "snippets", "explorer", "system-appearance", "app:/Demo.app"])
        precondition(matches("My Schedule").isEmpty && !store.config.visibleMenu.contains(.schedule))
        for query in ["appearance", "toggle system appearance", "dark mode", "light mode", "toggle appearance"] {
            let results = matches(query)
            precondition(results.map(\.id) == ["system-appearance"])
            guard case .toggleSystemAppearance = results[0].action else { fatalError("Wrong appearance action") }
            precondition(LauncherItemAction.actions(for: results[0], model: model).first?.title == "Toggle Appearance")
        }
        var dark = false
        let theme = SystemAppearance(isDark: { dark }, setDark: { dark = $0 })
        theme.toggle()
        precondition(dark)
        theme.toggle()
        precondition(!dark && matches("left half").isEmpty)
        print("System appearance command and light/dark round trip passed with a simulated session")
        precondition(!LauncherItemAction.actions(for: LauncherModel.barContext, model: model).contains { $0.id == "appearance" })
        let json = """
        {"SPBluetoothDataType":[{"device_connected":[{"Mouse":{"device_batteryLevelMain":"87%"}},
        {"Buds":{"device_batteryLevelLeft":"35 %","device_batteryLevelRight":"0%","device_batteryLevelCase":"-1%"}}],
        "device_not_connected":[{"Keyboard":{"device_batteryLevelMain":"81%"}}]}]}
        """
        let localBatteries = PowerLevel.local()
        precondition(localBatteries.allSatisfy { (0...100).contains($0.percent) })
        print("Local power sources read:", localBatteries.count)
        let power = PowerLevel.connected(Data(json.utf8))
        precondition(power.map(\.percent) == [87,35,0] && PowerLevel.connected(Data()).isEmpty)
        print("Compact and Full defaults, search scope, and accessory power parsing passed")
        precondition(matches("Demo").first?.id == "app:/Demo.app")
        store.edit { $0.sources = [] }
        precondition(matches("Demo").isEmpty)
        precondition(matches("").map(\.id) == ["settings"])
        precondition(matches("https://example.com").isEmpty)
        precondition(matches("Settings").contains { $0.id == "settings" })
        _ = matches("123+456")
        precondition(model.calculatorQuery.isEmpty)
        store.edit { $0.sources = SearchSource.allCases }
        precondition(model.calculatorQuery == "123+456")
        let calculator = CalculatorModel()
        func composer(_ text: String) -> LauncherModel.Intent {
            model.updateQuery(text)
            return model.composerIntent(calculator, apps: [app])
        }
        precondition(composer("") == .search && composer("  ") == .search)
        precondition(composer("Demo") == .search && composer("Timers") == .search)
        store.edit { $0.sources = [.snippets] }
        precondition(composer("what in tarnation") == .freeText)
        precondition(model.searchHeight(calculator, count: 0) == 112 && !model.staged)
        store.edit { $0.sources = [] }
        precondition(composer("what in tarnation") == .search)
        store.edit { $0.sources = SearchSource.allCases }
        precondition(composer("https://example.com") == .web && composer("now") == .calculator)
        print("Launcher distinguishes free text, search results, links and calculator input")
        model.query = " now "
        calculator.update(model.calculatorQuery)
        precondition(calculator.canCopy && model.isNow && model.intent(answer: true) == .calculator)
        precondition(model.searchHeight(calculator, count: 4) == 0)
        model.navigate(.settings)
        model.openSection("Voice")
        model.settingsFilter = "model"
        model.back()
        precondition(model.settingsFilter.isEmpty && model.settingsSection == "Voice")
        model.back()
        precondition(model.settingsSection == "General" && model.route == .settings)
        model.back()
        precondition(model.route == .search && model.query == " now ")
        precondition(
            SettingsNavigation.step(0, by: -1, count: 4) == 3 && SettingsNavigation.step(3, by: 1, count: 4) == 0)
        precondition(SettingsNavigation.matches("Open at login", filter: "LOG op"))
        precondition(!SettingsNavigation.matches("Voice", filter: "Search"))
        model.navigate(.settings)
        model.openSection("Layout")
        precondition(model.editingLayout && model.settingsHeight == LauncherPlacement.barSize.height)
        model.addingWidget = true
        model.back()
        precondition(model.editingLayout && !model.addingWidget)
        model.back()
        precondition(model.route == .search && model.query == " now ")
        let link = matches("https://example.com")
        precondition(link.first?.id == "open-url" && model.intent(answer: true) == .web)
        precondition(model.searchHeight(calculator, count: 1) == 0 && model.calculatorQuery.isEmpty)
        let lookup = matches("weather in London")
        precondition(lookup.first?.id == "google-lookup" && model.calculatorQuery.isEmpty)
        precondition(model.intent(answer: true) == .google && model.searchHeight(calculator, count: 1) == 0)
        model.choose(lookup[0])
        precondition(model.route.isLookup)
        model.back()
        precondition(model.route == .search && model.query == "weather in London")
        store.edit { $0.sources.removeAll { $0 == .google } }
        precondition(matches("weather in London").isEmpty && model.lookup == nil)
        store.edit { $0.sources = SearchSource.allCases }
        calculator.update("")
        model.query = ""
        model.showingCommands = false
        precondition(model.intent(answer: false) == .search && model.searchHeight(calculator, count: 0) == 0)
        let note = "# Findings\n\n- One\n- Two\n\n> Next steps\n\n~~~\na = b\n~~~"
        model.stage(note)
        precondition(model.query == "Findings" && model.intent(answer: true) == .document)
        precondition(model.searchHeight(calculator, count: 1) == 0)
        let result = model.results(apps: [app])
        precondition(result.count == 1 && result.first?.id == "reader")
        precondition(model.calculatorQuery.isEmpty && model.query != note)
        model.choose(result[0])
        precondition(model.route == .reader && model.query.isEmpty && model.document == note)
        model.hide(suspend: true)
        model.open(model.route, resume: true)
        precondition(model.route == .reader && model.document == note)
        let org = ReadingBlock.parse("#+TITLE: Notes\n* TODO Review\n- [X] A task\n#+begin_src swift\n* raw\n#+end_src")
        precondition(org.count == 4)
        guard case .heading(1) = org[0].kind, case .heading(2) = org[1].kind, case .code = org[3].kind
        else { fatalError("Bad Org blocks") }
        precondition(String(org[3].body.characters) == "* raw")
        let blocks = ReadingBlock.parse(note)
        precondition(blocks.count == 5)
        guard case .heading(1) = blocks[0].kind, case .code = blocks[4].kind else {
            fatalError("Bad Markdown blocks")
        }
        model.back()
        precondition(model.document.isEmpty && store.snippets.isEmpty)
        let item = Snippet(title: "Review checklist", text: note)
        store.update(item)
        precondition(matches("Review checklist").first?.id == "snippet:" + item.id.uuidString)
        model.editSnippet("First")
        precondition(model.snippetEditor && model.draft.text == "First")
        model.back()
        precondition(!model.snippetEditor && model.route == .snippets)
        model.back()
        precondition(model.route == .search)
        store.update(item, remove: true)
        precondition(matches("Review checklist").isEmpty)
        buildPanel()
        final class ProbeWindow: NSWindow {
            var closeRequests = 0
            override func performClose(_ sender: Any?) { closeRequests += 1 }
        }
        let textWindow = ProbeWindow(contentRect: .init(x: 0, y: 0, width: 720, height: 640),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        textWindow.contentView = NSHostingView(rootView: ReaderBody(source: "# Test"))
        handleCommandQ(in: textWindow)
        handleCommandQ(in: nil)
        precondition(textWindow.closeRequests == 1 && !textWindow.isVisible)
        print("Command-Q targets only the front Text window and leaves the app running")
        let fixture = (1...31).map {
            WindowRecord(windowID: UInt32($0), pid: 10, appName: "Example", title: "Row \($0)", icon: nil)
        }
        page(fixture, at: 0)
        view.quickMode = false
        view.setFrameSize(view.panelSize)
        precondition(view.panelSize.width == LauncherPlacement.barSize.width)
        precondition(view.rowIndex(at: CGPoint(x: 40, y: 71)) == nil)
        for i in rows.indices {
            let frame = view.rowFrame(i)
            precondition(view.bounds.contains(frame))
            precondition(view.rowIndex(at: CGPoint(x: frame.midX, y: frame.midY)) == i)
            precondition(view.rowIndex(at: CGPoint(x: 1, y: frame.midY)) == nil)
        }
        precondition(view.rowIndex(at: CGPoint(x: 40, y: view.panelSize.height - 1)) == nil)
        let frames = rows.indices.map(view.rowFrame)
        view.quickMode = true
        view.setFrameSize(view.panelSize)
        precondition(view.panelSize == CGSize(width: 600, height: CGFloat(28 + rows.count * 42)))
        for i in rows.indices {
            let frame = view.rowFrame(i)
            precondition(frame == frames[i].offsetBy(dx: 0, dy: 14 - SwitcharooSearchMetrics.rowHeight))
            precondition(view.rowIndex(at: CGPoint(x: frame.midX, y: frame.midY)) == i)
        }
        precondition(view.searchField.isHidden && view.rowFrame(0).minY == 14)
        view.quickMode = false
        view.rows = []
        view.query = "no match"
        precondition(view.panelSize == LauncherPlacement.barSize)
        view.query = ""
        page(fixture, at: 0)
        print("Window Search field, 12 hit targets, compact no-match and Quick Switcher geometry passed")
        for i in 0..<31 {
            precondition(rows[selected].windowID == UInt32(i + 1))
            cycle(reverse: false)
        }
        precondition(rows[selected].windowID == 1)
        cycle(reverse: true)
        precondition(rows[selected].windowID == 31)
        let catalog = (1...1000).map { SearchKey("Application \($0)", "tool") }
        var elapsed: [Double] = []
        for _ in 0..<30 {
            let start = CACurrentMediaTime()
            let ordinals = SearchKey.matches("app 82", in: catalog)
            precondition(ordinals.contains(81))
            elapsed.append((CACurrentMediaTime() - start) * 1000)
        }
        print("Workspace routes and switcher paging passed. 1,000-item search median \(elapsed.sorted()[15]) ms")
        Task { @MainActor in
            await self.checkTemporalTyping()
            self.checkPlaybackAndCorners()
            await self.checkTypingCorners()
            await self.checkWindowMotion()
            await self.offscreenSettingsChecks()
            NSApp.terminate(nil)
        }
    }
}
