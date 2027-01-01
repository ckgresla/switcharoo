import ServiceManagement
import SwiftUI

/// Each row supplies one primary action, shared by the keyboard and pointer.
private struct PreferenceRow: Identifiable {
    let title: String
    let symbol: String
    var value = ""
    var enabled: Bool? = nil
    var choice = false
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
    @ObservedObject private var shade = MenuShade.shared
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
            cfg.moveMenuItem(item, by: offset)
        }
    }
    private var rows: [PreferenceRow] {
        switch section {
        case "Animations":
            return PanelMotion.allCases.map { option in
                PreferenceRow(
                    title: option.rawValue.capitalized, symbol: "",
                    value: "\(Int((option.duration * 1000).rounded())) ms",
                    enabled: option == (config.motion ?? .smooth), choice: true
                ) {
                    workspace.edit { $0.motion = option }
                }
            }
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
            } + [page("Tab modes", "arrow.right.to.line")]
        case "Tab modes":
            return [
                PreferenceRow(title: "Files", symbol: "folder", enabled: config.filesMode != false) {
                    workspace.edit { $0.filesMode = config.filesMode == false }
                },
                PreferenceRow(title: "Snippets", symbol: "text.quote", enabled: config.snippetsMode == true) {
                    workspace.edit { $0.snippetsMode = config.snippetsMode != true }
                },
                PreferenceRow(title: "Search file contents", symbol: "doc.text", enabled: config.fileContents != false) {
                    workspace.edit { $0.fileContents = config.fileContents == false }
                },
                PreferenceRow(title: "Semantic file matches", symbol: "sparkle.magnifyingglass", enabled: config.relatedFiles != false) {
                    workspace.edit { $0.relatedFiles = config.relatedFiles == false }
                },
            ]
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
            var controls = [
                PreferenceRow(title: "Hidden Bar", symbol: "menubar.rectangle", enabled: config.hiddenBar == true) {
                    workspace.edit { $0.hiddenBar = $0.hiddenBar != true }
                }
            ]
            if config.hiddenBar == true {
                controls.append(PreferenceRow(title: "Show All Menu Bar Icons", symbol: "chevron.left",
                    value: shade.collapsed ? "Hidden" : "Visible") { shade.showAll() })
            }
            return controls + (config.visibleMenu + MenuCommand.allCases.filter { $0 != .schedule && !config.menu.contains($0) }).map { item in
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
                PreferenceRow(
                    title: "Automatic", symbol: "waveform", enabled: voice.choice == "auto", choice: true
                ) {
                    if voice.phase == .idle && voice.download == nil { voice.choice = "auto" }
                }
            ]
            for speech in voice.catalog?.models ?? [] {
                items.append(
                    .init(
                        title: speech.name, symbol: "cpu",
                        value: speech.managed
                            ? "In Switcharoo" : speech.installed ? "On this Mac" : "\(speech.size_mb) MB",
                        enabled: voice.choice == speech.id, choice: true
                    ) {
                        if voice.phase == .idle && voice.download == nil { voice.choice = speech.id }
                    })
            }
            if let current = voice.model, current.installed, !current.managed {
                items.append(
                    .init(
                        title: "Keep a copy in Switcharoo", symbol: "square.and.arrow.down",
                        value: voice.download ?? ""
                    ) { voice.fetch(keep: true) })
            }
            if let current = voice.model, !current.installed {
                items.append(
                    .init(
                        title: "Download " + current.name, symbol: "arrow.down.circle", value: voice.download ?? ""
                    ) { voice.fetch() })
            }
            items.append(
                .init(
                    title: "Voice Transcription", symbol: "mic",
                    value: WMRecorderButton.label(shortcuts.configuration[.dictation])
                ) { model.navigate(.dictation) })
            items.append(
                .init(title: "Show live text", symbol: "captions.bubble", enabled: config.liveDictation == true) {
                    workspace.edit { $0.liveDictation = $0.liveDictation != true }
                })
            items.append(page("Vocabulary", "text.book.closed"))
            items.append(
                .init(
                    title: "Save dictations on this Mac", symbol: "clock.arrow.circlepath",
                    enabled: config.saveDictations != false
                ) {
                    workspace.edit { $0.saveDictations = $0.saveDictations == false }
                })
            items.append(
                .init(title: "Hold shortcut to talk", symbol: "hand.tap", enabled: config.pushToTalk != false) {
                    workspace.edit { $0.pushToTalk = $0.pushToTalk == false }
                })
            items.append(
                .init(title: "Copy only", symbol: "doc.on.doc", enabled: config.copyVoiceOnly == true) {
                    workspace.edit { $0.copyVoiceOnly = $0.copyVoiceOnly != true }
                })
            if config.copyVoiceOnly != true {
                items.append(
                    .init(
                        title: "Restore clipboard after pasting", symbol: "clipboard",
                        enabled: config.restoreVoiceClipboard != false
                    ) {
                        workspace.edit { $0.restoreVoiceClipboard = $0.restoreVoiceClipboard == false }
                    })
            }
            items.append(
                .init(
                    title: "Add a space after dictation", symbol: "space",
                    enabled: config.voiceTrailingSpace == true
                ) {
                    workspace.edit { $0.voiceTrailingSpace = $0.voiceTrailingSpace != true }
                })
            items.append(
                .init(
                    title: "Play recording sounds", symbol: "speaker.wave.2", enabled: config.voiceFeedback == true
                ) {
                    workspace.edit { $0.voiceFeedback = $0.voiceFeedback != true }
                })
            return items
        case "Advanced":
            return [
                .init(title: "Show active timers in bar", symbol: "timer", enabled: config.showTimers == true) {
                    workspace.edit { $0.showTimers = $0.showTimers != true }
                },
                .init(title: "Show time in bar", symbol: "clock", enabled: config.showTime) {
                    workspace.edit { $0.showTime.toggle() }
                },
                .init(title: "Bar clock", symbol: "clock.badge.checkmark", value: (config.barClockStyle ?? .standard).rawValue.capitalized) {
                    let styles = WidgetStyle.allCases
                    let i = styles.firstIndex(of: config.barClockStyle ?? .standard) ?? 1
                    workspace.edit { $0.barClockStyle = styles[(i + 1) % styles.count] }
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
            let motion = config.motion ?? .smooth
            return [
                .init(title: "Appearance", symbol: "circle.lefthalf.filled", value: appearance.title) {
                    let modes = SwitcharooAppearance.allCases
                    appearance = modes[((modes.firstIndex(of: appearance) ?? 0) + 1) % modes.count]
                    appearance.save()
                },
                .init(title: "Animations", symbol: "water.waves", value: motion.rawValue.capitalized) {
                    go("Animations")
                },
                .init(title: "Corners", symbol: "rectangle", value: "\(Int(workspace.currentRadius)) pt") {
                    workspace.usePreset(
                        CornerStyle.allCases.first(where: { $0.radius == workspace.currentRadius })?.next
                            ?? .rounded)
                },
                .init(title: "Corner infill", symbol: "rectangle.inset.filled", enabled: config.cornerInfill == true) {
                    workspace.edit { $0.cornerInfill = $0.cornerInfill != true }
                },
                .init(title: "Open at login", symbol: "power", enabled: launchAtLogin) {
                    setLogin(!launchAtLogin)
                },
                .init(
                    title: "Launcher", symbol: "rectangle.topthird.inset.filled",
                    value: config.fullLauncher == true ? "Full" : "Compact"
                ) {
                    workspace.edit { $0.fullLauncher = $0.fullLauncher != true }
                },
                page("Layout", "rectangle.3.group"),
                page("Search", "magnifyingglass"),
                page("Shortcuts", "keyboard"),
                page("Voice", "waveform"),
                page("Window Management", "rectangle.split.2x1"),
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
        case "Menu bar": return shade.message
        case "Shortcuts": return shortcuts.message
        case "Voice": return voice.issue
        case "Animations" where reduced: return "Reduce Motion is enabled in macOS."
        default: return loginError
        }
    }
    private func adjust(_ delta: Int) -> Bool {
        guard model.settingsFilter.isEmpty, filtered.indices.contains(selected) else { return false }
        switch filtered[selected].title {
        case "Launcher": workspace.edit { $0.fullLauncher = delta > 0 }
        case "Appearance":
            let modes = SwitcharooAppearance.allCases
            let i = modes.firstIndex(of: appearance) ?? 0
            appearance = modes[SettingsNavigation.step(i, by: delta, count: modes.count)]
            appearance.save()
        case "Corners": workspace.setRadius(workspace.currentRadius + Double(delta))
        case "Animations":
            let choices = PanelMotion.allCases
            let i = choices.firstIndex(of: config.motion ?? .smooth) ?? 0
            workspace.edit { $0.motion = choices[SettingsNavigation.step(i, by: delta, count: choices.count)] }
        default: return false
        }
        return true
    }
    var body: some View {
        let items = filtered
        let motion = PanelMotion.current
        VStack(spacing: 0) {
            SettingsHeader(
                model: model, back: model.back,
                move: { selected = SettingsNavigation.step(selected, by: $0, count: filtered.count) },
                submit: submit, adjust: adjust)
            if section == "Animations", items.indices.contains(selected),
               let style = PanelMotion(rawValue: items[selected].title.lowercased()) {
                MotionSample(style: style, radius: workspace.currentRadius)
                    .padding(.horizontal, 14).padding(.bottom, 12)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 1) {
                        if items.isEmpty { Text("No matching settings").foregroundStyle(.secondary).padding() }
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, row in
                            setting(row, index: index).id(row.id)
                                .padding(
                                    .top,
                                    section == "General" && model.settingsFilter.isEmpty && index == 6 ? 12 : 0)
                        }
                    }.padding(.horizontal, 14).padding(.bottom, 8)
                }.scrollIndicators(.hidden)
                    .onChange(of: selected) { _, index in
                        if items.indices.contains(index) { proxy.scrollTo(items[index].id) }
                    }
                    .onChange(of: items.map(\.id)) { _, ids in selected = min(selected, max(0, ids.count - 1)) }
                    .id(section).transition(motion.transition)
            }
            if !message.isEmpty { Text(message).font(.callout).padding(6) }
            HStack(spacing: 18) {
                Text("esc   Back")
                Spacer()
                if section == "Menu bar" {
                    Text("⌥ ↩   Move down")
                } else if items.indices.contains(selected),
                    ["Corners", "Animations", "Appearance", "Launcher"].contains(items[selected].title)
                {
                    Text("← →   Adjust")
                } else {
                    Text("↑ ↓   Move")
                }
                Text("↩   Select")
            }.font(.system(size: 12, weight: .regular)).foregroundStyle(.secondary)
                .padding(.horizontal, 30).frame(height: 42)
        }.font(.system(size: 15))
            .onChange(of: model.settingsFilter) { _, _ in selected = 0 }
            .onChange(of: section, initial: true) { _, current in
                selected = current == "Animations" ? (filtered.firstIndex { $0.enabled == true } ?? 0) : 0
                recording = nil
            }
            .animation(motion.animation, value: section)
            .onExitCommand(perform: model.back)
    }
    private func setting(_ row: PreferenceRow, index: Int) -> some View {
        HStack(spacing: 10) {
            Button {
                selected = index
                row.action()
            } label: {
                HStack(spacing: 13) {
                    if !row.symbol.isEmpty {
                        Image(systemName: row.symbol).font(.system(size: 16)).frame(width: 22).foregroundStyle(
                            .secondary)
                    }
                    Text(row.title).lineLimit(1)
                    Spacer()
                    if !row.value.isEmpty, row.title != "Corners", row.title != "Animations",
                        row.title != "Appearance", row.title != "Launcher", row.title != "Bar clock",
                        recording == nil || row.shortcut != recording
                    {
                        Text(row.value).font(.system(size: 14)).foregroundStyle(.secondary)
                    }
                }.frame(height: 40).contentShape(Rectangle())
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
            if let item = row.menu, let i = config.visibleMenu.firstIndex(of: item) {
                Button {
                    changeMenu(item, offset: -1)
                } label: {
                    Image(systemName: "chevron.up")
                }.disabled(i == 0).help("Move up")
                Button {
                    changeMenu(item, offset: 1)
                } label: {
                    Image(systemName: "chevron.down")
                }.disabled(i + 1 == config.visibleMenu.count).help("Move down")
            }
            if row.title == "Corners" {
                RadiusTrack()
                Menu {
                    ForEach(CornerStyle.allCases, id: \.self) { style in
                        Button(style.rawValue.capitalized + "  ·  " + String(Int(style.radius)) + " pt") {
                            workspace.usePreset(style)
                        }
                    }
                } label: {
                    Text(row.value).monospacedDigit().font(.system(size: 13))
                }
                .menuStyle(.borderlessButton).frame(width: 66)
            } else if row.title == "Appearance" {
                HStack(spacing: 2) {
                    ForEach(SwitcharooAppearance.allCases, id: \.self) { option in
                        Button {
                            appearance = option
                            option.save()
                        } label: {
                            HStack(spacing: 6) {
                                Circle().fill(option == .light ? Color.white : Color.black)
                                    .overlay {
                                        if option == .system {
                                            Rectangle().fill(.white).frame(width: 7).offset(x: -3.5)
                                        }
                                    }.clipShape(Circle()).overlay(Circle().strokeBorder(.primary.opacity(0.22)))
                                    .frame(width: 14, height: 14)
                                Text(option.title)
                            }.modifier(OptionPill(active: appearance == option))
                        }.accessibilityAddTraits(appearance == option ? .isSelected : [])
                    }
                }
            } else if row.title == "Bar clock" {
                ForEach(WidgetStyle.allCases, id: \.self) { style in
                    let active = style == (config.barClockStyle ?? .standard)
                    Button { workspace.edit { $0.barClockStyle = style } } label: {
                        BarTime(style: style).modifier(OptionPill(active: active))
                    }.help(style.rawValue.capitalized).accessibilityAddTraits(active ? .isSelected : [])
                }
            } else if row.title == "Launcher" {
                HStack(spacing: 2) {
                    ForEach([false, true], id: \.self) { full in
                        let active = (config.fullLauncher == true) == full
                        Button {
                            workspace.edit { $0.fullLauncher = full }
                        } label: {
                            Label(full ? "Full" : "Compact", systemImage: full ? "list.bullet" : "minus")
                                .modifier(OptionPill(active: active))
                        }.accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
            } else if row.title == "Animations" {
                Button(action: row.action) {
                    HStack(spacing: 8) {
                        Text(row.value)
                        Image(systemName: "chevron.right").font(.system(size: 11))
                    }.foregroundStyle(.secondary).font(.system(size: 14))
                }
            } else if let on = row.enabled {
                if row.choice {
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
            .onHover { hovering in if hovering && workspace.previewRadius == nil { selected = index } }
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

struct SettingsHeader: View {
    @ObservedObject var model: LauncherModel
    var filtering = true
    let back: () -> Void
    let move: (Int) -> Void
    let submit: (NSEvent.ModifierFlags) -> Void
    var adjust: ((Int) -> Bool)? = nil
    @State private var hoveringFilter = false
    private var showFilter: Bool { hoveringFilter || model.filterPinned || !model.settingsFilter.isEmpty }
    var body: some View {
        HStack(spacing: 11) {
            Button(action: back) {
                Image(systemName: "chevron.left").font(.system(size: 14, weight: .medium)).frame(
                    width: 30, height: 32)
            }.buttonStyle(LauncherHoverStyle()).help("Back · Esc").accessibilityLabel("Back")
            Button("Settings") { model.openSection("General") }.buttonStyle(.plain).font(
                .system(size: 18, weight: .semibold))
            Circle().fill(.tertiary).frame(width: 4, height: 4)
            Text(model.settingsSection).lineLimit(1).font(.system(size: 16)).foregroundStyle(.secondary)
            LauncherDragArea().frame(minWidth: 12, maxWidth: .infinity, maxHeight: .infinity)
            if filtering {
                HStack(spacing: 0) {
                    Button {
                        model.filterPinned = true
                        model.focusGeneration += 1
                    } label: {
                        Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium))
                            .frame(width: 34, height: 34)
                    }.buttonStyle(.plain).keyboardShortcut("f").accessibilityLabel("Filter settings")
                    // Keep the native editor mounted, even at rest. Typing, arrows
                    // and Return must work before the pointer enters the toolbar.
                    LauncherSearchField(
                        text: $model.settingsFilter, focusGeneration: model.focusGeneration,
                        move: move,
                        submit: submit, escape: back, filtering: true, adjust: adjust
                    ).frame(width: 126, height: 30).frame(width: showFilter ? 126 : 1, alignment: .leading)
                        .clipped().opacity(showFilter ? 1 : 0).allowsHitTesting(showFilter)
                }
                .background(.primary.opacity(showFilter ? 0.055 : 0), in: Capsule())
                .contentShape(Rectangle()).onHover { hoveringFilter = $0 }
                .animation(PanelMotion.current.animation, value: showFilter)
            }
        }.padding(.leading, 16).padding(.trailing, 24).frame(height: 68)
    }
}

private struct OptionPill: ViewModifier {
    var active: Bool
    func body(content: Content) -> some View {
        content.font(.system(size: 13, weight: active ? .medium : .regular))
            .foregroundStyle(active ? Color.primary : Color.secondary)
            .padding(.horizontal, 10).frame(height: 28)
            .background(.primary.opacity(active ? 0.095 : 0), in: Capsule())
            .contentShape(Capsule()).animation(PanelMotion.current.feedback, value: active)
    }
}

/// Preview progress is sampled directly so even a saved Instant preference
/// can preview other styles. Stop drawing frames when the example settles.
extension PanelMotion {
    var previewDuration: Double { 0.70 + duration * 2 + exitDuration }
    func previewAmount(at time: Double) -> Double {
        if time < 0 { return 1 }
        if time < duration { return progress(time / duration) }
        let closing = time - duration - 0.46
        if closing < 0 { return 1 }
        if closing < exitDuration { return 1 - progress(closing / exitDuration) }
        let opening = closing - exitDuration - 0.24
        if opening < 0 { return 0 }
        return opening < duration ? progress(opening / duration) : 1
    }
}

private struct MotionSample: View {
    let style: PanelMotion
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var slow = false
    @State private var replay = 0
    @State private var amount = 1.0
    private struct Playback: Equatable {
        let style: PanelMotion
        let slow: Bool
        let replay: Int
        let reduced: Bool
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(style.rawValue.capitalized).fontWeight(.medium)
                Spacer()
                Button(slow ? "0.5×" : "1×") { slow.toggle() }
                    .frame(width: 38).help("Toggle half speed")
                    .accessibilityLabel(slow ? "Play at normal speed" : "Play at half speed")
                Button { replay += 1 } label: {
                    Label("Replay", systemImage: "arrow.counterclockwise")
                }
            }.font(.system(size: 13)).foregroundStyle(.secondary)
                .buttonStyle(LauncherHoverStyle(horizontal: 5, vertical: 4))
                .disabled(reduced).padding(.horizontal, 16).frame(height: 42)
            Group {
                HStack(spacing: 12) {
                    Image(systemName: "plus.forwardslash.minus").foregroundStyle(.secondary)
                    Text("18 × 24")
                    Spacer()
                    Text("432").fontWeight(.medium)
                }.font(.system(size: 16))
                    .padding(.horizontal, 18).frame(width: 314, height: 54)
                    .background(ToolStyle.background(scheme), in: RoundedRectangle(cornerRadius: radius * 0.75))
                    .shadow(color: .black.opacity(0.11), radius: 9, y: 3)
                    .blur(radius: style.blurRadius * (1 - amount))
                    .scaleEffect(style.initialScale + (1 - style.initialScale) * amount)
                    .offset(y: style.travel * (1 - amount)).opacity(amount)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 15)
                .accessibilityHidden(true)
        }.frame(height: 146)
            .background(.primary.opacity(0.046), in: RoundedRectangle(cornerRadius: 16))
            .task(id: Playback(style: style, slow: slow, replay: replay, reduced: reduced)) {
                amount = 1
                guard !reduced else { return }
                do {
                    try await Task.sleep(for: .milliseconds(85))
                    let start = CACurrentMediaTime()
                    while !Task.isCancelled {
                        let time = (CACurrentMediaTime() - start) / (slow ? 2 : 1)
                        let next = style.previewAmount(at: time)
                        if next != amount { amount = next }
                        if time >= style.previewDuration { break }
                        try await Task.sleep(for: .milliseconds(16))
                    }
                } catch { return }
            }
    }
}
