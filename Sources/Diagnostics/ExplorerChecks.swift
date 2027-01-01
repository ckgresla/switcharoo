import AppKit
import Carbon.HIToolbox
import SwiftUI


extension App {
    /// Runs against isolated folders. Keep every window offscreen and substitute
    /// a recorder for Finder and application launches.
    @MainActor func checkExplorer() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: temp) }
        let root = temp.appendingPathComponent("Documents/Studio", isDirectory: true)
        for name in ["Design/Archive", "Design/References", "Documents", "Projects", "Writing", "Design/.drafts"] {
            try fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let folder = root.appendingPathComponent("Design", isDirectory: true)
        let file = folder.appendingPathComponent("Field notes.txt")
        for name in ["Field notes.txt", "Archive/Winter.md", "Palette.org", "Index 10.txt", "Index 2.txt", "Reading list.md"] {
            try "Winter studies\n\n01   Blue hour\n02   Mist\n03   Nightfall".write(
                to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let defaults = launcherPreferences.defaults
        defaults.removeObject(forKey: "explorer.layout")
        let launcher = LauncherModel()
        launcher.setScope(.files)
        launcher.query = "Field"
        let samples = [SearchHit(file: folder, kind: .name, folder: true), SearchHit(file: file, kind: .name)]
        launcher.scoped.update(launcher.query, scope: .files, examples: samples)
        launcher.scoped.move(1)
        func key(_ value: String, _ flags: NSEvent.ModifierFlags = [], code: Int = 0) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                             context: nil, characters: value, charactersIgnoringModifiers: value, isARepeat: false,
                             keyCode: UInt16(code))!
        }
        precondition(launcher.handleShortcut(key("\r", .option, code: kVK_Return)))
        precondition(launcher.route == .explorer)
        let model = launcher.explorer!
        func waitForLoad() async throws {
            for _ in 0..<250 {
                if !model.loading { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            throw WorkspaceError("Explorer load timed out")
        }
        try await waitForLoad()
        precondition(model.directory.path == folder.path && model.current?.id == file.path,
                     "Selection \(model.current?.name ?? "none") on \(model.rows.count) rows: \(model.issue)")
        precondition(model.rows.map(\.item.name).prefix(5) == ["Archive", "References", "Field notes.txt", "Index 2.txt", "Index 10.txt"])
        let area = CGRect(x: -1440, y: 180, width: 1440, height: 850)
        let testSize = CGSize(width: 995, height: 640)
        ExplorerGeometry.save(testSize, key: "explorer.fixture")
        precondition(ExplorerGeometry.frame(in: area, key: "explorer.fixture").size == testSize)
        precondition(area.contains(ExplorerGeometry.frame(in: area, size: .init(width: 5000, height: 3000))))
        let panel = NSPanel(contentRect: .init(origin: .zero, size: testSize), styleMask: .borderless,
                            backing: .buffered, defer: false)
        let host = NSHostingView(rootView: LauncherView(model: launcher, catalog: .shared, manager: .shared,
                                                        calculator: CalculatorModel(), preview: true))
        host.sizingOptions = []
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.contentView = host
        func capture(_ name: String, dark: Bool = false) async throws {
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            try await Task.sleep(for: .milliseconds(550))
            host.layoutSubtreeIfNeeded()
            precondition(!panel.isVisible)
            let image = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: image)
            try image.representation(using: .png, properties: [:])!.write(
                to: URL(fileURLWithPath: "/tmp/switcharoo-explorer-" + name + ".png"))
        }
        try await capture("file")
        precondition(ExplorerPreviewContent.excerpt(file)?.contains("Blue hour") == true)
        // Previously, destroying a live Quick Look view as the selection changed
        // could abort inside QLPreviewView.deactivate on a visible window.
        for i in 0..<24 {
            model.move(i.isMultiple(of: 2) ? 1 : -1)
            model.peek = i.isMultiple(of: 2)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(i % 3 == 0 ? 132 : 20))
        }
        precondition(model.current?.id == file.path)
        let asset = Bundle.main.resourceURL!.appendingPathComponent("AppIcon.png")
        let thumb = try await ExplorerPreviewContent.thumbnail(asset)
        precondition(thumb.size.width > 0)
        let cancelled = Task { try await ExplorerPreviewContent.thumbnail(asset) }
        cancelled.cancel()
        _ = try? await cancelled.value
        print("Quick Look thumbnail and rapid preview teardown passed")
        func press(_ value: String) { precondition(model.handle(key(value))) }
        var actions: [ExplorerFileAction] = []
        model.perform = { actions.append($0); return true }
        precondition(model.handle(key("\r", code: kVK_Return)))
        precondition(model.handle(key("\r", .command, code: kVK_Return)))
        guard case .open(let opened) = actions[0], case .reveal(let shown) = actions[1],
              opened.path == file.path, shown.path == file.path else { fatalError("Incorrect file action") }
        press("k"); press("k")
        precondition(model.current?.name == "Archive")
        precondition(model.handle(key("\r", .command, code: kVK_Return)))
        guard case .open(let openedFolder) = actions[2], openedFolder.lastPathComponent == "Archive"
        else { fatalError("Folder should open directly") }
        press("l")
        try await waitForLoad()
        precondition(model.current?.name == "Winter.md")
        press("h")
        try await waitForLoad()
        precondition(model.current?.name == "Archive")
        try await capture("columns")
        press("j"); press("l")
        try await waitForLoad()
        precondition(model.rows.isEmpty && model.current == nil)
        press("h")
        try await waitForLoad()
        precondition(model.current?.name == "References")
        press("k")
        press("v"); press("l")
        try await waitForLoad()
        press("j")
        precondition(model.current?.name == "Winter.md" && model.rows[1].depth == 1)
        press("m")
        try await capture("outline", dark: true)
        press("h"); press("h")
        precondition(model.expanded.isEmpty && model.marked.count == 1)
        let tab = key("\t", code: kVK_Tab)
        let backTab = key("\u{19}", .shift, code: kVK_Tab)
        precondition(!model.handle(tab))
        press("/")
        model.filter = "index"
        try await Task.sleep(for: .milliseconds(100))
        precondition(model.rows.count == 2 && model.filterMode == .editing)
        for letter in ["h", "j", "k", "l"] { precondition(!model.handle(key(letter))) }
        precondition(!model.handle(key("\t", .control, code: kVK_Tab)))
        precondition(model.handle(tab))
        try await capture("filtered")
        precondition(model.filterMode == .results && model.current?.name == "Index 2.txt")
        press("j"); press("l")
        precondition(model.peek && model.current?.name == "Index 10.txt")
        press("h"); press("k"); press("j")
        precondition(!model.peek && model.current?.name == "Index 10.txt")
        precondition(model.handle(backTab))
        try await Task.sleep(for: .milliseconds(100))
        precondition(model.filterMode == .editing && model.filter == "index" && model.current?.name == "Index 10.txt")
        model.filter = "index 10"
        precondition(model.rows.count == 1 && !model.handle(key("h")))
        precondition(model.handle(backTab) && model.filterMode == .results)
        precondition(model.handle(tab) && model.filterMode == .editing)
        model.filter = "no such file"
        precondition(model.handle(tab) && model.rows.isEmpty)
        press("j")
        precondition(model.handle(backTab) && model.filterMode == .editing)
        model.escape()
        precondition(model.filter.isEmpty && model.filterMode == .closed && !model.handle(tab))
        print("Filter, Tab, HJKL, Shift-Tab, retained selection and empty results passed")
        press(" "); precondition(model.peek)
        model.escape(); model.escape()
        precondition(!model.peek && model.marked.isEmpty)
        model.toggleHidden()
        try await waitForLoad()
        precondition(model.rows.contains { $0.item.name == ".drafts" })
        model.visit(folder); model.visit(root); model.visit(folder, select: file)
        try await waitForLoad()
        precondition(model.current?.id == file.path)
        model.toggleFavorite(folder.path)
        precondition(model.favorites.contains(folder.path))
        model.toggleFavorite(folder.path)
        press("r")
        model.proposedName = "Index 2.txt"
        model.commitRename()
        while model.renaming { try await Task.sleep(for: .milliseconds(10)) }
        precondition(!model.issue.isEmpty && fm.fileExists(atPath: file.path))
        model.proposedName = "New name.txt"
        model.commitRename()
        while model.renaming { try await Task.sleep(for: .milliseconds(10)) }
        try await waitForLoad()
        precondition(model.current?.name == "New name.txt" && !fm.fileExists(atPath: file.path))
        launcher.hide(suspend: true)
        launcher.open(.explorer, resume: true)
        precondition(launcher.explorer === model)
        launcher.back()
        launcher.scoped.update("Field", scope: .files, examples: samples)
        precondition(launcher.scope == .files && launcher.query == "Field" && launcher.scoped.selection == 1)
        launcher.explore(samples[0])
        precondition(launcher.explorer?.directory.path == folder.path)
        let window = ToolWindowHost.shared.makeExplorer(model)
        precondition(!window.isVisible && window.session === model && window.styleMask.contains(.resizable))
        window.setContentSize(testSize)
        ToolWindowHost.shared.windowDidEndLiveResize(.init(name: NSWindow.didEndLiveResizeNotification, object: window))
        precondition(ExplorerGeometry.frame(in: area, key: "explorer.window").size == testSize)
        precondition(model.handle(key("f", .command)))
        model.filter = "index"
        precondition(window.session?.handle(backTab) == true)
        press("j")
        precondition(model.current?.name == "Index 10.txt" && model.filter == "index")
        precondition(window.session?.handle(tab) == true && !model.handle(key("k")))
        model.escape()
        precondition(model.handle(key("w", .command)))
        precondition(!window.isVisible && model.detached)
        launcher.explore(SearchHit(file: URL(fileURLWithPath: "/System/Applications/Preview.app"), kind: .name))
        if launcher.explorer?.layout == .outline { launcher.explorer?.toggleLayout() }
        try await capture("apps", dark: true)
        precondition(launcher.explorer?.current?.application == true)
        print("Explorer passed: keyboard, file and folder actions, Quick Look, tree, filter, marks, stale loads, resize, suspension, return and detached window")
    }
}
