import ServiceManagement
import SwiftUI

/// Each row supplies one primary action, shared by the keyboard and pointer.
private struct PreferenceRow: Identifiable {
    let title: String
    let symbol: String
    var value = ""
    var enabled: Bool? = nil
    var shortcut: AppShortcutID? = nil
    var menu: MenuCommand? = nil
    let action: () -> Void
    var id: String { title }
}

enum SettingsNavigation {
    static func step(_ current: Int, by offset: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return (max(0, min(count - 1, current)) + offset % count + count) % count
    }
    static func matches(_ title: String, filter: String) -> Bool {
        filter.split(whereSeparator: \.isWhitespace).allSatisfy {
            title.localizedCaseInsensitiveContains(String($0))
        }
    }
}

struct SwitcharooSettingsView: View {
    @ObservedObject var model: LauncherModel
    @ObservedObject private var workspace = Workspace.shared
    @ObservedObject private var shortcuts = AppShortcuts.shared
    @ObservedObject private var voice = Dictation.shared
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var appearance = SwitcharooAppearance.saved
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError = ""
    @State private var selected = 0
    @State private var recording: AppShortcutID?
    private var section: String { model.settingsSection }
    private var config: WorkspaceConfiguration { workspace.config }
    private func go(_ page: String) {
        model.openSection(page)
        if page == "Voice" { voice.scan() }
    }
    private func page(_ title: String, _ symbol: String) -> PreferenceRow {
        .init(title: title, symbol: symbol) { go(title) }
    }
    private func changeMenu(_ item: MenuCommand, offset: Int) {
        workspace.edit { cfg in
            guard let i = cfg.menu.firstIndex(of: item), cfg.menu.indices.contains(i + offset) else { return }
            cfg.menu.swapAt(i, i + offset)
        }
    }
    private var rows: [PreferenceRow] {
        switch section {
        case "Search":
            return SearchSource.allCases.map { source in
                PreferenceRow(title: source.title, symbol: source.symbol, enabled: config.sources.contains(source))
                {
                    workspace.edit { cfg in
                        if cfg.sources.contains(source) {
                            cfg.sources.removeAll { $0 == source }
                        } else {
                            cfg.sources.append(source)
                        }
                    }
                }
            }
        case "Shortcuts":
            return AppShortcutID.allCases.map { id in
                PreferenceRow(
                    title: id.title, symbol: "keyboard",
                    value: WMRecorderButton.label(shortcuts.configuration[id]), shortcut: id
                ) {
                    recording = id
                }
            }
        case "Menu bar":
            return (config.menu + MenuCommand.allCases.filter { !config.menu.contains($0) }).map { item in
                PreferenceRow(
                    title: item.label, symbol: "menubar.rectangle", enabled: config.menu.contains(item), menu: item
                ) {
                    workspace.edit { cfg in
                        if cfg.menu.contains(item) {
                            cfg.menu.removeAll { $0 == item }
                        } else {
                            cfg.menu.append(item)
                        }
                    }
                }
            }
        case "Voice":
            var items = [
                PreferenceRow(title: "Automatic", symbol: "waveform", enabled: voice.choice == "auto") {
                    if voice.phase == .idle && voice.download == nil { voice.choice = "auto" }
                }
            ]
            for speech in voice.catalog?.models ?? [] {
                items.append(
                    .init(
                        title: speech.name, symbol: "cpu",
                        value: speech.installed ? "On this Mac" : "\(speech.size_mb) MB",
                        enabled: voice.choice == speech.id
                    ) {
                        if voice.phase == .idle && voice.download == nil { voice.choice = speech.id }
                    })
            }
            if let current = voice.model, !current.installed {
                items.append(
                    .init(
                        title: "Download " + current.name, symbol: "arrow.down.circle", value: voice.download ?? ""
                    ) { voice.fetch() })
            }
            items.append(
                .init(
                    title: "Open dictation", symbol: "mic",
                    value: WMRecorderButton.label(shortcuts.configuration[.dictation])
                ) { model.navigate(.dictation) })
            return items
        case "Advanced":
            return [
                .init(title: "Show time in bar", symbol: "clock", enabled: config.showTime) {
                    workspace.edit { $0.showTime.toggle() }
                },
                .init(title: "Reload configuration", symbol: "arrow.clockwise") { workspace.reload() },
                .init(title: "Show configuration in Finder", symbol: "folder") {
                    guard let folder = workspace.directory else { return }
                    let url = folder.appendingPathComponent(Workspace.preferences)
                    if FileManager.default.fileExists(atPath: url.path) || workspace.edit({ _ in }) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                },
            ]
        default:
            let corners = config.corners ?? .rounded
            return [
                .init(title: "Appearance", symbol: "circle.lefthalf.filled", value: appearance.title) {
                    let modes = SwitcharooAppearance.allCases
                    appearance = modes[((modes.firstIndex(of: appearance) ?? 0) + 1) % modes.count]
                    appearance.save()
                },
                .init(title: "Corners", symbol: "rectangle", value: corners.rawValue.capitalized) {
                    workspace.edit { $0.corners = corners.next }
                },
                .init(title: "Open at login", symbol: "power", enabled: launchAtLogin) {
                    setLogin(!launchAtLogin)
                },
                .init(
                    title: "Keep last search", symbol: "arrow.uturn.backward",
                    enabled: config.clearOnDismiss != true
                ) {
                    workspace.edit { $0.clearOnDismiss = $0.clearOnDismiss != true }
                },
                page("Layout", "rectangle.3.group"),
                page("Search", "magnifyingglass"),
                page("Shortcuts", "keyboard"),
                page("Voice", "waveform"),
                .init(title: "Windows", symbol: "rectangle.split.2x1") { model.navigate(.windowControls) },
                page("Menu bar", "menubar.rectangle"),
                page("Advanced", "slider.horizontal.3"),
            ]
        }
    }
    private var filtered: [PreferenceRow] {
        rows.filter { SettingsNavigation.matches($0.title + " " + $0.value, filter: model.settingsFilter) }
    }
    private func submit(_ flags: NSEvent.ModifierFlags) {
        let list = filtered
        guard list.indices.contains(selected) else { return }
        let row = list[selected]
        if let item = row.menu, flags.contains(.option) {
            changeMenu(item, offset: flags.contains(.shift) ? -1 : 1)
        } else {
            row.action()
        }
    }
    private var message: String {
        if !workspace.issue.isEmpty { return workspace.issue }
        switch section {
        case "Shortcuts": return shortcuts.message
        case "Voice": return voice.issue
        default: return loginError
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: model.back) { Image(systemName: "chevron.left").frame(width: 28, height: 32) }
                    .buttonStyle(LauncherHoverStyle()).help("Back · Esc").accessibilityLabel("Back")
                Button("Settings") { go("General") }.buttonStyle(.plain).font(.system(size: 17, weight: .semibold))
                Circle().fill(.secondary).frame(width: 3, height: 3)
                Text(section).font(.system(size: 16)).foregroundStyle(.secondary)
                LauncherDragArea().frame(minWidth: 12, maxWidth: .infinity, maxHeight: .infinity)
                if section != "Layout" {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    LauncherSearchField(
                        text: $model.settingsFilter, focusGeneration: model.focusGeneration,
                        move: { delta in
                            selected = SettingsNavigation.step(selected, by: delta, count: filtered.count)
                        }, submit: submit, escape: model.back, filtering: true
                    )
                    .frame(width: 120, height: 30)
                }
            }.padding(.leading, 15).padding(.trailing, 20).frame(height: 64)
            Divider()
            if section == "Layout" {
                LayoutEditor()
            } else {
                let items = filtered
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 2) {
                            if items.isEmpty { Text("No matching settings").foregroundStyle(.secondary).padding() }
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, row in
                                setting(row, index: index).id(row.id)
                            }
                        }.padding(10)
                    }.onChange(of: selected) { _, index in
                        if items.indices.contains(index) { proxy.scrollTo(items[index].id) }
                    }
                    .onChange(of: items.map(\.id)) { _, ids in selected = min(selected, max(0, ids.count - 1)) }
                    .id(section)
                }
            }
            if !message.isEmpty { Text(message).font(.callout).padding(8) }
            if section != "Layout" {
                Divider()
                HStack(spacing: 7) {
                    LauncherKeycap(text: "↑")
                    LauncherKeycap(text: "↓")
                    Text("Move")
                    Spacer()
                    if section == "Menu bar" {
                        LauncherKeycap(text: "⌥ ↩")
                        Text("Move down")
                    }
                    LauncherKeycap(text: "↩")
                    Text("Select")
                    LauncherKeycap(text: "esc").padding(.leading, 9)
                    Text("Back")
                }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 22).frame(height: 44)
            }
        }.font(.system(size: 15))
            .onChange(of: model.settingsFilter) { _, _ in selected = 0 }
            .onChange(of: section) { _, _ in
                selected = 0
                recording = nil
            }
            .animation(reduced ? nil : .easeOut(duration: 0.12), value: section)
            .onExitCommand { model.back() }
    }
    private func setting(_ row: PreferenceRow, index: Int) -> some View {
        HStack(spacing: 10) {
            Button {
                selected = index
                row.action()
            } label: {
                HStack(spacing: 13) {
                    Image(systemName: row.symbol).font(.system(size: 16)).frame(width: 22).foregroundStyle(
                        .secondary)
                    Text(row.title).lineLimit(1)
                    Spacer()
                    if !row.value.isEmpty, recording == nil || row.shortcut != recording {
                        Text(row.value).font(.system(size: 14)).foregroundStyle(.secondary)
                    }
                }.frame(height: 42).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let id = row.shortcut, id == recording {
                WMShortcutRecorder(
                    shortcut: Binding(get: { shortcuts.configuration[id] }, set: { shortcuts.update(id, to: $0) }),
                    autoStart: true,
                    completion: {
                        recording = nil
                        model.focusGeneration += 1
                    }
                ).frame(width: 166, height: 28)
            }
            if let item = row.menu, let i = config.menu.firstIndex(of: item) {
                Button {
                    changeMenu(item, offset: -1)
                } label: {
                    Image(systemName: "chevron.up")
                }.disabled(i == 0).help("Move up")
                Button {
                    changeMenu(item, offset: 1)
                } label: {
                    Image(systemName: "chevron.down")
                }.disabled(i + 1 == config.menu.count).help("Move down")
            }
            if let on = row.enabled {
                if section == "Voice" {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").onTapGesture(perform: row.action)
                } else {
                    Toggle("", isOn: Binding(get: { on }, set: { _ in row.action() })).toggleStyle(PanelToggle())
                        .accessibilityLabel(row.title)
                }
            } else if row.value.isEmpty || section == "General" {
                Image(systemName: row.value.isEmpty ? "chevron.right" : "chevron.up.chevron.down")
                    .font(.system(size: 11)).foregroundStyle(.secondary).onTapGesture(perform: row.action)
            }
        }.buttonStyle(.plain).padding(.horizontal, 14)
            .background(.primary.opacity(index == selected ? 0.065 : 0), in: RoundedRectangle(cornerRadius: 11))
            .onHover { hovering in if hovering { selected = index } }
            .contextMenu {
                if let id = row.shortcut {
                    Button("Reset shortcut") { shortcuts.update(id, to: id.defaultShortcut) }
                }
            }
    }
    private func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError =
                SMAppService.mainApp.status == .requiresApproval
                ? "Enable Switcharoo in System Settings → General → Login Items." : ""
        } catch { loginError = error.localizedDescription }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
