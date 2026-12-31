import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

// Native preferences share the launcher's quiet, neutral visual vocabulary.
// Controls and placement previews use monochrome contrast.
final class WMPreferencesState: ObservableObject {
    static let shared = WMPreferencesState()
    @Published var draft = WindowManager.shared.configuration
    @Published var selection = "left-half"
    @Published var message = ""
    @Published var error = false
    @Published var editing = false
}
struct WMPreferencesView: View {
    @ObservedObject var manager: WindowManager
    @ObservedObject private var state = WMPreferencesState.shared
    @ObservedObject var model: LauncherModel
    @Environment(\.colorScheme) private var scheme
    private var draft: WMConfiguration {
        get { state.draft }
        nonmutating set { state.draft = newValue }
    }
    private var selection: String {
        get { state.selection }
        nonmutating set { state.selection = newValue }
    }
    private var search: String { model.settingsFilter }
    private var message: String {
        get { state.message }
        nonmutating set { state.message = newValue }
    }
    private var error: Bool {
        get { state.error }
        nonmutating set { state.error = newValue }
    }
    private var editing: Bool {
        get { state.editing }
        nonmutating set { state.editing = newValue }
    }
    private var changed: Bool { draft != manager.configuration }
    private var commandIndex: Int? { draft.commands.firstIndex { $0.id == selection } }
    private var sceneIndex: Int? { draft.scenes.firstIndex { "scene:\($0.id.uuidString)" == selection } }
    private var entries: [(id: String, name: String, symbol: String, shortcut: WMShortcut?)] {
        var items = draft.commands.map { (id: $0.id, name: $0.name, symbol: "rectangle", shortcut: $0.shortcut) }
        items += draft.scenes.map {
            (id: "scene:\($0.id.uuidString)", name: $0.name, symbol: "rectangle.3.group", shortcut: $0.shortcut)
        }
        items.append((id: "general", name: "General", symbol: "slider.horizontal.3", shortcut: nil))
        return items.filter { item in
            search.isEmpty || item.name.localizedCaseInsensitiveContains(search)
                || (draft.commands.first { $0.id == item.id }?.alias.localizedCaseInsensitiveContains(search)
                    ?? false)
        }
    }
    private func openSelection() {
        guard entries.contains(where: { $0.id == selection }) else { return }
        editing = true
    }
    var body: some View {
        VStack(spacing: 0) {
            SettingsHeader(
                model: model, filtering: !editing, back: model.back,
                move: moveSelection, submit: { _ in openSelection() })
            if editing {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if selection == "general" {
                            general
                        } else if let index = commandIndex {
                            commandEditor(index)
                        } else if let index = sceneIndex {
                            sceneEditor(index)
                        }
                    }.padding(.horizontal, 28).padding(.vertical, 8).frame(
                        maxWidth: .infinity, alignment: .leading)
                }.scrollIndicators(.hidden)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(entries, id: \.id) { item in
                                Button {
                                    selection = item.id
                                    openSelection()
                                } label: {
                                    HStack(spacing: 13) {
                                        placementIcon(item.id, fallback: item.symbol)
                                        Text(item.name).lineLimit(1)
                                        Spacer()
                                        if let shortcut = item.shortcut {
                                            Text(WMRecorderButton.label(shortcut)).font(.system(size: 14))
                                                .foregroundStyle(.secondary)
                                        }
                                        Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(
                                            .secondary)
                                    }.frame(height: 40).padding(.horizontal, 14)
                                        .background(
                                            .primary.opacity(selection == item.id ? 0.065 : 0),
                                            in: RoundedRectangle(cornerRadius: 11)
                                        )
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain).id(item.id)
                                    .onHover { if $0 { selection = item.id } }
                            }
                            if entries.isEmpty {
                                Text("No matching settings").foregroundStyle(.secondary).padding()
                            }
                        }.padding(.horizontal, 14).padding(.bottom, 8)
                    }.scrollIndicators(.hidden)
                        .onAppear { proxy.scrollTo(selection) }
                        .onChange(of: selection) { _, id in proxy.scrollTo(id) }
                }
            }
            if !message.isEmpty { Text(message).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
            HStack(spacing: 18) {
                Text("esc   Back")
                Spacer()
                if changed {
                    Button("Revert") {
                        editing = false
                        draft = manager.configuration
                        selection = entries.first?.id ?? ""
                        message = ""
                    }
                    Button("Save   ⌘ S") { save() }.keyboardShortcut("s")
                } else if !editing {
                    Text("↑ ↓   Move")
                    Text("↩   Edit")
                }
                Menu {
                    Button("New command") {
                        let command = WMCommand(id: UUID().uuidString, name: "Custom placement")
                        draft.commands.append(command)
                        selection = command.id
                        editing = true
                    }
                    Button("Capture layout") { capture() }.disabled(manager.capturing)
                    Button("General") {
                        selection = "general"
                        editing = true
                    }
                    Button("Import…") { importSettings() }
                    Button("Export…") { exportSettings() }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 26, height: 24)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Window actions")
            }.font(.system(size: 12)).buttonStyle(.plain).foregroundStyle(.secondary)
                .padding(.horizontal, 30).frame(height: 42)
        }.font(.system(size: 15)).tint(ToolStyle.accent(scheme))
            .onChange(of: search) { _, _ in selection = entries.first?.id ?? "" }
            .onChange(of: manager.configuration) { old, value in
                if draft == old { draft = value }
            }
            .onExitCommand(perform: model.back)
    }

    @ViewBuilder private func placementIcon(_ id: String, fallback: String) -> some View {
        if let command = draft.commands.first(where: { $0.id == id }), command.operation == .placement {
            Canvas { context, size in
                let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
                let r = WMGeometry.placement(
                    command.placement, current: CGRect(x: 200, y: 150, width: 720, height: 450),
                    screen: screen, outer: 0, inner: 0)
                let desktop = CGRect(x: 1, y: 3, width: 20, height: 15)
                let path = Path(roundedRect: desktop, cornerRadius: 3)
                context.stroke(path, with: .foreground, lineWidth: 1.3)
                context.clip(to: path)
                let tile = CGRect(
                    x: 1 + 20 * r.minX / screen.width, y: 3 + 15 * r.minY / screen.height,
                    width: 20 * r.width / screen.width, height: 15 * r.height / screen.height)
                context.fill(
                    Path(roundedRect: tile.insetBy(dx: 1.6, dy: 1.6), cornerRadius: 1.5), with: .foreground)
            }.frame(width: 22, height: 21).foregroundStyle(.secondary)
        } else {
            Image(systemName: fallback).font(.system(size: 16)).frame(width: 22).foregroundStyle(.secondary)
        }
    }
    private func moveSelection(_ offset: Int) {
        guard !entries.isEmpty else { return }
        let index = entries.firstIndex { $0.id == selection } ?? 0
        selection = entries[(index + offset + entries.count) % entries.count].id
    }
    private func commandEditor(_ index: Int) -> some View {
        let binding = $state.draft.commands[index]
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 24) {
                if draft.commands[index].operation == .placement {
                    WMPlacementPreview(placement: draft.commands[index].placement, config: draft).frame(width: 178)
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TextField("Command name", text: binding.name).textFieldStyle(.plain).font(
                            .system(size: 19, weight: .semibold))
                        Toggle("Enabled", isOn: binding.enabled).toggleStyle(PanelToggle())
                    }
                    HStack {
                        TextField("Filter alias", text: binding.alias).textFieldStyle(PanelField())
                        WMShortcutRecorder(shortcut: binding.shortcut).frame(width: 140, height: 32)
                    }
                }
            }
            if draft.commands[index].operation == .placement {
                WMPlacementEditor(placement: binding.placement)
            }
            HStack {
                Button("Try placement") { manager.execute(command: draft.commands[index]) }.help(
                    "Apply to the last active app window")
                Button("Duplicate") {
                    var command = draft.commands[index]
                    command.id = UUID().uuidString
                    command.name += " Copy"
                    command.builtIn = false
                    command.shortcut = nil
                    draft.commands.append(command)
                    selection = command.id
                }
                Spacer()
                if draft.commands[index].builtIn {
                    Button("Reset command") {
                        if let original = WMCommand.defaults.first(where: { $0.id == selection }) {
                            draft.commands[index] = original
                        }
                    }
                } else {
                    Button("Delete", role: .destructive) {
                        draft.commands.remove(at: index)
                        selection = "general"
                    }
                }
            }.buttonStyle(ToolButton()).controlSize(.small)
        }
    }
    private var general: some View {
        VStack(alignment: .leading, spacing: 16) {
            Toggle("Global shortcuts", isOn: $state.draft.enabled)
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 14) {
                GridRow {
                    Text("Desktop edge gap")
                    numeric($state.draft.outerGap)
                    Text("points").foregroundStyle(.secondary)
                }
                GridRow {
                    Text("Gap between tiles")
                    numeric($state.draft.innerGap)
                    Text("points").foregroundStyle(.secondary)
                }
                GridRow {
                    Text("Grow / shrink step")
                    numeric($state.draft.resizeStep)
                    Text("points").foregroundStyle(.secondary)
                }
            }.font(SwitcharooTypography.ui(size: 12))
            Toggle("Cycle halves: ½ → ⅔ → ⅓", isOn: $state.draft.cycleHalves)
            Toggle("Repeat half to move displays", isOn: $state.draft.repeatedHalfMovesDisplay)
            HStack {
                Text("Shortcut status").font(SwitcharooTypography.ui(size: 14, weight: .medium))
                Spacer()
                Button("Retry Shortcuts") { manager.retryShortcuts() }
            }
            if manager.issues.isEmpty {
                Label(
                    manager.configuration.enabled ? "Shortcuts active" : "Shortcuts paused",
                    systemImage: "checkmark.circle"
                ).font(SwitcharooTypography.ui(size: 12)).foregroundStyle(.secondary)
            } else {
                ForEach(manager.issues, id: \.self) {
                    Text($0).font(SwitcharooTypography.ui(size: 11)).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button("Export…") { exportSettings() }
                Button("Import…") { importSettings() }
                Button("Show settings file") {
                    NSWorkspace.shared.selectFile(WindowManager.settingsURL.path, inFileViewerRootedAtPath: "")
                }
            }
        }.toggleStyle(PanelToggle()).buttonStyle(ToolButton())
    }
    private func sceneEditor(_ index: Int) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            TextField("Layout name", text: $state.draft.scenes[index].name).textFieldStyle(PanelField())
            WMShortcutRecorder(shortcut: $state.draft.scenes[index].shortcut).frame(height: 28)
            ForEach(Array(draft.scenes[index].windows.enumerated()), id: \.element.id) { offset, item in
                DisclosureGroup {
                    WMPlacementEditor(placement: $state.draft.scenes[index].windows[offset].placement).padding(
                        .top, 12)
                    Button("Remove window", role: .destructive) { draft.scenes[index].windows.remove(at: offset) }
                        .padding(.top, 8)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.appName).font(SwitcharooTypography.ui(size: 13, weight: .medium))
                        Text(item.title.isEmpty ? "Window \(item.ordinal+1)" : item.title).font(
                            SwitcharooTypography.ui(size: 11)
                        ).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            HStack {
                Button("Restore layout") { manager.restore(draft.scenes[index]) }
                Spacer()
                Button("Delete layout", role: .destructive) {
                    draft.scenes.remove(at: index)
                    selection = "general"
                }
            }
        }
    }
    private func numeric(_ value: Binding<Double>) -> some View {
        TextField("0", value: value, format: .number).textFieldStyle(PanelField()).frame(width: 70)
    }
    private func save() {
        do {
            try manager.save(draft)
            draft = manager.configuration
            message = manager.issues.isEmpty ? "Settings saved" : "Saved · Shortcut conflicts"
            error = false
        } catch {
            message = error.localizedDescription
            self.error = true
        }
    }
    private func capture() {
        manager.captureLayout { scene in
            if let scene {
                draft.scenes.append(scene)
                selection = "scene:\(scene.id.uuidString)"
                editing = true
            } else {
                message = "No app windows could be captured."
                error = true
            }
        }
    }
    private func exportSettings() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "switcharoo-window-management.json"
        panel.allowedContentTypes = [.json]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try WindowManager.encode(draft.validated()).write(to: url, options: .atomic)
                message = "Settings exported"
                error = false
            } catch {
                message = error.localizedDescription
                self.error = true
            }
        }
    }
    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let data = try Data(contentsOf: url)
                guard data.count <= 2_000_000 else {
                    throw WMValidationError(message: "Settings file is too large.")
                }
                draft = try JSONDecoder().decode(WMConfiguration.self, from: data).validated()
                selection = "general"
                editing = true
                message = "Imported · Unsaved"
                error = false
            } catch {
                message = error.localizedDescription
                self.error = true
            }
        }
    }
}

struct WMPlacementEditor: View {
    @Binding var placement: WMPlacement
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 26) {
                dimension("Width", value: $placement.width)
                dimension("Height", value: $placement.height)
            }
            HStack(spacing: 26) {
                offset("Offset X", value: $placement.offsetX)
                offset("Offset Y", value: $placement.offsetY)
            }
            HStack(spacing: 26) {
                HStack {
                    Text("Anchor")
                    Spacer()
                    Picker("Anchor", selection: $placement.anchor) {
                        ForEach(WMAnchor.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden().frame(width: 164)
                }
                HStack {
                    Text("Display")
                    Spacer()
                    Picker("Display", selection: $placement.display) {
                        ForEach(WMDisplay.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden().frame(width: 164).onChange(of: placement.display) {
                        placement.displayID = nil
                    }
                }
            }
            if let id = placement.displayID {
                HStack {
                    Text(WindowManager.screens().first(where: { $0.id == id })?.name ?? "Disconnected")
                        .foregroundStyle(.secondary)
                    Button("Use display rule") { placement.displayID = nil }.buttonStyle(ToolButton())
                }
            }
            Toggle("Apply window gaps", isOn: $placement.useGaps).toggleStyle(PanelToggle())
        }.font(.system(size: 13))
    }
    private func dimension(_ name: String, value: Binding<WMMeasure?>) -> some View {
        HStack {
            Text(name)
            Spacer()
            if let binding = Binding(value) { amount(name, binding) }
            Picker(
                name + " unit",
                selection: Binding(
                    get: { value.wrappedValue?.unit },
                    set: { unit in
                        value.wrappedValue = unit.map {
                            WMMeasure(value: value.wrappedValue?.value ?? 50, unit: $0)
                        }
                    })
            ) {
                Text("Keep").tag(WMUnit?.none)
                Text("%").tag(WMUnit.percent as WMUnit?)
                Text("Points").tag(WMUnit.points as WMUnit?)
            }.labelsHidden().frame(width: 86)
        }.frame(maxWidth: .infinity)
    }
    private func offset(_ name: String, value: Binding<WMMeasure>) -> some View {
        HStack {
            Text(name)
            Spacer()
            amount(name, value)
            Picker(name + " unit", selection: value.unit) {
                Text("Points").tag(WMUnit.points)
                Text("%").tag(WMUnit.percent)
            }.labelsHidden().frame(width: 86)
        }.frame(maxWidth: .infinity)
    }
    private func amount(_ name: String, _ value: Binding<WMMeasure>) -> some View {
        TextField(name, value: value.value, format: .number).textFieldStyle(PanelField())
            .monospacedDigit().multilineTextAlignment(.trailing).frame(width: 74)
    }
}

struct WMPlacementPreview: View {
    let placement: WMPlacement
    let config: WMConfiguration
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Canvas { context, size in
            let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
            let available = CGSize(width: max(1, size.width - 32), height: max(1, size.height - 20))
            let scale = min(available.width / screen.width, available.height / screen.height)
            let origin = CGPoint(
                x: (size.width - screen.width * scale) / 2, y: (size.height - screen.height * scale) / 2)
            let desktop = CGRect(
                origin: origin, size: .init(width: screen.width * scale, height: screen.height * scale))
            context.fill(Path(roundedRect: desktop, cornerRadius: 8), with: .color(.primary.opacity(0.045)))
            context.stroke(
                Path(roundedRect: desktop, cornerRadius: 8), with: .color(.primary.opacity(0.13)), lineWidth: 1)
            let r = WMGeometry.placement(
                placement, current: .init(x: 100, y: 100, width: 700, height: 500), screen: screen,
                outer: config.outerGap, inner: config.innerGap)
            guard r.minX.isFinite, r.minY.isFinite, r.width.isFinite, r.height.isFinite else { return }
            let window = CGRect(
                x: origin.x + r.minX * scale, y: origin.y + r.minY * scale, width: r.width * scale,
                height: r.height * scale
            ).insetBy(dx: 1, dy: 1)
            let sky = ToolStyle.accent(scheme)
            context.fill(Path(roundedRect: window, cornerRadius: 5), with: .color(sky.opacity(0.22)))
            context.stroke(
                Path(roundedRect: window, cornerRadius: 5), with: .color(sky.opacity(0.85)), lineWidth: 1)
        }.frame(height: 100).accessibilityLabel("Window placement preview")
    }
}

struct WMShortcutRecorder: NSViewRepresentable {
    @Binding var shortcut: WMShortcut?
    var autoStart = false
    var completion: (() -> Void)? = nil
    func makeNSView(context: Context) -> WMRecorderButton {
        let button = WMRecorderButton()
        if autoStart {
            button.completion = completion
            DispatchQueue.main.async { [weak button] in button?.beginRecording() }
        }
        button.isBordered = false
        button.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        button.focusRingType = .none
        button.changed = { shortcut = $0 }
        return button
    }
    func updateNSView(_ button: WMRecorderButton, context: Context) {
        button.changed = { shortcut = $0 }
        button.shortcut = shortcut
        if !button.recording { button.title = WMRecorderButton.label(shortcut) }
    }
    static func dismantleNSView(_ button: WMRecorderButton, coordinator: ()) { button.finish() }
}
final class WMRecorderButton: NSButton {
    var shortcut: WMShortcut?
    var changed: ((WMShortcut?) -> Void)?
    var recording = false
    var completion: (() -> Void)?
    private var resignObserver: NSObjectProtocol?
    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(recording ? 0.14 : 0.055).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 7, yRadius: 7).fill()
        super.draw(dirtyRect)
    }
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) { beginRecording() }
    func beginRecording() {
        if recording {
            finish()
            return
        }
        guard window?.makeFirstResponder(self) == true else { return }
        recording = true
        AppShortcuts.shared.beginRecording()
        title = "Press shortcut…"
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in self?.finish() }
    }
    override func resignFirstResponder() -> Bool {
        finish()
        return super.resignFirstResponder()
    }
    func finish() {
        guard recording else { return }
        recording = false
        if let observer = resignObserver {
            NotificationCenter.default.removeObserver(observer)
            resignObserver = nil
        }
        title = Self.label(shortcut)
        AppShortcuts.shared.endRecording()
        if let completion { DispatchQueue.main.async(execute: completion) }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if recording {
            keyDown(with: event)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) {
        guard recording else {
            super.keyDown(with: event)
            return
        }
        if event.keyCode == 53 {
            finish()
            return
        }
        if event.keyCode == 51 && event.modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty {
            shortcut = nil
            finish()
            changed?(nil)
            return
        }
        let flags = event.modifierFlags
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        guard modifiers & UInt32(cmdKey | optionKey | controlKey) != 0 else {
            title = "Include ⌘, ⌥, or ⌃"
            return
        }
        shortcut = .init(keyCode: UInt32(event.keyCode), modifiers: modifiers)
        finish()
        changed?(shortcut)
    }
    static func label(_ s: WMShortcut?) -> String {
        guard let s else { return "Record shortcut…" }
        let flags =
            (s.modifiers & 4096 != 0 ? "⌃" : "") + (s.modifiers & 2048 != 0 ? "⌥" : "")
            + (s.modifiers & 512 != 0 ? "⇧" : "") + (s.modifiers & 256 != 0 ? "⌘" : "")
        let names: [UInt32: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q",
            13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5",
            24: "=", 25: "9", 26: "7", 27: "−", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I",
            35: "P", 36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N",
            46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫", 53: "Esc", 76: "⌤", 123: "←", 124: "→",
            125: "↓", 126: "↑",
        ]
        return flags + (names[s.keyCode] ?? "Key \(s.keyCode)")
    }
}
final class WMPreferencesController {
    static let shared = WMPreferencesController()
    func snapshot(to url: URL, dark: Bool) {
        let model = LauncherModel()
        model.navigate(.settings)
        model.openSection("Window Management")
        let view = NSHostingView(rootView: WMPreferencesView(manager: .shared, model: model))
        let panel = NSPanel(
            contentRect: .init(x: 0, y: 0, width: 600, height: model.settingsHeight),
            styleMask: .borderless, backing: .buffered, defer: false)
        panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        panel.contentView = view
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            view.layoutSubtreeIfNeeded()
            guard !panel.isVisible, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}
