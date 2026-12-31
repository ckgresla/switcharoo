import SwiftUI

/// A top-down miniature of the same visible frame used by AppKit.
struct LayoutEditor: View {
    @ObservedObject private var workspace = Workspace.shared
    @State private var display: UInt32?
    @State private var kind = WidgetKind.clock
    @State private var label = ""
    @State private var zone =
        CommandLine.arguments.contains("--readme-preview") ? "Europe/London" : TimeZone.current.identifier
    @State private var dragging: String?
    @State private var delta = CGSize.zero
    @Environment(\.colorScheme) private var scheme
    private var config: WorkspaceConfiguration { workspace.config }
    private var screen: NSScreen? {
        NSScreen.screens.first { Desktop.displayID($0) == (display ?? config.position?.displayID) }
            ?? NSScreen.main
    }
    private func visible(_ item: ClockWidget, on screen: NSScreen) -> Bool {
        let saved = NSScreen.screens.first { Desktop.displayID($0) == item.display }
        return (saved ?? NSScreen.main) == screen
    }
    var body: some View {
        ScrollView {
            if let screen {
                VStack(spacing: 14) {
                    HStack {
                        Text("Drag to arrange").foregroundStyle(.secondary)
                        Spacer()
                        if NSScreen.screens.count > 1 {
                            Picker(
                                "Display",
                                selection: Binding(get: { Desktop.displayID(screen) }, set: { display = $0 })
                            ) {
                                ForEach(NSScreen.screens, id: \.self) { item in
                                    Text(item.localizedName).tag(Desktop.displayID(item))
                                }
                            }.labelsHidden().fixedSize()
                        }
                        Button("Center bar") {
                            let area = screen.visibleFrame
                            let size = LauncherPlacement.barSize
                            LauncherController.shared.savePosition(
                                CGRect(
                                    x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                                    width: size.width, height: size.height), screen: screen)
                        }.buttonStyle(LauncherHoverStyle(horizontal: 8, vertical: 5))
                    }
                    GeometryReader { proxy in
                        let area = screen.visibleFrame
                        let scale = min(proxy.size.width / area.width, proxy.size.height / area.height)
                        ZStack(alignment: .topLeading) {
                            RoundedRectangle(cornerRadius: 13).fill(Color(white: scheme == .dark ? 0.27 : 0.48))
                            let bar =
                                config.position?.frame(size: LauncherPlacement.barSize, on: area)
                                ?? LauncherPlacement.initialBar(on: area)
                            tile(bar, screen: screen, scale: scale, item: nil)
                            ForEach(config.clocks.filter { visible($0, on: screen) }) { widget in
                                tile(widget.frame(in: area), screen: screen, scale: scale, item: widget)
                            }
                        }.frame(width: area.width * scale, height: area.height * scale)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }.frame(height: 222)
                    HStack(spacing: 8) {
                        Picker("Widget", selection: $kind) {
                            ForEach(WidgetKind.allCases, id: \.self) { k in Text(k.rawValue.capitalized).tag(k) }
                        }.labelsHidden().frame(width: 95)
                        if kind == .clock {
                            Picker("Time zone", selection: $zone) {
                                ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { id in
                                    Text(id.replacingOccurrences(of: "_", with: " ")).tag(id)
                                }
                            }.labelsHidden().frame(maxWidth: 220)
                        }
                        if kind != .date {
                            TextField(kind == .clock ? "Label" : "Short note", text: $label).textFieldStyle(
                                PanelField())
                        }
                        Spacer(minLength: 0)
                        Button("Add") {
                            if workspace.addWidget(
                                kind, label: kind == .date ? "" : label,
                                zone: kind == .clock ? zone : TimeZone.current.identifier,
                                display: Desktop.displayID(screen))
                            {
                                label = ""
                            }
                        }.buttonStyle(ToolButton(prominent: true)).disabled(
                            config.clocks.count >= 12 || label.count > 36
                                || (kind == .text && label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        )
                    }.controlSize(.small)
                    ForEach(config.clocks.filter { visible($0, on: screen) }) { item in
                        HStack(spacing: 15) {
                            Text(item.label).lineLimit(1)
                            Spacer()
                            Toggle("Background", isOn: flag(item, \.background, defaultValue: true))
                            Toggle("Always show", isOn: flag(item, \.alwaysVisible, defaultValue: false))
                            Button {
                                workspace.edit { $0.clocks.removeAll { $0.id == item.id } }
                            } label: {
                                Image(systemName: "minus.circle")
                            }.buttonStyle(.plain).help("Remove widget")
                        }.frame(height: 30)
                    }
                }.font(.system(size: 13)).toggleStyle(PanelToggle()).padding(22)
            }
        }
    }
    private func flag(_ item: ClockWidget, _ key: WritableKeyPath<ClockWidget, Bool?>, defaultValue: Bool)
        -> Binding<Bool>
    {
        Binding(
            get: { item[keyPath: key] ?? defaultValue },
            set: { value in
                workspace.edit { cfg in
                    if let i = cfg.clocks.firstIndex(where: { $0.id == item.id }) {
                        cfg.clocks[i][keyPath: key] = value
                    }
                }
            })
    }
    private func tile(_ frame: CGRect, screen: NSScreen, scale: CGFloat, item: ClockWidget?) -> some View {
        let area = screen.visibleFrame
        let id = item?.id.uuidString ?? "bar"
        let shifted =
            dragging == id
            ? LauncherPlacement.clamp(frame.offsetBy(dx: delta.width / scale, dy: -delta.height / scale), to: area)
            : frame
        return Group {
            if let item {
                ClockFace(clock: item)
            } else {
                HStack {
                    Image(systemName: "magnifyingglass").font(.system(size: 21))
                    Spacer()
                    Image(systemName: "waveform.circle.fill").font(.system(size: 38))
                }.padding(.horizontal, 20).frame(width: frame.width, height: frame.height)
                    .background(
                        ToolStyle.background(scheme),
                        in: RoundedRectangle(cornerRadius: (config.corners ?? .rounded).radius))
            }
        }.frame(width: frame.width, height: frame.height)
            .scaleEffect(scale).frame(width: frame.width * scale, height: frame.height * scale)
            .contentShape(Rectangle()).shadow(color: .black.opacity(0.12), radius: 3, y: 2)
            .position(x: (shifted.midX - area.minX) * scale, y: (area.maxY - shifted.midY) * scale)
            .zIndex(dragging == id ? 1 : 0)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        dragging = id
                        delta = drag.translation
                    }
                    .onEnded { drag in
                        let saved = LauncherPlacement.clamp(
                            frame.offsetBy(
                                dx: drag.translation.width / scale, dy: -drag.translation.height / scale), to: area
                        )
                        dragging = nil
                        if let item {
                            workspace.edit { cfg in
                                guard let i = cfg.clocks.firstIndex(where: { $0.id == item.id }) else { return }
                                cfg.clocks[i].display = Desktop.displayID(screen)
                                cfg.clocks[i].x = (saved.midX - area.minX) / area.width
                                cfg.clocks[i].y = (saved.midY - area.minY) / area.height
                            }
                        } else {
                            LauncherController.shared.savePosition(saved, screen: screen)
                        }
                    })
    }
}
