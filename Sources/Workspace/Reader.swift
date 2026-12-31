import AppKit
import SwiftUI

/// Block boundaries are parsed once off the main thread. No HTML, remote
/// images or script-backed web view. Inline emphasis uses Foundation Markdown.
struct ReadingBlock: Identifiable {
    enum Kind {
        case heading(Int)
        case quote
        case bullet(String)
        case code, paragraph, divider
    }
    let id: Int
    let kind: Kind
    let body: AttributedString
    static func parse(_ source: String) -> [Self] {
        var result: [Self] = []
        var fenced = false
        var code = [String]()
        func append(_ kind: Kind, _ text: String) {
            let content: AttributedString
            if case .code = kind {
                content = AttributedString(text)
            } else if text.utf8.count > 16000 {
                content = AttributedString(text)
            } else {
                content =
                    (try? AttributedString(
                        markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                    ?? AttributedString(text)
            }
            result.append(Self(id: result.count, kind: kind, body: content))
        }
        for line in source.components(separatedBy: "\n") {
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("\u{60}\u{60}\u{60}") || text.hasPrefix("~~~") {
                if fenced {
                    append(.code, code.joined(separator: "\n"))
                    code.removeAll()
                }
                fenced.toggle()
            } else if fenced {
                code.append(line)
            } else if text.isEmpty {
                continue
            } else if text == "---" || text == "***" {
                append(.divider, "")
            } else if text.hasPrefix("> ") {
                append(.quote, String(text.dropFirst(2)))
            } else if ["- ", "* ", "+ "].contains(String(text.prefix(2))) {
                let task = text.lowercased().hasPrefix("- [x] ") || text.hasPrefix("- [ ] ")
                append(
                    .bullet(task ? (text.hasPrefix("- [ ] ") ? "○" : "✓") : "•"),
                    String(text.dropFirst(task ? 6 : 2)))
            } else {
                let hashes = text.prefix(while: { $0 == "#" }).count
                let digits = text.prefix(while: \.isNumber).count
                if (1...6).contains(hashes), text.dropFirst(hashes).hasPrefix(" ") {
                    append(.heading(hashes), String(text.dropFirst(hashes + 1)))
                } else if digits > 0, text.dropFirst(digits).hasPrefix(". ") {
                    append(.bullet(String(text.prefix(digits + 1))), String(text.dropFirst(digits + 2)))
                } else {
                    append(.paragraph, text)
                }
            }
        }
        if !code.isEmpty { append(.code, code.joined(separator: "\n")) }
        return result
    }
}

struct ReaderBody: View {
    let source: String
    @State private var blocks = [ReadingBlock]()
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 11) {
                ForEach(blocks) { block in
                    let text = Text(block.body)
                    switch block.kind {
                    case .heading(let depth):
                        text.font(.system(size: depth == 1 ? 26 : depth == 2 ? 19 : 16, weight: .semibold))
                            .padding(.top, block.id == 0 ? 0 : 12)
                    case .code:
                        text.font(.system(size: 13, design: .monospaced)).padding(14).frame(
                            maxWidth: .infinity, alignment: .leading
                        )
                        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                    case .quote:
                        text.foregroundStyle(.secondary).padding(.leading, 14).overlay(alignment: .leading) {
                            Capsule().fill(.secondary.opacity(0.5)).frame(width: 3)
                        }
                    case .bullet(let marker):
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(marker).foregroundStyle(.secondary)
                            text
                        }.padding(.leading, 6)
                    case .divider: Divider().padding(.vertical, 6)
                    case .paragraph: text
                    }
                }
            }.textSelection(.enabled).font(.system(size: 15)).lineSpacing(4)
                .frame(maxWidth: 740, alignment: .leading).padding(.horizontal, 36).padding(.vertical, 20)
        }.task(id: source) {
            let parsed = await Task.detached(priority: .userInitiated) { ReadingBlock.parse(source) }.value
            if !Task.isCancelled { blocks = parsed }
        }.environment(
            \.openURL,
            OpenURLAction { url in
                ["https", "http"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
            })
    }
}
struct ReaderPage: View {
    @ObservedObject var model: LauncherModel
    var body: some View {
        ReaderBody(source: model.document)
        Divider()
        HStack {
            Button("Discard") { model.back() }
            Spacer()
            Button("Copy Markdown") { TextDelivery.copy(model.document) }
            Button("Save snippet") { model.editSnippet(model.document) }
            Button("Open in window") {
                let source = model.document
                model.back()
                LauncherController.shared.dismiss()
                ToolWindowHost.shared.openReader(source)
            }.keyboardShortcut("o", modifiers: .command)
        }.padding(.horizontal, 20).frame(height: 54).buttonStyle(ToolButton())
    }
}

struct SnippetPage: View {
    @ObservedObject var model: LauncherModel
    @ObservedObject private var workspace = Workspace.shared
    @State private var filter = ""
    @State private var deleting = false
    @State private var discard: Snippet?
    private var items: [Snippet] {
        workspace.snippets.filter {
            filter.isEmpty || $0.title.localizedCaseInsensitiveContains(filter)
                || $0.text.localizedCaseInsensitiveContains(filter)
        }
    }
    private func select(_ item: Snippet) {
        let original = workspace.snippets.first { $0.id == model.draft.id } ?? Snippet(id: model.draft.id)
        if original != model.draft { discard = item } else { model.draft = item }
    }
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Find snippets", text: $filter).textFieldStyle(.plain).padding(.horizontal, 8)
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(items) { item in
                            HStack(spacing: 4) {
                                Button {
                                    select(item)
                                } label: {
                                    Text(item.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                Button {
                                    model.draft.text += (model.draft.text.isEmpty ? "" : "\n\n") + item.text
                                } label: {
                                    Image(systemName: "plus").frame(width: 22, height: 22)
                                }.help("Append to current draft")
                            }.padding(.horizontal, 9).frame(height: 35)
                                .background(
                                    item.id == model.draft.id ? Color.primary.opacity(0.08) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                Button {
                    select(Snippet())
                } label: {
                    Label("New snippet", systemImage: "plus")
                }.keyboardShortcut("n")
            }.buttonStyle(LauncherHoverStyle()).padding(14).frame(width: 204).background(.primary.opacity(0.025))
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                TextField("Untitled snippet", text: $model.draft.title).textFieldStyle(.plain).font(
                    .system(size: 21, weight: .semibold))
                TextEditor(text: $model.draft.text).scrollContentBackground(.hidden).font(.system(size: 15))
                    .lineSpacing(5)
                if !workspace.issue.isEmpty { Text(workspace.issue).font(.caption).foregroundStyle(.secondary) }
                Text("Use + beside a snippet to append it to this draft.").foregroundStyle(.secondary).font(
                    .caption)
                HStack {
                    if workspace.snippets.contains(where: { $0.id == model.draft.id }) {
                        Button("Delete") { deleting = true }
                    }
                    Spacer()
                    Button("Copy") { TextDelivery.copy(model.draft.text) }.disabled(model.draft.text.isEmpty)
                    Button("Insert") { TextDelivery.insert(model.draft.text) }.disabled(model.draft.text.isEmpty)
                    Button("Save") { workspace.update(model.draft) }.keyboardShortcut("s").buttonStyle(
                        ToolButton(prominent: true)
                    ).disabled(!model.draft.valid)
                }.buttonStyle(ToolButton())
            }.padding(22)
        }.font(.system(size: 13))
            .alert("Delete this snippet?", isPresented: $deleting) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    if workspace.update(model.draft, remove: true) { model.draft = Snippet() }
                }
            }.alert(
                "Discard unsaved changes?",
                isPresented: Binding(get: { discard != nil }, set: { if !$0 { discard = nil } })
            ) {
                Button("Cancel", role: .cancel) {}
                Button("Discard", role: .destructive) { if let discard { model.draft = discard } }
            }
    }
}
