import AppKit

/// A noninteractive, content-sized message using the window switcher's chrome.
final class WindowNotice: NSView {
    private let text: NSTextField
    private let icon: NSImageView
    private let radius: CGFloat

    init(_ message: String, maxWidth: CGFloat, radius: CGFloat) {
        self.radius = radius
        text = NSTextField(wrappingLabelWithString: message)
        text.font = .systemFont(ofSize: 13, weight: .medium)
        text.textColor = .labelColor
        text.maximumNumberOfLines = 0
        let limit = max(60, min(360, maxWidth - 58))
        let natural = ceil((message as NSString).size(withAttributes: [.font: text.font!]).width) + 8
        let width = min(limit, natural)
        text.preferredMaxLayoutWidth = width
        let height = natural <= limit ? ceil(text.font!.ascender - text.font!.descender + text.font!.leading) :
            ceil(text.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 1000)).height)
        let size = NSSize(width: width + 58, height: max(42, height + 24))
        icon = NSImageView(frame: NSRect(x: 15, y: (size.height - 18) / 2, width: 18, height: 18))
        icon.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
        icon.contentTintColor = .secondaryLabelColor
        super.init(frame: NSRect(origin: .zero, size: size))
        text.frame = NSRect(x: 41, y: floor((size.height - height) / 2), width: width, height: height)
        addSubview(icon)
        addSubview(text)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let r = min(bounds.height / 2, radius)
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: r, yRadius: r)
        NSColor(white: dark ? 0.137 : 1, alpha: 1).setFill()
        shape.fill()
        NSColor.labelColor.withAlphaComponent(0.09).setStroke()
        shape.stroke()
    }
}
