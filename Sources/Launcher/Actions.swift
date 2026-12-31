import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

struct LauncherKeycap: View {
    let text: String
    var body: some View {
        Text(text).font(SwitcharooTypography.ui(size: 11)).foregroundStyle(.secondary)
            .padding(.horizontal, 6).frame(minWidth: 22, minHeight: 21)
            .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 5))
    }
}
struct LauncherItemAction: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let key: String
    let modifiers: NSEvent.ModifierFlags
    let shortcut: String
    var enabled = true
    let run: () -> Void
    static func actions(for item: LauncherResult, model: LauncherModel) -> [Self] {
        if item.id == "launcher-bar" {
            return [
                .init(
                    id: "browse", title: "Browse Commands", symbol: "list.bullet", key: "", modifiers: [],
                    shortcut: "",
                    run: {
                        model.showingCommands = true
                        model.selectedID =
                            model.results(
                                apps: ApplicationCatalog.shared.applications,
                                config: WindowManager.shared.configuration
                            ).first?.id ?? ""
                        model.focusGeneration += 1
                        LauncherController.shared.resize()
                    }),
                .init(
                    id: "add-pin", title: "Pin an Item", symbol: "plus", key: "", modifiers: [], shortcut: "",
                    run: { DispatchQueue.main.async { model.showingPinPicker = true } }),
                .init(
                    id: "settings", title: "Switcharoo Settings", symbol: "gearshape", key: "", modifiers: [],
                    shortcut: WMRecorderButton.label(AppShortcuts.shared.configuration[.settings]),
                    run: { model.navigate(.settings) }),
                .init(
                    id: "appearance", title: "Toggle System Appearance", symbol: "circle.lefthalf.filled", key: "",
                    modifiers: [], shortcut: "",
                    run: {
                        model.choose(
                            .init(
                                id: "system-appearance", title: "Toggle System Appearance", detail: "System",
                                symbol: "circle.lefthalf.filled", action: .toggleSystemAppearance))
                    }),
            ]
        }
        let title: String
        switch item.action {
        case .snippet: title = "Copy Snippet"
        case .openURL: title = "Open URL"
        case .application: title = "Open Application"
        case .toggleSystemAppearance: title = "Toggle Appearance"
        case .appearance: title = "Use Appearance"
        case .command: title = "Run Command"
        case .route: title = "Open"
        }
        var actions: [Self] = [
            .init(
                id: "open", title: title, symbol: "arrow.up.right", key: "\r", modifiers: [], shortcut: "↩",
                run: { model.choose(item) })
        ]
        if case .route(.reader) = item.action { return actions }
        if case .route(.lookup) = item.action { return actions }
        if case .snippet(let id) = item.action, let item = Workspace.shared.snippets.first(where: { $0.id == id })
        {
            actions.append(
                .init(
                    id: "insert", title: "Insert Snippet", symbol: "text.insert", key: "\r", modifiers: .command,
                    shortcut: "⌘ ↩",
                    run: {
                        model.clearSubmittedQuery()
                        TextDelivery.insert(item.text)
                    }))
        }
        if case .application(let app) = item.action {
            actions += [
                .init(
                    id: "reveal", title: "Show in Finder", symbol: "folder", key: "\r", modifiers: .command,
                    shortcut: "⌘ ↩",
                    run: {
                        LauncherController.shared.dismiss()
                        NSWorkspace.shared.activateFileViewerSelecting([app.url])
                    }),
                .init(
                    id: "contents", title: "Show Package Contents", symbol: "shippingbox", key: "\r",
                    modifiers: [.command, .option], shortcut: "⌥ ⌘ ↩",
                    run: {
                        LauncherController.shared.dismiss()
                        NSWorkspace.shared.open(app.url.appendingPathComponent("Contents", isDirectory: true))
                    }),
                .init(
                    id: "copy-path", title: "Copy Path", symbol: "doc.on.doc", key: "c",
                    modifiers: [.command, .option], shortcut: "⌥ ⌘ C",
                    run: {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(app.url.path, forType: .string)
                    }),
            ]
        }
        if case .command = item.action {
            actions.append(
                .init(
                    id: "configure", title: "Configure Window Shortcuts", symbol: "slider.horizontal.3", key: "",
                    modifiers: [], shortcut: "", run: { model.navigate(.windowControls) }))
        }
        if case .openURL(let url) = item.action {
            actions.append(
                .init(
                    id: "copy-url", title: "Copy URL", symbol: "doc.on.doc", key: "c",
                    modifiers: [.command, .option], shortcut: "⌥ ⌘ C",
                    run: {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(url.absoluteString, forType: .string)
                    }))
            return actions
        }
        let pinned = model.usage.pinned.contains(item.id)
        actions.append(
            .init(
                id: "pin", title: pinned ? "Unpin from Bar" : "Pin to Bar", symbol: pinned ? "pin.slash" : "pin",
                key: "p", modifiers: [.command, .shift], shortcut: "⇧ ⌘ P",
                enabled: pinned || model.usage.pinned.count < 3, run: { model.togglePin(item.id) }))
        return actions
    }
}
struct LauncherActionsPopover: View {
    @Environment(\.colorScheme) private var scheme
    let item: LauncherResult
    @ObservedObject var model: LauncherModel
    @State private var query = ""
    @State private var selected = "open"
    @FocusState private var focused: Bool
    private var actions: [LauncherItemAction] {
        LauncherItemAction.actions(for: item, model: model).filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(item.title).font(SwitcharooTypography.ui(size: 12, weight: .medium)).foregroundStyle(.secondary)
                .lineLimit(1).padding(16)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(actions) { action in
                            Button {
                                perform(action)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: action.symbol).frame(width: 20)
                                    Text(action.title)
                                    Spacer(minLength: 10)
                                    if !action.shortcut.isEmpty { LauncherKeycap(text: action.shortcut) }
                                }.font(SwitcharooTypography.ui(size: 13)).padding(.horizontal, 12).frame(
                                    height: 38
                                )
                                .foregroundStyle(action.enabled ? Color.primary : Color.secondary)
                                .background(
                                    selected == action.id ? Color.primary.opacity(0.075) : .clear,
                                    in: RoundedRectangle(cornerRadius: 9)
                                )
                                .contentShape(Rectangle())
                            }.buttonStyle(LauncherHoverStyle(radius: 9)).disabled(!action.enabled).id(action.id)
                                .keyboardShortcut(
                                    action.modifiers.isEmpty
                                        ? nil
                                        : KeyboardShortcut(
                                            KeyEquivalent(action.key.first ?? "\r"),
                                            modifiers: eventModifiers(action.modifiers)))
                        }
                        if actions.isEmpty { Text("No actions").foregroundStyle(.secondary).padding(16) }
                    }.padding(.horizontal, 8)
                }.frame(height: CGFloat(min(7, max(1, actions.count)) * 40 + 8))
                    .onChange(of: selected) { _, id in proxy.scrollTo(id) }
            }
            Divider()
            TextField("Search actions…", text: $query).textFieldStyle(.plain).font(
                SwitcharooTypography.ui(size: 14)
            ).focused($focused)
                .onKeyPress(.downArrow) {
                    move(1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    move(-1)
                    return .handled
                }
                .onSubmit { if let action = actions.first(where: { $0.id == selected }) { perform(action) } }
                .padding(.horizontal, 16).frame(height: 50)
        }.frame(width: 350).background(ToolStyle.background(scheme))
            .onAppear {
                selected = actions.first(where: { $0.enabled })?.id ?? ""
                focused = true
            }
            .onChange(of: query) { _, _ in selected = actions.first(where: { $0.enabled })?.id ?? "" }
            .onExitCommand { model.actionItem = nil }
            .background {
                Button("") { model.actionItem = nil }.keyboardShortcut("k", modifiers: .command).hidden()
                    .accessibilityHidden(true)
            }
    }
    private func perform(_ action: LauncherItemAction) {
        guard action.enabled else { return }
        model.actionItem = nil
        action.run()
    }
    private func move(_ delta: Int) {
        let enabled = actions.filter(\.enabled)
        guard !enabled.isEmpty else { return }
        let index = enabled.firstIndex(where: { $0.id == selected }) ?? (delta > 0 ? -1 : 0)
        selected = enabled[(index + delta + enabled.count) % enabled.count].id
    }
    private func eventModifiers(_ flags: NSEvent.ModifierFlags) -> SwiftUI.EventModifiers {
        var result: SwiftUI.EventModifiers = []
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.option) { result.insert(.option) }
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.control) { result.insert(.control) }
        return result
    }
}
struct LauncherPinPicker: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var model: LauncherModel
    @ObservedObject var catalog: ApplicationCatalog
    @ObservedObject var manager: WindowManager
    @State private var query = ""
    @State private var selected = ""
    @FocusState private var focused: Bool
    private var items: [LauncherResult] {
        model.pinCandidates(apps: catalog.applications, config: manager.configuration).filter {
            query.isEmpty || LauncherSearch.score(query, in: $0.title, keywords: $0.keywords) != nil
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Pin an item…", text: $query).textFieldStyle(.plain).focused($focused)
                    .onKeyPress(.downArrow) {
                        move(1)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        move(-1)
                        return .handled
                    }
                    .onSubmit {
                        if let item = items.first(where: { $0.id == selected }) { model.togglePin(item.id) }
                    }
                Text("\(model.usage.pinned.count)/3").foregroundStyle(.secondary).font(
                    SwitcharooTypography.ui(size: 11))
            }.padding(.horizontal, 16).frame(height: 50)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(items) { item in
                            let pinned = model.usage.pinned.contains(item.id)
                            Button {
                                selected = item.id
                                model.togglePin(item.id)
                            } label: {
                                HStack(spacing: 10) {
                                    if case .application(let app) = item.action {
                                        Image(nsImage: catalog.icon(app)).resizable().frame(width: 18, height: 18)
                                    } else {
                                        Image(systemName: item.symbol).frame(width: 18, height: 18)
                                    }
                                    Text(item.title).lineLimit(1)
                                    Spacer()
                                    if pinned {
                                        Image(systemName: "checkmark").font(SwitcharooTypography.ui(size: 12))
                                    }
                                }.padding(.horizontal, 10).frame(height: 36).contentShape(Rectangle())
                                    .background(
                                        selected == item.id ? Color.primary.opacity(0.065) : .clear,
                                        in: RoundedRectangle(cornerRadius: 8))
                            }.buttonStyle(LauncherHoverStyle()).disabled(!pinned && model.usage.pinned.count >= 3)
                                .id(item.id)
                        }
                        if items.isEmpty { Text("No results").foregroundStyle(.secondary).padding(16) }
                    }.padding(8)
                }.frame(height: 280).onChange(of: selected) { _, id in proxy.scrollTo(id) }
            }
        }.font(SwitcharooTypography.ui(size: 13)).frame(width: 320).background(ToolStyle.background(scheme))
            .onAppear {
                focused = true
                selected = items.first?.id ?? ""
            }
            .onChange(of: query) { _, _ in selected = items.first?.id ?? "" }
            .onExitCommand { model.showingPinPicker = false }
    }
    private func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        let index = items.firstIndex(where: { $0.id == selected }) ?? 0
        selected = items[(index + delta + items.count) % items.count].id
    }
}
