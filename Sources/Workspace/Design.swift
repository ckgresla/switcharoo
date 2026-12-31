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
                    .animation(reduced ? nil : .easeOut(duration: 0.13), value: configuration.isOn)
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
