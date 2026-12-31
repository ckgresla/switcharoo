import SwiftUI

struct SnippetPage: View {
    @ObservedObject var model: LauncherModel
    @ObservedObject private var workspace = Workspace.shared
    @State private var filter = ""
    @State private var finding = false
    @State private var deleting = false
    @State private var discard: Snippet?
    @State private var copied: UUID?
    @FocusState private var focus: Field?
    private enum Field { case search, title, body }
    private var items: [Snippet] {
        workspace.snippets.filter {
            (!model.snippetPicker || $0.id != model.draft.id)
                && (filter.isEmpty || $0.title.localizedCaseInsensitiveContains(filter)
                    || $0.text.localizedCaseInsensitiveContains(filter))
        }
    }
    private var existing: Snippet? { workspace.snippets.first { $0.id == model.draft.id } }
    private var changed: Bool { (existing ?? Snippet(id: model.draft.id)) != model.draft }
    private var editing: Bool { model.snippetEditor && !model.snippetPicker }
    private var title: String { model.snippetPicker ? "Append a snippet" : "Snippets" }
    private func select(_ item: Snippet) {
        if model.snippetPicker {
            model.appendSnippet(item)
            filter = ""
            finding = false
            focus = .body
        } else if item.id != model.draft.id && changed {
            discard = item
        } else {
            if item.id != model.draft.id { model.draft = item }
            model.snippetEditor = true
            filter = ""
            finding = false
            focus = model.draft.title.isEmpty ? .title : .body
        }
    }
    private func back() {
        if finding {
            finding = false
            filter = ""
        } else {
            model.back()
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: back) { Image(systemName: "chevron.left").frame(width: 30, height: 32) }
                    .buttonStyle(LauncherHoverStyle()).accessibilityLabel("Back").help("Back · Esc")
                Text(title).font(.system(size: 18, weight: .semibold))
                LauncherDragArea().frame(maxWidth: .infinity, maxHeight: .infinity)
                if editing {
                    if existing != nil {
                        QuietIcon(name: "trash", title: "Delete snippet") { deleting = true }
                    }
                    if !changed && existing != nil {
                        Label("Saved", systemImage: "checkmark").font(.system(size: 13))
                            .foregroundStyle(.secondary).frame(width: 64)
                    } else {
                        Button("Save") { workspace.update(model.draft) }.keyboardShortcut("s")
                            .buttonStyle(ToolButton(prominent: true)).disabled(!model.draft.valid)
                    }
                } else {
                    if finding {
                        TextField("Find snippets", text: $filter).textFieldStyle(.plain).frame(width: 145).focused(
                            $focus, equals: .search
                        )
                        .onSubmit { if let item = items.first { select(item) } }
                    }
                    QuietIcon(
                        name: finding ? "xmark" : "magnifyingglass",
                        title: finding ? "Close search" : "Find snippets"
                    ) {
                        if finding {
                            back()
                        } else {
                            finding = true
                            focus = .search
                        }
                    }.keyboardShortcut("f")
                    if !model.snippetPicker {
                        QuietIcon(name: "plus", title: "New snippet", prominent: true) { select(Snippet()) }
                            .keyboardShortcut("n")
                    }
                }
            }.padding(.leading, 16).padding(.trailing, 24).frame(height: 68)
            if editing {
                editor.transition(PanelMotion.current.transition)
            } else {
                library.transition(PanelMotion.current.transition)
            }
            if !workspace.issue.isEmpty { Text(workspace.issue).font(.caption).padding(8) }
        }.font(.system(size: 15)).animation(PanelMotion.current.animation, value: editing)
            .onExitCommand(perform: back)
            .alert("Delete this snippet?", isPresented: $deleting) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    if workspace.update(model.draft, remove: true) {
                        model.draft = Snippet()
                        model.snippetEditor = false
                    }
                }
            }.alert(
                "Discard unsaved changes?",
                isPresented: Binding(get: { discard != nil }, set: { if !$0 { discard = nil } }),
                presenting: discard
            ) { item in
                Button("Cancel", role: .cancel) {}
                Button("Discard", role: .destructive) {
                    model.draft = item
                    model.snippetEditor = true
                    filter = ""
                    finding = false
                    focus = item.title.isEmpty ? .title : .body
                }
            }
    }
    private var library: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 5) {
                if changed && !model.snippetPicker && filter.isEmpty {
                    Button {
                        select(model.draft)
                    } label: {
                        Label("Continue draft", systemImage: "square.and.pencil").font(
                            .system(size: 14, weight: .medium))
                    }.buttonStyle(LauncherHoverStyle(horizontal: 12, vertical: 10))
                }
                ForEach(items) { item in
                    HStack(spacing: 14) {
                        Button {
                            select(item)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.title).font(.system(size: 17, weight: .medium)).lineLimit(1)
                                Text(String(item.text.prefix(140)).replacingOccurrences(of: "\n", with: " "))
                                    .font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 72).contentShape(
                                Rectangle())
                        }.buttonStyle(.plain)
                        if model.snippetPicker {
                            QuietIcon(name: "plus", title: "Append " + item.title) { select(item) }
                        } else {
                            QuietIcon(
                                name: copied == item.id ? "checkmark" : "doc.on.doc", title: "Copy " + item.title
                            ) { copy(item) }
                        }
                    }.padding(.horizontal, 14).background(HoverWash())
                }
                if items.isEmpty {
                    VStack(spacing: 14) {
                        if model.snippetPicker {
                            Text("No other snippets to append").foregroundStyle(.secondary)
                        } else if !filter.isEmpty {
                            Text("No matches").foregroundStyle(.secondary)
                        } else {
                            Image(systemName: "text.quote").font(.system(size: 27, weight: .light))
                                .foregroundStyle(.secondary)
                            Button("New snippet") { select(Snippet()) }.buttonStyle(ToolButton(prominent: true))
                        }
                    }.frame(maxWidth: .infinity, minHeight: 200)
                }
            }.padding(.horizontal, 16)
        }
    }
    private var editor: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField("Untitled snippet", text: $model.draft.title).textFieldStyle(.plain)
                .font(.system(size: 24, weight: .semibold)).focused($focus, equals: .title).onSubmit {
                    focus = .body
                }
            TextEditor(text: $model.draft.text).scrollContentBackground(.hidden)
                .font(.system(size: 16)).lineSpacing(5).padding(.horizontal, -5)
                .focused($focus, equals: .body).accessibilityLabel("Snippet text")
            if !model.draft.valid && !model.draft.text.isEmpty {
                Text("Use a title up to 100 characters and text up to 512 KB.").font(.caption).foregroundStyle(
                    .secondary)
            }
            HStack(spacing: 13) {
                Button {
                    model.snippetPicker = true
                } label: {
                    Label("Append", systemImage: "plus").font(.system(size: 14, weight: .medium))
                }.buttonStyle(LauncherHoverStyle(horizontal: 6, vertical: 6)).keyboardShortcut(
                    "a", modifiers: [.shift, .command])
                Spacer()
                Button(copied == model.draft.id ? "Copied" : "Copy") { copy(model.draft) }.disabled(
                    model.draft.text.isEmpty)
                Button("Insert") { TextDelivery.insert(model.draft.text) }.disabled(model.draft.text.isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
            }.buttonStyle(ToolButton())
        }.padding(.horizontal, 30).padding(.bottom, 24).padding(.top, 12)
    }
    private func copy(_ item: Snippet) {
        TextDelivery.copy(item.text)
        copied = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if copied == item.id { copied = nil } }
    }
}

private struct HoverWash: View {
    @State private var active = false
    var body: some View {
        RoundedRectangle(cornerRadius: 14).fill(.primary.opacity(active ? 0.05 : 0))
            .contentShape(Rectangle()).onHover { active = $0 }.animation(
                PanelMotion.current.feedback, value: active)
    }
}
