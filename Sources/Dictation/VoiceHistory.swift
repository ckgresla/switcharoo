import SwiftUI

final class VoiceHistory: ObservableObject {
    static let shared = VoiceHistory(archive: Workspace.shared.directory.map {
        VoiceArchive(directory: $0.appendingPathComponent("Voice", isDirectory: true))
    })
    let archive: VoiceArchive?
    private let queue = DispatchQueue(label: "switcharoo.speech.history", qos: .userInitiated)
    @Published var visible = false
    @Published var items = [VoiceEntry]()
    @Published var selected: VoiceEntry?
    @Published var draft = ""
    @Published var query = ""
    @Published var issue = ""
    @Published var discard = false
    @Published var busy = false
    @Published var more = false
    var changed: Bool { selected.map { $0.text != draft } ?? false }
    private var generation = 0
    init(archive: VoiceArchive?) { self.archive = archive }
    func show() {
        visible = true
        if !changed { selected = nil }
        reload()
    }
    func open(_ item: VoiceEntry) {
        draft = item.text
        selected = item
    }
    func back() {
        if busy { return }
        if changed { discard = true }
        else if selected != nil { selected = nil }
        else if !query.isEmpty { query = "" }
        else { visible = false }
    }
    func reload(next: Bool = false) {
        guard let archive else { return }
        generation += 1
        let token = generation
        let filter = query
        let cursor = next ? items.last?.id ?? .max : .max
        queue.async {
            let result = Result { try archive.recent(matching: filter, before: cursor, limit: 41) }
            DispatchQueue.main.async {
                guard token == self.generation else { return }
                do {
                    let rows = try result.get()
                    self.more = rows.count > 40
                    self.items = (next ? self.items : []) + rows.prefix(40)
                    self.issue = ""
                } catch { self.issue = "Couldn’t read saved dictations." }
            }
        }
    }
    func commit(delete: Bool = false) {
        guard let archive, var item = selected, !busy else { return }
        item.text = draft
        busy = true
        queue.async { [item] in
            let result = Result { try delete ? archive.delete(item.id) : archive.update(item) }
            DispatchQueue.main.async {
                self.busy = false
                do {
                    try result.get()
                    self.selected = delete ? nil : item
                    if delete { self.draft = "" }
                    self.reload()
                } catch { self.issue = "Couldn’t change this entry. Your edit is still here." }
            }
        }
    }
}

struct VoiceHistoryBody: View {
    @ObservedObject var history: VoiceHistory
    @State private var copied: Int64?
    @State private var deleting = false
    @FocusState private var searching: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let entry = history.selected {
                Text(entry.date.formatted(date: .long, time: .shortened)).foregroundStyle(.secondary)
                TextEditor(text: $history.draft).font(.system(size: 17)).lineSpacing(5)
                    .scrollContentBackground(.hidden).padding(.horizontal, -5)
                    .accessibilityLabel("Edit dictation").disabled(history.busy)
                HStack(spacing: 12) {
                    QuietIcon(name: "trash", title: "Delete dictation") { deleting = true }
                    Spacer()
                    Button(copied == entry.id ? "Copied" : "Copy") { copy(history.draft, entry.id) }
                    Button("Insert") { TextDelivery.insert(history.draft, destination: .reviewed) }
                    if history.changed {
                        Button("Save") { history.commit() }.buttonStyle(ToolButton(prominent: true))
                            .keyboardShortcut("s").disabled(history.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }.buttonStyle(ToolButton()).disabled(history.busy)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search dictations", text: $history.query).textFieldStyle(.plain)
                        .focused($searching).onSubmit { if let item = history.items.first { history.open(item) } }
                        .onAppear { searching = true }
                }.padding(.horizontal, 2).frame(height: 28)
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(history.items) { item in
                            HStack(spacing: 16) {
                                Button { history.open(item) } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(item.date.formatted(date: .abbreviated, time: .shortened))
                                            .font(.system(size: 12)).foregroundStyle(.secondary)
                                        Text(String(item.text.prefix(190))).font(.system(size: 16)).lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 70)
                                }.buttonStyle(LauncherHoverStyle(horizontal: 6))
                                QuietIcon(name: copied == item.id ? "checkmark" : "doc.on.doc", title: "Copy dictation") {
                                    copy(item.text, item.id)
                                }
                            }
                        }
                        if history.more { Button("Show earlier") { history.reload(next: true) }.buttonStyle(ToolButton()) }
                        if history.items.isEmpty && history.issue.isEmpty {
                            Text(history.query.isEmpty ? "No saved dictations yet" : "No matches")
                                .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 180)
                        }
                    }
                }
            }
            if !history.issue.isEmpty { Text(history.issue).font(.caption) }
        }.padding(.horizontal, 24).padding(.bottom, 22)
            .onChange(of: history.query) { _, _ in history.reload() }
            .alert("Delete this dictation?", isPresented: $deleting) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) { history.commit(delete: true) }
            }.alert("Discard unsaved changes?", isPresented: $history.discard) {
                Button("Cancel", role: .cancel) {}
                Button("Discard", role: .destructive) { history.selected = nil; history.draft = "" }
            }
    }
    private func copy(_ text: String, _ id: Int64) {
        TextDelivery.copy(text)
        copied = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { if copied == id { copied = nil } }
    }
}
