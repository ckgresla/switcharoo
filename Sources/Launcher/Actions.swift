import AppKit
import SwiftUI

extension View {
    func listNavigation(_ move: @escaping (Int) -> Void) -> some View {
        self.onKeyPress(.downArrow) { move(1); return .handled }
            .onKeyPress(.upArrow) { move(-1); return .handled }
            .onKeyPress(keys: ["j", "k"], phases: [.down, .repeat]) { press in
                guard press.modifiers == .control else { return .ignored }
                move(press.key == "j" ? 1 : -1)
                return .handled
            }
    }
}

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
                                apps: ApplicationCatalog.shared.applications
                            ).first?.id ?? ""
                        model.focusGeneration += 1
                        LauncherController.shared.resize()
                    }),
                .init(
                    id: "favorites", title: "Manage Favorites", symbol: "star", key: "", modifiers: [], shortcut: "",
                    run: { model.actionItem = LauncherModel.favoritesContext }),
                .init(
                    id: "settings", title: "Switcharoo Settings", symbol: "gearshape", key: "", modifiers: [],
                    shortcut: WMRecorderButton.label(AppShortcuts.shared.configuration[.settings]),
                    run: { model.navigate(.settings) }),
            ]
        }
        let title: String
        switch item.action {
        case .snippet: title = "Copy Snippet"
        case .openURL: title = "Open URL"
        case .application: title = "Open Application"
        case .toggleSystemAppearance: title = "Toggle Appearance"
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
        return actions + rankingActions(for: item, model: model)
    }

    static func rankingActions(for item: LauncherResult, model: LauncherModel) -> [Self] {
        switch item.action {
        case .openURL, .route(.reader), .route(.lookup): return []
        default: break
        }
        let favorite = model.usage.favorites.contains(item.id)
        return [
            .init(id: "favorite", title: favorite ? "Remove from Favorites" : "Add to Favorites",
                  symbol: favorite ? "star.fill" : "star", key: "p", modifiers: [.command, .shift],
                  shortcut: "⇧ ⌘ P", run: { model.toggleFavorite(item.id) }),
            .init(id: "reset-ranking", title: "Reset Ranking", symbol: "arrow.counterclockwise",
                  key: "", modifiers: [], shortcut: "", enabled: model.usage.hasRanking(item.id),
                  run: { model.resetRanking(item.id) })
        ]
    }
}

/// Both the action list and the favorites editor occupy the launcher itself.
struct LauncherActionsPage: View {
    let item: LauncherResult
    @ObservedObject var model: LauncherModel
    @ObservedObject var catalog: ApplicationCatalog
    @State private var query = ""
    @State private var selected = ""
    @State private var filterPinned = false
    private var managing: Bool { item.id == LauncherModel.favoritesContext.id }
    private var actions: [LauncherItemAction] {
        guard !managing else { return [] }
        return LauncherItemAction.actions(for: item, model: model).filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
        }
    }
    private var candidates: [LauncherResult] {
        guard managing else { return [] }
        return model.favoriteCandidates(apps: catalog.applications).filter {
            query.isEmpty || LauncherSearch.score(query, in: $0.title, keywords: $0.keywords) != nil
        }
    }
    private var choices: [String] {
        managing ? candidates.map(\.id) : actions.filter(\.enabled).map(\.id)
    }
    private func move(_ delta: Int) {
        let ids = choices
        guard !ids.isEmpty else { return }
        let index = ids.firstIndex(of: selected) ?? (delta > 0 ? -1 : 0)
        selected = ids[(index + delta + ids.count) % ids.count]
    }
    private func submit(_ modifiers: NSEvent.ModifierFlags) {
        if managing {
            let matches = candidates
            if let entry = matches.first(where: { $0.id == selected }) ?? matches.first {
                model.toggleFavorite(entry.id)
            }
        } else {
            let enabled = actions.filter(\.enabled)
            if let action = enabled.first(where: { $0.id == selected }) ?? enabled.first { perform(action) }
        }
    }
    private func perform(_ action: LauncherItemAction) {
        if action.id != "favorites" { model.actionItem = nil }
        action.run()
    }
    private func back() {
        if !query.isEmpty { query = "" }
        else { model.actionItem = nil }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                Button(action: back) {
                    Image(systemName: "chevron.left").font(.system(size: 14, weight: .medium))
                        .frame(width: 30, height: 32)
                }.buttonStyle(LauncherHoverStyle()).help("Back · Esc").accessibilityLabel("Back")
                Text(managing ? "Favorites" : "Actions").font(.system(size: 18, weight: .semibold))
                if !managing {
                    Circle().fill(.tertiary).frame(width: 4, height: 4)
                    Text(item.title).lineLimit(1).font(.system(size: 16)).foregroundStyle(.secondary)
                }
                LauncherDragArea().frame(minWidth: 12, maxWidth: .infinity, maxHeight: .infinity)
                LauncherFilter(model: model, text: $query, pinned: $filterPinned, name: "actions",
                               back: back, move: move, submit: submit, actionID: item.id)
            }.padding(.leading, 16).padding(.trailing, 24).frame(height: 68)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if managing {
                            ForEach(candidates) { entry in
                                Button {
                                    selected = entry.id
                                    model.toggleFavorite(entry.id)
                                } label: {
                                    row(entry.id, title: entry.title) {
                                        if case .application(let app) = entry.action {
                                            Image(nsImage: catalog.icon(app)).resizable()
                                        } else { Image(systemName: entry.symbol) }
                                    } trailing: {
                                        if model.usage.favorites.contains(entry.id) {
                                            Image(systemName: "star.fill").font(.system(size: 13))
                                                .accessibilityLabel("Favorite")
                                        }
                                    }
                                }.id(entry.id)
                            }
                        } else {
                            ForEach(actions) { action in
                                Button { perform(action) } label: {
                                    row(action.id, title: action.title) {
                                        Image(systemName: action.symbol)
                                    } trailing: {
                                        if !action.shortcut.isEmpty { LauncherKeycap(text: action.shortcut) }
                                    }
                                }.disabled(!action.enabled).opacity(action.enabled ? 1 : 0.45).id(action.id)
                            }
                        }
                        if managing ? candidates.isEmpty : actions.isEmpty {
                            Text(managing ? "No matches" : "No actions").foregroundStyle(.secondary).frame(height: 42)
                        }
                    }.padding(.horizontal, 12).buttonStyle(LauncherHoverStyle(radius: 10))
                }.padding(.bottom, 14)
                .onChange(of: selected) { _, id in proxy.scrollTo(id) }
                .onChange(of: model.usage.favorites) { _, _ in
                    if managing { proxy.scrollTo(selected) }
                }
            }
        }
        .onChange(of: query, initial: true) { _, _ in selected = choices.first ?? "" }
    }

    private func row<Icon: View, Trailing: View>(_ id: String, title: String,
        @ViewBuilder icon: () -> Icon, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 12) {
            icon().frame(width: 20, height: 20).font(.system(size: 16))
            Text(title).lineLimit(1)
            Spacer(minLength: 8)
            trailing()
        }.font(.system(size: 14)).padding(.horizontal, 14).frame(height: 40)
            .background(.primary.opacity(selected == id ? 0.065 : 0), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
    }
}
