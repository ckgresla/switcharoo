import SwiftUI

/// The launcher itself remains at the saved screen position. The whole leading region is a drag target.
struct LayoutEditor: View {
    @ObservedObject var model: LauncherModel
    @ObservedObject private var workspace = Workspace.shared
    @State private var dragHover = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 15) {
                Image(systemName: "circle.grid.2x2")
                    .font(.system(size: 18)).foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .background(.primary.opacity(dragHover ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 9))
                Text(workspace.previewRadius == nil ? "Layout" : "\(Int(workspace.currentRadius)) pt")
                    .font(.system(size: 18, weight: .medium)).monospacedDigit()
                Spacer()
            }.frame(maxHeight: .infinity).overlay(LauncherDragArea()).onHover { dragHover = $0 }.help("Drag the bar to place it")
            Button {
                model.addingWidget.toggle()
            } label: {
                Label("Add widget", systemImage: "plus").font(.system(size: 14, weight: .medium))
            }.buttonStyle(LauncherHoverStyle(horizontal: 8, vertical: 8)).keyboardShortcut("n")
                .popover(isPresented: $model.addingWidget, arrowEdge: model.expandsUpward ? .top : .bottom) {
                    WidgetComposer { model.addingWidget = false }
                }
            Button { model.navigate(.search) } label: {
                Text("Done").font(.system(size: 14, weight: .medium))
                    .foregroundStyle(ToolStyle.background(scheme))
                    .padding(.horizontal, 17).frame(height: 35)
                    .background(ToolStyle.accent(scheme), in: Capsule()).contentShape(Capsule())
            }.buttonStyle(.plain).keyboardShortcut(.return, modifiers: [])
        }.padding(.leading, 18).padding(.trailing, 46).frame(height: LauncherPlacement.barSize.height)
            .overlay(alignment: .bottomTrailing) {
                RadiusTrack(grip: true).padding(.trailing, 9).padding(.bottom, 9)
            }
    }
}

struct WidgetComposer: View {
    @ObservedObject private var workspace = Workspace.shared
    @State private var kind = WidgetKind.clock
    @State private var zone =
        CommandLine.arguments.contains("--readme-preview") ? "Europe/London" : ClockWidget.systemZone
    @State private var label = ""
    @State private var background = true
    @State private var always = false
    @State private var style = WidgetStyle.standard
    private var sample: ClockWidget {
        let city = zone == ClockWidget.systemZone ? "Local" : String(zone.split(separator: "/").last ?? "").replacingOccurrences(of: "_", with: " ")
        return ClockWidget(zone: zone, label: label.isEmpty ? city : label, kind: kind, background: background, style: style)
    }
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 1) {
                ForEach(WidgetKind.allCases, id: \.self) { item in
                    Button {
                        kind = item
                        label = ""
                    } label: {
                        Text(item.rawValue.capitalized).font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.88)
                            .frame(maxWidth: .infinity).frame(height: 32)
                            .background(.primary.opacity(item == kind ? 0.09 : 0), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            ClockFace(clock: sample, music: .example)
                .id(style).transition(PanelMotion.current.transition)
                .frame(maxWidth: .infinity).frame(height: 140)
                .background(background ? Color.primary.opacity(0.045) : Color(white: 0.22), in: RoundedRectangle(cornerRadius: 17))
                .animation(PanelMotion.current.animation, value: style)
            Picker("Style", selection: $style) {
                ForEach(WidgetStyle.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }.labelsHidden().pickerStyle(.segmented)
            if kind == .clock {
                Picker("Time zone", selection: $zone) {
                    Text("Follow system time zone").tag(ClockWidget.systemZone)
                    Divider()
                    ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { id in
                        Text(id.replacingOccurrences(of: "_", with: " ")).tag(id)
                    }
                }.labelsHidden().frame(maxWidth: .infinity)
            }
            if kind == .clock {
                TextField("Label (optional)", text: $label).textFieldStyle(
                    PanelField())
            }
            Toggle(isOn: $background) {
                Text("Background")
                Spacer()
            }
            Toggle(isOn: $always) {
                Text("Always show")
                Spacer()
            }
            if !workspace.issue.isEmpty { Text(workspace.issue).font(.caption) }
            HStack {
                Button("Cancel", action: close).buttonStyle(.plain).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Add widget") {
                    let panel = LauncherController.shared.panel
                    let screen = panel?.screen ?? NSScreen.main
                    if workspace.addWidget(
                        kind, label: label, zone: kind == .clock ? zone : ClockWidget.systemZone,
                        display: screen.map(Desktop.displayID) ?? 0, background: background, always: always, style: style,
                        area: screen?.visibleFrame, avoiding: panel?.frame)
                    {
                        close()
                    }
                }.buttonStyle(ToolButton(prominent: true)).keyboardShortcut(.defaultAction)
                    .disabled(label.count > 36)
            }
        }.padding(20).frame(width: 316).toggleStyle(PanelToggle()).font(.system(size: 14))
    }
}
