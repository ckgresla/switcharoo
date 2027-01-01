import AppKit

/// A single template silhouette so the neck stays joined at every backing scale.
enum ScoutPouch {
    static let empty = make(filled: false)
    static let full = make(filled: true)

    private static func make(filled: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }
            NSColor.black.set()
            let bag = NSBezierPath()
            bag.move(to: p(5.4, 5.3))
            bag.line(to: p(4, 1.5))
            bag.curve(to: p(12, 1.5), controlPoint1: p(7.6, 3), controlPoint2: p(8.5, 0.3))
            bag.line(to: p(10.6, 5.3))
            bag.curve(to: p(14.5, 11.7), controlPoint1: p(12.3, 6.9), controlPoint2: p(14.5, 8.8))
            bag.curve(to: p(8, 16.5), controlPoint1: p(14.5, 15.4), controlPoint2: p(12.5, 16.5))
            bag.curve(to: p(1.5, 11.7), controlPoint1: p(3.5, 16.5), controlPoint2: p(1.5, 15.4))
            bag.curve(to: p(5.4, 5.3), controlPoint1: p(1.5, 8.8), controlPoint2: p(3.7, 6.9))
            bag.close()
            bag.lineJoinStyle = .round
            bag.lineWidth = 1.4
            if filled { bag.fill() }
            bag.stroke()

            let cord = NSBezierPath()
            cord.move(to: p(5.4, 5.3))
            cord.line(to: p(10.6, 5.3))
            cord.curve(to: p(17, 7.2), controlPoint1: p(15.8, 3.2), controlPoint2: p(15.5, 6))
            cord.move(to: p(10.6, 5.3))
            cord.curve(to: p(16.5, 10), controlPoint1: p(15, 6.15), controlPoint2: p(14.6, 9.8))
            cord.lineWidth = 1.28
            cord.lineCapStyle = .round
            cord.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = filled ? "Show all menu bar icons" : "Hide icons to the left"
        return image
    }
}
