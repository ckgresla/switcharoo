import AppKit
import ImageIO
import UniformTypeIdentifiers

// Render only the documented panels. No desktop or foreground windows are recorded.
let scenes: [(String, String, String, Double)] = [
    ("compact", "Open Switcharoo", "Launcher shortcut", 1.4),
    ("now", "Check the time", "now", 2.1),
    ("web", "Open a link", "Return", 1.6),
    ("paste", "Paste meeting notes", "⌘ V", 1.6),
    ("reader", "Read without saving", "Return", 2.6),
    ("settings", "Open Settings", "⌘ ,", 2.1),
    ("filter", "Find a setting", "voice", 1.2),
    ("voice-settings", "Choose a local model", "Return", 2.0),
    ("voice", "Dictate on this Mac", "⇧ ⌘ D", 1.6),
    ("transcript", "Review before inserting", "Stop", 2.2),
    ("snippets", "Build a reusable prompt", "Snippets", 1.8),
    ("combined", "Append a writing style", "+", 2.0),
    ("launcher", "Find an app", "Finder", 1.4),
    ("calculator", "Convert a transfer rate", "Return to copy", 2.0),
    ("dark", "Switch appearance", "Dark", 2.0),
    ("now-dark", "Check the time", "now", 1.8),
    ("timers", "Run independent timers", "Timers", 2.0),
]
let url = URL(fileURLWithPath: "assets/switcharoo-demo.gif")
let gif = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, scenes.count, nil)!
CGImageDestinationSetProperties(
    gif,
    [
        kCGImagePropertyGIFDictionary:
            [kCGImagePropertyGIFLoopCount: 0]
    ] as CFDictionary)
let size = NSSize(width: 820, height: 740)
for (index, scene) in scenes.enumerated() {
    autoreleasepool {
        let (name, title, key, delay) = scene
        let panel = NSImage(contentsOfFile: "/tmp/switcharoo-readme-\(name).png")!
        let dark = name == "dark" || name == "timers" || name.hasSuffix("-dark")
        let ink = NSColor(white: dark ? 0.97 : 0.12, alpha: 1)
        let surface = NSColor(white: dark ? 0.09 : 0.948, alpha: 1)
        let frame = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: frame)
        surface.setFill()
        NSRect(origin: .zero, size: size).fill()
        let panelWidth: CGFloat = ["reader", "snippets", "combined", "timers"].contains(name) ? 700 : 600
        let height = round(panelWidth * panel.size.height / panel.size.width)
        let top = round(430 + height * 0.36)
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 21, weight: .semibold), .foregroundColor: ink,
        ]
        title.draw(at: .init(x: 60, y: top + 23), withAttributes: titleAttributes)
        let shortcut: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: ink,
        ]
        let width = max(36, ceil(key.size(withAttributes: shortcut).width) + 24)
        let cap = NSRect(x: 760 - width, y: top + 20, width: width, height: 30)
        ink.withAlphaComponent(0.065).setFill()
        NSBezierPath(roundedRect: cap, xRadius: 8, yRadius: 8).fill()
        key.draw(
            at: .init(x: cap.midX - key.size(withAttributes: shortcut).width / 2, y: cap.minY + 7),
            withAttributes: shortcut)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = .init(width: 0, height: -8)
        shadow.shadowBlurRadius = 24
        shadow.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.36 : 0.14)
        shadow.set()
        panel.draw(in: .init(x: (size.width - panelWidth) / 2, y: top - height, width: panelWidth, height: height))
        NSGraphicsContext.restoreGraphicsState()
        let track = NSRect(x: 60, y: top - height - 26, width: 700, height: 3)
        ink.withAlphaComponent(0.09).setFill()
        NSBezierPath(roundedRect: track, xRadius: 2, yRadius: 2).fill()
        ink.withAlphaComponent(0.6)
            .setFill()
        NSBezierPath(
            roundedRect: .init(
                x: 60, y: track.minY, width: 700 * CGFloat(index + 1) / CGFloat(scenes.count), height: 3),
            xRadius: 2, yRadius: 2
        ).fill()
        NSGraphicsContext.restoreGraphicsState()
        CGImageDestinationAddImage(
            gif, frame.cgImage!,
            [
                kCGImagePropertyGIFDictionary:
                    [kCGImagePropertyGIFDelayTime: delay]
            ] as CFDictionary)
    }
}
precondition(CGImageDestinationFinalize(gif))
