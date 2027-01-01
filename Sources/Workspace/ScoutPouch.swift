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
            bag.move(to: p(6.4, 5.3))
            bag.line(to: p(5, 1.5))
            bag.curve(to: p(13, 1.5), controlPoint1: p(8.6, 3), controlPoint2: p(9.5, 0.3))
            bag.line(to: p(11.6, 5.3))
            bag.curve(to: p(15.5, 11.7), controlPoint1: p(13.3, 6.9), controlPoint2: p(15.5, 8.8))
            bag.curve(to: p(9, 16.5), controlPoint1: p(15.5, 15.4), controlPoint2: p(13.5, 16.5))
            bag.curve(to: p(2.5, 11.7), controlPoint1: p(4.5, 16.5), controlPoint2: p(2.5, 15.4))
            bag.curve(to: p(6.4, 5.3), controlPoint1: p(2.5, 8.8), controlPoint2: p(4.7, 6.9))
            bag.close()
            bag.lineJoinStyle = .round
            bag.lineWidth = 1.4
            if filled {
                bag.fill()
            } else {
                bag.move(to: p(6.4, 5.3))
                bag.line(to: p(11.6, 5.3))
            }
            bag.stroke()
            if filled {
                // Leave the edges of the neck intact. The tie shows the bar through the template.
                let tie = NSBezierPath(roundedRect: NSRect(x: 6.85, y: 4.65, width: 4.3, height: 1.3),
                                       xRadius: 0.65, yRadius: 0.65)
                NSGraphicsContext.current?.cgContext.setBlendMode(.clear)
                tie.fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = filled ? "Show all menu bar icons" : "Hide icons to the left"
        return image
    }
}
