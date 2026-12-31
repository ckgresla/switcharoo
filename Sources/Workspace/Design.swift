import SwiftUI

/// Header, field treatment, and keyboard navigation are shared by all routes.
/// A flexible drag region is kept separate from the interactive controls.
struct PanelHeader<Content: View>: View {
    let title: String
    let back: () -> Void
    let trailing: Content
    init(_ title: String, back: @escaping () -> Void, @ViewBuilder trailing: () -> Content) {
        self.title = title
        self.back = back
        self.trailing = trailing()
    }
    var body: some View {
        HStack(spacing: 10) {
            Button(action: back) {
                Image(systemName: "chevron.left").font(.system(size: 14, weight: .medium)).frame(
                    width: 28, height: 30)
            }.buttonStyle(LauncherHoverStyle()).help("Back · Esc").accessibilityLabel("Back")
            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            LauncherDragArea().frame(minWidth: 12, maxWidth: .infinity, maxHeight: .infinity)
            trailing
        }.padding(.horizontal, 18).frame(height: 52)
    }
}

struct PanelField: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain).padding(.horizontal, 10).frame(height: 32)
            .background(.primary.opacity(0.047), in: RoundedRectangle(cornerRadius: 9))
    }
}

struct PanelToggle: ToggleStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 10) {
                configuration.label
                Capsule().fill(configuration.isOn ? Color.primary : Color.primary.opacity(0.16))
                    .frame(width: 34, height: 20)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(configuration.isOn && scheme == .dark ? Color.black : .white)
                            .frame(width: 16, height: 16).padding(2)
                            .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
                    }
                    .animation(reduced ? nil : PanelMotion.current.feedback, value: configuration.isOn)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}

/// Render each small app icon into a grayscale surface once, including its alpha.
enum MonochromeIcon {
    private static let cache: NSCache<NSImage, NSImage> = {
        let cache = NSCache<NSImage, NSImage>()
        cache.countLimit = 256
        return cache
    }()
    static func render(_ source: NSImage) -> NSImage {
        if let cached = cache.object(forKey: source) { return cached }
        guard
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 48, pixelsHigh: 48,
                bitsPerSample: 8, samplesPerPixel: 2, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceWhite,
                bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: rep)
        else { return source }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        source.draw(in: NSRect(x: 0, y: 0, width: 48, height: 48))
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: CGSize(width: 24, height: 24))
        rep.size = image.size
        image.addRepresentation(rep)
        cache.setObject(image, forKey: source)
        return image
    }
}

extension PanelMotion {
    static var current: Self {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? .instant : Workspace.shared.config.motion ?? .smooth
    }
    var feedback: Animation? { self == .instant ? nil : .easeOut(duration: min(0.12, duration)) }
    var animation: Animation? {
        guard self != .instant else { return nil }
        return self == .glide ? .easeOut(duration: duration) : .easeInOut(duration: duration)
    }
    var transition: AnyTransition {
        switch self {
        case .instant: return .identity
        case .fade: return .opacity
        case .smooth: return .opacity.combined(with: .scale(scale: 0.985, anchor: .top))
        case .glide:
            return .opacity.combined(with: .asymmetric(insertion: .offset(y: 12), removal: .offset(y: -6)))
        case .haze: return .modifier(active: SoftFocus(amount: 1), identity: SoftFocus(amount: 0))
        }
    }
}
private struct SoftFocus: ViewModifier, Animatable {
    var amount: Double
    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }
    func body(content: Content) -> some View {
        content.blur(radius: amount * 3).opacity(1 - amount)
    }
}

struct QuietIcon: View {
    let name: String
    let title: String
    var prominent = false
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 15, weight: .medium))
                .frame(width: 34, height: 34)
                .foregroundStyle(prominent ? ToolStyle.background(scheme) : .primary)
                .background(prominent ? ToolStyle.accent(scheme) : Color.primary.opacity(0.055), in: Circle())
        }.buttonStyle(LauncherHoverStyle(radius: 17)).help(title).accessibilityLabel(title)
    }
}

/// One grip for the floating bar and one track in Settings. Both share the live radius.
struct RadiusTrack: View {
    @ObservedObject private var workspace = Workspace.shared
    @State private var origin: Double?
    var grip = false
    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width - 16)
            let fraction = workspace.currentRadius / 36
            ZStack(alignment: .leading) {
                if grip {
                    Path { path in
                        path.move(to: CGPoint(x: 5, y: 23))
                        path.addQuadCurve(to: CGPoint(x: 23, y: 5), control: CGPoint(x: 23, y: 23))
                    }.stroke(.primary.opacity(0.38), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    Circle().fill(.primary).frame(width: 7, height: 7).offset(
                        x: 16 - 5 * fraction, y: 6 - 5 * fraction)
                } else {
                    Capsule().fill(.primary.opacity(0.12)).frame(height: 4)
                    Capsule().fill(.primary).frame(width: 8 + width * fraction, height: 4)
                    Circle().fill(.primary).frame(width: 14, height: 14).offset(x: width * fraction)
                }
            }.frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local).onChanged { drag in
                        if origin == nil { origin = workspace.currentRadius }
                        let value =
                            grip
                            ? (origin ?? 0) - (drag.translation.width + drag.translation.height) / 2
                            : (drag.location.x - 8) * 36 / width
                        let radius = WorkspaceConfiguration.roundedRadius(value)
                        if radius != workspace.previewRadius {
                            withAnimation(PanelMotion.current.feedback) { workspace.previewRadius = radius }
                        }
                    }.onEnded { _ in
                        workspace.setRadius(workspace.currentRadius)
                        origin = nil
                    })
        }.frame(width: grip ? 28 : 135, height: 28)
            .onDisappear { if origin != nil { workspace.previewRadius = nil } }
            .accessibilityElement().accessibilityLabel("Corner radius")
            .accessibilityValue("\(Int(workspace.currentRadius)) points")
            .accessibilityAdjustableAction { direction in
                workspace.setRadius(workspace.currentRadius + (direction == .increment ? 1 : -1))
            }
            .help(grip ? "Drag diagonally to adjust corners" : "Drag to adjust corners")
    }
}
