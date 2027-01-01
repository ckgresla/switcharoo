import AppKit
import Carbon.HIToolbox
import Combine

struct ExplorerItem: Identifiable, Equatable {
    let url: URL
    let folder: Bool
    let application: Bool
    let size: Int?
    let modified: Date?
    var id: String { url.path }
    var name: String { application ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent }
    var label: String {
        if application { return "Application" }
        if folder { return "Folder" }
        return size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
    }

    static func list(_ folder: URL, hidden: Bool) throws -> [ExplorerItem] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
                                         .fileSizeKey, .contentModificationDateKey]
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                               options: hidden ? [] : [.skipsHiddenFiles])
        var items: [ExplorerItem] = []
        for url in urls {
            try Task.checkCancellation()
            let values = try? url.resourceValues(forKeys: keys)
            let directory = values?.isDirectory == true && values?.isSymbolicLink != true
            let app = directory && url.pathExtension.lowercased() == "app"
            // Directory enumeration can canonicalize /var to /private/var.
            // Keep the path spelling that Spotlight selected for stable row IDs.
            let child = folder.appendingPathComponent(url.lastPathComponent, isDirectory: directory)
            items.append(Self(url: child, folder: directory && !app && values?.isPackage != true,
                              application: app, size: values?.fileSize, modified: values?.contentModificationDate))
        }
        return items.sorted {
            if $0.folder != $1.folder { return $0.folder }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

enum ExplorerFileAction {
    case open(URL), reveal(URL)
    static func target(_ url: URL, folder: Bool, finder: Bool) -> Self {
        finder && !folder ? .reveal(url) : .open(url)
    }
    @discardableResult func perform() -> Bool {
        switch self {
        case .open(let url): return NSWorkspace.shared.open(url)
        case .reveal(let url): NSWorkspace.shared.activateFileViewerSelecting([url]); return true
        }
    }
}

final class ExplorerModel: ObservableObject {
    struct Row: Identifiable {
        let item: ExplorerItem
        let depth: Int
        var id: String { item.id }
    }
    enum Layout: String { case columns, outline }
    @Published private(set) var directory: URL
    @Published private(set) var siblings: [ExplorerItem] = []
    @Published private(set) var rows: [Row] = []
    @Published private(set) var selection: String?
    @Published private(set) var expanded = Set<String>()
    @Published private(set) var loading = false
    @Published private(set) var hidden = false
    @Published var marked = Set<URL>()
    @Published private(set) var favorites: [String]
    @Published var renameTarget: ExplorerItem?
    @Published var proposedName = ""
    @Published private(set) var renaming = false
    @Published var issue = ""
    @Published var layout: Layout
    @Published var peek = false
    enum FilterMode { case closed, editing, results }
    @Published var filterMode: FilterMode = .closed
    @Published var filter = "" { didSet { if filter != oldValue { rebuild(prefer: selection) } } }
    private var children: [String: [ExplorerItem]] = [:]
    private var loads: [String: Task<Void, Never>] = [:]
    private var parentLoad: Task<Void, Never>?
    private var positions: [String: Int] = [:]
    private var preferred: String?
    private var defaults: UserDefaults
    var detached = false
    var perform: (ExplorerFileAction) -> Bool = { $0.perform() }
    var close: (() -> Void)?
    var detach: (() -> Void)?
    var current: ExplorerItem? { selection.flatMap { positions[$0] }.map { rows[$0].item } }
    var ancestors: [URL] {
        var path = directory
        var urls = [path]
        while path.path != "/" && path.path != FileSearchLocations.drive.path && path.path != FileManager.default.homeDirectoryForCurrentUser.path {
            let next = path.deletingLastPathComponent()
            guard next.path != path.path else { break }
            path = next
            urls.append(path)
        }
        return urls.reversed()
    }

    init(directory: URL, selected: URL? = nil, defaults: UserDefaults = launcherPreferences.defaults) {
        self.defaults = defaults
        favorites = defaults.stringArray(forKey: "explorer.favorites") ?? []
        layout = Layout(rawValue: defaults.string(forKey: "explorer.layout") ?? "") ?? .columns
        self.directory = directory
        visit(directory, select: selected)
    }
    deinit { cancelLoads() }
    private func cancelLoads() {
        parentLoad?.cancel()
        for task in loads.values { task.cancel() }
        loads.removeAll()
    }
    func visit(_ url: URL, select: URL? = nil) {
        cancelLoads()
        directory = url
        renameTarget = nil
        children.removeAll()
        expanded = []
        siblings = []
        issue = ""
        peek = false
        clearFilter()
        preferred = select?.path
        rebuild(prefer: nil)
        load(directory)
        let parent = directory.deletingLastPathComponent()
        guard parent.path != directory.path, directory.path != FileSearchLocations.drive.path else { return }
        let showHidden = hidden
        parentLoad = Task.detached(priority: .utility) { [weak self] in
            let dirs = (try? ExplorerItem.list(parent, hidden: showHidden))?.filter(\.folder) ?? []
            guard !Task.isCancelled else { return }
            await self?.setSiblings(dirs, parent: parent)
        }
    }
    @MainActor private func setSiblings(_ items: [ExplorerItem], parent: URL) {
        guard !Task.isCancelled, directory.deletingLastPathComponent().path == parent.path else { return }
        siblings = items
    }
    private func load(_ url: URL) {
        let key = url.path
        guard children[key] == nil, loads[key] == nil else { return }
        loading = true
        let showHidden = hidden
        loads[key] = Task.detached(priority: .userInitiated) { [weak self] in
            let result = Result { try ExplorerItem.list(url, hidden: showHidden) }
            guard !Task.isCancelled else { return }
            await self?.receive(result, key: key)
        }
    }
    @MainActor private func receive(_ result: Result<[ExplorerItem], Error>, key: String) {
        guard !Task.isCancelled else { return }
        loads[key] = nil
        loading = !loads.isEmpty
        guard key == directory.path || expanded.contains(key) else { return }
        switch result {
        case .success(let entries):
            children[key] = entries
            rebuild(prefer: preferred ?? selection)
            if !loading || preferred == selection { preferred = nil }
        case .failure(let error):
            expanded.remove(key)
            issue = error.localizedDescription
        }
    }
    private func rebuild(prefer: String?) {
        let words = filter.split(whereSeparator: \.isWhitespace).map(String.init)
        var visible: [Row] = []
        func append(_ key: String, depth: Int) {
            for item in children[key] ?? [] {
                if words.allSatisfy({ item.name.localizedCaseInsensitiveContains($0) }) {
                    visible.append(Row(item: item, depth: depth))
                }
                if layout == .outline && expanded.contains(item.id) { append(item.id, depth: depth + 1) }
            }
        }
        append(directory.path, depth: 0)
        positions = Dictionary(uniqueKeysWithValues: visible.enumerated().map { ($1.id, $0) })
        rows = visible
        selection = prefer.flatMap { positions[$0] == nil ? nil : $0 } ?? visible.first?.id
        if selection == nil { peek = false }
    }
    func select(_ item: ExplorerItem) {
        guard positions[item.id] != nil, !renaming else { return }
        if renameTarget?.id != item.id { renameTarget = nil }
        preferred = nil
        selection = item.id
        issue = ""
    }
    func move(_ step: Int) {
        guard !rows.isEmpty else { return }
        let index = selection.flatMap { positions[$0] } ?? 0
        select(rows[max(0, min(rows.count - 1, index + step))].item)
    }
    func toggleLayout() {
        layout = layout == .columns ? .outline : .columns
        defaults.set(layout.rawValue, forKey: "explorer.layout")
        if layout == .columns, let item = current, item.url.deletingLastPathComponent().path != directory.path {
            visit(item.url.deletingLastPathComponent(), select: item.url)
        } else { rebuild(prefer: selection) }
    }
    func toggleFolder(_ item: ExplorerItem) {
        select(item)
        if expanded.remove(item.id) == nil {
            expanded.insert(item.id)
            load(item.url)
        }
        rebuild(prefer: item.id)
    }
    func right() {
        guard let item = current else { return }
        guard item.folder else { peek.toggle(); return }
        if layout == .columns { visit(item.url); return }
        if !expanded.contains(item.id) { toggleFolder(item) }
        else if let first = children[item.id]?.first { select(first) }
    }
    func left() {
        if peek { peek = false; return }
        if layout == .outline, let item = current {
            if expanded.contains(item.id) { toggleFolder(item); return }
            let parent = item.url.deletingLastPathComponent().path
            if positions[parent] != nil { selection = parent; return }
        }
        if directory.path != "/" { visit(directory.deletingLastPathComponent(), select: directory) }
    }
    func refresh() {
        let old = current?.url
        let saved = expanded
        let query = filter
        let mode = filterMode
        visit(directory, select: old)
        expanded = saved
        filter = query
        filterMode = mode
        for path in saved { load(URL(fileURLWithPath: path, isDirectory: true)) }
    }
    func toggleFavorite(_ path: String) {
        var paths = defaults.stringArray(forKey: "explorer.favorites") ?? []
        if paths.contains(path) { paths.removeAll { $0 == path } }
        else { paths.append(path) }
        favorites = paths
        defaults.set(paths, forKey: "explorer.favorites")
    }

    func beginRename(_ item: ExplorerItem) {
        guard !item.application, !renaming else { return }
        select(item)
        if filterMode == .editing { filterMode = .results }
        peek = false
        proposedName = item.url.lastPathComponent
        renameTarget = item
    }

    func commitRename() {
        guard let item = renameTarget, !renaming else { return }
        let name = proposedName
        guard name != item.url.lastPathComponent else { renameTarget = nil; return }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              ![".", ".."].contains(name), !name.contains("/"), !name.utf8.contains(0) else {
            issue = "Enter a single file name."
            return
        }
        let parent = item.url.deletingLastPathComponent()
        let destination = parent.appendingPathComponent(name, isDirectory: item.folder)
        renaming = true
        Task { @MainActor in
            let error = await Task.detached(priority: .userInitiated) { () -> String? in
                do {
                    // Atomic exclusive rename. Never replace an existing file or symlink.
                    let result = renamex_np(item.id, destination.path, UInt32(RENAME_EXCL))
                    guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                    return nil
                } catch { return error.localizedDescription }
            }.value
            renaming = false
            guard renameTarget?.id == item.id else { return }
            if let error { issue = error; return }
            if marked.remove(item.url) != nil { marked.insert(destination) }
            if favorites.contains(item.id) {
                toggleFavorite(item.id)
                if !favorites.contains(destination.path) { toggleFavorite(destination.path) }
            }
            if name.hasPrefix(".") { hidden = true }
            visit(parent, select: destination)
        }
    }

    func toggleHidden() { hidden.toggle(); refresh() }
    func toggleMark() {
        guard let url = current?.url else { return }
        if marked.remove(url) == nil { marked.insert(url) }
    }
    func submit(finder: Bool) {
        guard renameTarget == nil, let item = current else { return }
        if perform(.target(item.url, folder: item.folder, finder: finder)) {
            if !detached { close?() }
        } else { issue = "Couldn’t open \(item.name)." }
    }
    func copyPaths() {
        let files = marked.isEmpty ? [current?.url].compactMap { $0 } : Array(marked)
        guard !files.isEmpty else { return }
        TextDelivery.copy(files.map(\.path).sorted().joined(separator: "\n"))
    }
    func escape() {
        if renameTarget != nil {
            if !renaming { renameTarget = nil; issue = "" }
        }
        else if peek { peek = false }
        else if filterMode != .closed { clearFilter() }
        else if !marked.isEmpty { marked.removeAll() }
        else if !detached { LauncherController.shared.model.back() }
        else { close?() }
    }
    func clearFilter() {
        filterMode = .closed
        filter = ""
    }
    func editFilter() {
        peek = false
        filterMode = .editing
    }
    func handle(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if event.keyCode == kVK_Escape { escape(); return true }
        if renameTarget != nil {
            if event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter { commitRename(); return true }
            return false
        }
        if [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)), flags.isEmpty || flags == .command {
            if !event.isARepeat { submit(finder: flags == .command) }
            return true
        }
        if flags == .command && (key == "w" || key == "q") { close?(); return true }
        if flags == [.command, .shift] && key == "n", !detached { detach?(); return true }
        if flags == [.command, .shift] && event.keyCode == kVK_ANSI_Period { toggleHidden(); return true }
        if flags == [.option, .command] && key == "c" { copyPaths(); return true }
        if flags == .command && key == "d" { toggleFavorite(directory.path); return true }
        if flags == .command && key == "r" { refresh(); return true }
        if flags == .command && key == "f" { editFilter(); return true }
        // Only intercept Tab inside an open filter. With two stops, forward
        // and backward traversal both move to the other one.
        if event.keyCode == kVK_Tab, flags.isEmpty || flags == .shift, filterMode != .closed {
            if let editor = event.window?.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
            if !event.isARepeat {
                if filterMode == .editing { filterMode = .results }
                else { editFilter() }
            }
            return true
        }
        if let direction = event.vimListMove { move(direction); return true }
        guard flags.isEmpty else { return false }
        if event.keyCode == kVK_DownArrow { move(1); return true }
        if event.keyCode == kVK_UpArrow { move(-1); return true }
        guard filterMode != .editing else { return false }
        switch Int(event.keyCode) {
        case kVK_LeftArrow: left()
        case kVK_RightArrow: right()
        default:
            switch key {
            case "j": move(1)
            case "k": move(-1)
            case "h": left()
            case "l": right()
            case "r": if let current { beginRename(current) }
            case "v": toggleLayout()
            case "m": toggleMark()
            case "/": editFilter()
            case "a": visit(URL(fileURLWithPath: "/Applications", isDirectory: true))
            case " ": if current != nil { peek.toggle() }
            default: return false
            }
        }
        return true
    }
}
