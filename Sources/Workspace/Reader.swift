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
        for line in OrgReader.display(source).components(separatedBy: "\n") {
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
        HStack {
            Button("Discard") { model.back() }
            Spacer()
            Button("Copy raw text") { TextDelivery.copy(model.document) }
            Button("Save snippet") { model.editSnippet(model.document) }
            Button("Open in new window") {
                let source = model.document
                model.back()
                LauncherController.shared.dismiss()
                ToolWindowHost.shared.openReader(source)
            }.keyboardShortcut("o", modifiers: .command)
        }.padding(.horizontal, 20).frame(height: 54).buttonStyle(ToolButton())
    }
}
