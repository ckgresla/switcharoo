import SwiftUI

/// One search session per launcher. A late result can never replace a newer
/// query or move its selection. No search text or file paths go into usage.
final class ScopedSearch: ObservableObject {
    @Published private(set) var hits: [SearchHit] = []
    @Published private(set) var busy = false
    @Published private(set) var issue = ""
    @Published var selection = 0
    private var generation = 0
    private var query: String?
    private var debounce: DispatchWorkItem?
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 2
        q.qualityOfService = .userInitiated
        return q
    }()

    private var searchingFiles = false
    private var pendingFolders: [URL]
    private var requestingAccess = false

    init(folders: [URL] = FileSearchLocations.protectedFolders) {
        pendingFolders = folders
    }

    // Only real Files sessions ask for access. Never block Spotlight on an
    // unanswered prompt. A grant refreshes the latest query, even mid-typing.
    private func requestNextFolder() {
        guard searchingFiles, !requestingAccess, !pendingFolders.isEmpty else { return }
        requestingAccess = true
        let folder = pendingFolders.removeFirst()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let granted = FileSearchLocations.requestAccess(to: folder)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.requestingAccess = false
                guard self.searchingFiles, let text = self.query else { return }
                if granted && self.debounce == nil {
                    self.generation &+= 1
                    self.queue.cancelAllOperations()
                    self.searchFiles(text, refreshing: true)
                }
                self.requestNextFolder()
            }
        }
    }

    private var resumeID: String?
    func stop(remember: Bool = false) {
        if !remember { resumeID = nil }
        else if hits.indices.contains(selection) { resumeID = hits[selection].id }
        generation &+= 1
        debounce?.cancel()
        debounce = nil
        queue.cancelAllOperations()
        query = nil
        searchingFiles = false
        hits = []
        selection = 0
        issue = ""
        busy = false
    }
    func update(_ text: String, scope: LauncherScope, examples: [SearchHit]? = nil) {
        let previous = resumeID
        stop()
        resumeID = previous
        guard scope != .main else { return }
        query = text
        if let examples { apply(examples, done: true); return }
        if scope == .snippets {
            let words = text.split(whereSeparator: \.isWhitespace)
            let matches = Workspace.shared.snippets.filter { item in
                words.allSatisfy { item.title.localizedCaseInsensitiveContains(String($0))
                    || item.text.localizedCaseInsensitiveContains(String($0)) }
            }.map(SearchHit.init)
            apply(matches, done: true)
            return
        }
        searchingFiles = true
        searchFiles(text, refreshing: false)
        requestNextFolder()
    }

    private func searchFiles(_ text: String, refreshing: Bool) {
        let contents = Workspace.shared.config.fileContents != false
        let semantic = Workspace.shared.config.relatedFiles != false
        busy = true
        let ticket = generation
        let job = BlockOperation()
        job.addExecutionBlock { [weak self, weak job] in
            guard let job, !job.isCancelled else { return }
            do {
                try FileSearchIndex().search(text, contents: contents, semantic: semantic,
                                              cancelled: { job.isCancelled }) { items, done in
                    DispatchQueue.main.async {
                        guard let self, self.generation == ticket else { return }
                        if refreshing {
                            guard done else { return }
                            if self.selection > 0, self.hits.indices.contains(self.selection) {
                                self.resumeID = self.hits[self.selection].id
                            }
                            self.selection = 0
                            self.issue = ""
                        }
                        self.apply(items, done: done)
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self, self.generation == ticket else { return }
                    self.busy = false
                    self.issue = error.localizedDescription
                }
            }
        }
        let delayed = DispatchWorkItem { [weak self] in
            guard let self, self.generation == ticket else { return }
            self.queue.addOperation(job)
            self.debounce = nil
        }
        debounce = delayed
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.105, execute: delayed)
    }
    private func apply(_ items: [SearchHit], done: Bool) {
        if hits != items { hits = items }
        if let resumeID, let index = hits.firstIndex(where: { $0.id == resumeID }) {
            selection = index
            self.resumeID = nil
        }
        if done { resumeID = nil }
        busy = !done
    }
    func move(_ offset: Int) {
        resumeID = nil
        selection = SettingsNavigation.step(selection, by: offset, count: hits.count)
    }
    func copyPath(_ text: String) {
        guard text == query, hits.indices.contains(selection), let url = hits[selection].url else { return }
        TextDelivery.copy(url.path)
        LauncherController.shared.model.clearSubmittedQuery()
        LauncherController.shared.dismiss(restoreFocus: true)
    }
    func selectedHit(_ text: String) -> SearchHit? {
        guard text == query, hits.indices.contains(selection) else { return nil }
        return hits[selection]
    }
    func submit(_ text: String, alternate: Bool) {
        guard text == query, hits.indices.contains(selection) else { return }
        let item = hits[selection]
        let launcher = LauncherController.shared
        if let url = item.url {
            if ExplorerFileAction.target(url, folder: item.isFolder, finder: alternate).perform() {
                launcher.model.clearSubmittedQuery()
                launcher.dismiss()
            } else { issue = "Couldn’t open this file." }
        } else if let id = item.snippet, let snippet = Workspace.shared.snippets.first(where: { $0.id == id }) {
            launcher.model.clearSubmittedQuery()
            if alternate { TextDelivery.insert(snippet.text) }
            else {
                TextDelivery.copy(snippet.text)
                launcher.dismiss(restoreFocus: true)
            }
        }
    }
}

struct ScopedResults: View {
    static let height: CGFloat = 366
    @ObservedObject var search: ScopedSearch
    let scope: LauncherScope
    let query: String
    let upward: Bool
    private var files: Bool { scope == .files }
    private var empty: String {
        if !search.issue.isEmpty { return search.issue }
        if search.busy { return "Searching…" }
        if !files { return "No matching snippets" }
        return query.isEmpty ? "Type a file name or a phrase" : "No matching files"
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        let indices = Array(search.hits.indices)
                        ForEach(upward ? indices.reversed() : indices, id: \.self) { i in
                            if search.hits.indices.contains(i) { row(search.hits[i], i).id(i) }
                        }
                    }.padding(.horizontal, 10)
                }
                .defaultScrollAnchor(upward ? .bottom : .top)
                .onChange(of: search.selection) { _, index in proxy.scrollTo(index) }
                .onChange(of: search.hits.first?.id) { _, _ in proxy.scrollTo(search.selection, anchor: upward ? .bottom : .top) }
                .overlay {
                    if search.hits.isEmpty { Text(empty).font(.system(size: 14)).foregroundStyle(.secondary) }
                }
            }
            HStack(spacing: 7) {
                if search.busy { ProgressView().controlSize(.mini) }
                if files {
                    Button { LauncherController.shared.model.explore(search.selectedHit(query)) } label: {
                        HStack { Text("Explore"); LauncherKeycap(text: "⌥ ↩") }
                    }
                }
                if !search.hits.isEmpty {
                    Text(search.issue)
                        .lineLimit(1)
                }
                Spacer()
                if !search.hits.isEmpty {
                    Button { search.submit(query, alternate: true) } label: {
                        HStack { Text(files ? "Show in Finder" : "Insert"); LauncherKeycap(text: "⌘ ↩") }
                    }.padding(.trailing, 11)
                    Button { search.submit(query, alternate: false) } label: {
                        HStack { Text(files ? "Open" : "Copy"); LauncherKeycap(text: "↩") }
                    }
                }
            }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
                .padding(.horizontal, 24).frame(height: 54)
        }
    }
    private func row(_ hit: SearchHit, _ i: Int) -> some View {
        Button {
            search.selection = i
            search.submit(query, alternate: false)
        } label: {
            HStack(spacing: 13) {
                Image(systemName: hit.symbol).font(.system(size: 17)).frame(width: 22).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.title).font(.system(size: 14, weight: .medium)).truncationMode(.middle)
                    Text(hit.detail).font(.system(size: 12)).foregroundStyle(.secondary).truncationMode(.middle)
                }.lineLimit(1)
                Spacer(minLength: 8)
                if hit.kind == .content || hit.kind == .related {
                    Text(hit.kind.rawValue).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 14).frame(height: 50)
                .background(Color.primary.opacity(search.selection == i ? 0.065 : 0), in: RoundedRectangle(cornerRadius: 11))
                .contentShape(Rectangle())
        }.buttonStyle(LauncherHoverStyle(radius: 11)).help(hit.url?.path ?? hit.title)
            .contextMenu {
                if files {
                    Button("Explore") { search.selection = i; LauncherController.shared.model.explore(hit) }
                    Button("Show in Finder") { search.selection = i; search.submit(query, alternate: true) }
                    Button("Copy path") { search.selection = i; search.copyPath(query) }
                } else {
                    Button("Insert") { search.selection = i; search.submit(query, alternate: true) }
                }
            }
    }
}
