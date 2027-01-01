import Foundation

@main struct WorkspaceTests {
    static func main() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let store = Workspace(directory: temp)
        let initial = store.config
        precondition(initial.cornerInfill != true)
        precondition(initial.launcherScopes == [.main, .files])
        var modes = initial
        modes.snippetsMode = true
        modes.filesMode = false
        modes.fileContents = false
        modes.relatedFiles = false
        let savedModes = try Workspace.decode(JSONEncoder().encode(modes))
        precondition(savedModes == modes && savedModes.launcherScopes == [.main, .snippets])
        var corners = initial
        corners.cornerInfill = true
        let restored = try Workspace.decode(JSONEncoder().encode(corners))
        precondition(restored.cornerInfill == true && restored.cornerRadius == initial.cornerRadius)
        var legacy = initial
        legacy.menu = [.settings, .schedule, .timers]
        legacy.moveMenuItem(.timers, by: -1)
        precondition(legacy.visibleMenu == [.timers, .settings] && legacy.menu[1] == .schedule)
        legacy.sources += [.appearance, .windows, .layouts]
        let upgraded = try Workspace.decode(JSONEncoder().encode(legacy))
        precondition(upgraded.sources == initial.sources && upgraded.menu == legacy.menu)
        precondition(!store.addWidget(.text, label: "No new notes") && WidgetKind.allCases == [.clock, .date, .batteries, .timers, .music])
        precondition(
            store.edit { cfg in
                cfg.sources.removeAll { $0 == .calculator }
                cfg.menu = [.settings, .launcher]
                cfg.clocks = [ClockWidget(zone: "Europe/London", label: "London", x: 0.2, y: 0.9)]
            })
        let good = store.config
        precondition(good != initial && Workspace(directory: temp).config == good)
        precondition(!store.edit { $0.clocks[0].zone = "not-a-timezone" })
        precondition(!store.edit { $0.clocks[0].x = -1 })
        precondition(!store.edit { $0.menu.append(.settings) })
        precondition(!store.edit { $0.version = 42 })
        precondition(store.config == good)
        var snippet = Snippet(title: "Brief", text: "Read this\n\nThen **summarize**.")
        precondition(store.update(snippet))
        snippet.text = "Revision"
        precondition(store.update(snippet))
        precondition(Workspace(directory: temp).snippets == [snippet])
        let config = temp.appendingPathComponent(Workspace.preferences)
        let bytes = try Data(contentsOf: config)
        precondition(!String(decoding: bytes, as: UTF8.self).contains(snippet.text))
        let bad = Data("bad JSON".utf8)
        try bad.write(to: config)
        store.reload()
        precondition(store.config == good && !store.issue.isEmpty)
        precondition(!store.edit { $0.showTime = false })
        let preserved = try Data(contentsOf: config)
        precondition(preserved == bad)
        try bytes.write(to: config)
        store.reload()
        precondition(store.issue.isEmpty)
        precondition(store.update(snippet, remove: true) && Workspace(directory: temp).snippets.isEmpty)
        precondition(!store.update(Snippet()))
        precondition(PasteIntent.isDocument("# Notes"))
        precondition(PasteIntent.isDocument("Header\n\nBody"))
        precondition(PasteIntent.isDocument(String(repeating: "x", count: 900)))
        precondition(!PasteIntent.isDocument("100 km in miles"))
        precondition(!initial.showTime && initial.position == nil)
        precondition(CornerStyle.rounded.next.next.next == .rounded)
        let area = CGRect(x: -1440, y: 42, width: 1440, height: 900)
        let bar = LauncherPlacement.initialBar(on: area)
        precondition(bar.size == CGSize(width: 600, height: 72))
        let pos = LauncherPosition(frame: bar, screen: area, displayID: 4)
        precondition(
            store.edit {
                $0.position = pos
                $0.corners = .flat
                $0.fullLauncher = true
            })
        precondition(store.addWidget(.batteries, display: 4))
        precondition(store.addWidget(.date, display: 4))
        precondition(
            store.edit {
                $0.clocks[1].background = false
                $0.clocks[2].alwaysVisible = true
            })
        let saved = Workspace(directory: temp).config
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        precondition(saved.clocks[2].resolvedZone(local: tokyo) == tokyo)
        precondition(saved.clocks[0].resolvedZone(local: tokyo).identifier == "Europe/London")
        precondition(saved.position?.frame(size: bar.size, on: area) == bar && saved.corners == .flat)
        precondition(!saved.clocks[1].hasBackground && !saved.clocks[1].visible(launcher: false))
        precondition(saved.clocks[1].visible(launcher: true) && saved.clocks[2].visible(launcher: false))
        precondition(saved.clocks.allSatisfy { area.contains($0.frame(in: area)) })
        precondition(!store.addWidget(.clock, label: String(repeating: "x", count: 37)))
        precondition(saved.fullLauncher == true && initial.fullLauncher != true)
        precondition(!store.edit { $0.radius = 37 })
        precondition(!store.edit { $0.radius = -1 })
        store.previewRadius = 18
        precondition(store.currentRadius == 18 && Workspace(directory: temp).config == saved)
        store.setRadius(store.currentRadius)
        precondition(store.previewRadius == nil && Workspace(directory: temp).config.cornerRadius == 18)
        store.setRadius(-1)
        precondition(store.currentRadius == 0)
        store.setRadius(42)
        precondition(store.currentRadius == 36)
        store.usePreset(.soft)
        precondition(store.currentRadius == 17 && store.config.radius == nil)
        for motion in PanelMotion.allCases {
            precondition(store.edit { $0.motion = motion })
            precondition(Workspace(directory: temp).config.motion == motion)
            precondition((motion.duration == 0) == (motion == .instant))
            precondition(motion.progress(-1) == (motion == .instant ? 1 : 0))
            precondition(motion.progress(2) == 1)
            let samples = (0...50).map { motion.progress(Double($0) / 50) }
            precondition(samples == samples.sorted())
        }
        precondition(saved.clocks[0].layout == .standard)
        for style in WidgetStyle.allCases {
            precondition(store.edit { $0.clocks[0].style = style })
            let stored = Workspace(directory: temp).config.clocks[0]
            precondition(stored.layout == style && stored.frame(in: area).size == style.size)
            precondition(area.contains(stored.frame(in: area)))
        }
        precondition(store.edit { $0.clocks[0].style = nil })
        var occupied = [bar] + saved.clocks.map { $0.frame(in: area) }
        for kind in WidgetKind.allCases {
            precondition(store.addWidget(kind, label: "Test", display: 4, area: area, avoiding: bar))
            let next = store.config.clocks.last!.frame(in: area)
            precondition(area.contains(next) && occupied.allSatisfy { !$0.intersects(next) })
            occupied.append(next)
        }
        print("Workspace checks passed (persistence, corruption, snippet isolation, document routing)")
    }
}
