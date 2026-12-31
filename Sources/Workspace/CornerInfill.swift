import AppKit

/// Use four small transparent panels per display so the rest of the desktop
/// never needs a composited window or a mouse event monitor.
final class CornerInfill {
    private var panels: [NSPanel] = []
    private var frames: [CGRect] = []
    static let radius: CGFloat = 22
    static func corners(_ frame: CGRect) -> [CGRect] {
        [frame.minX, frame.maxX - radius].flatMap { x in
            [frame.minY, frame.maxY - radius].map { y in
                CGRect(x: x, y: y, width: radius, height: radius)
            }
        }
    }
    func update(enabled: Bool) {
        let next = enabled ? NSScreen.screens.map(\.frame) : []
        guard frames != next else { return }
        panels.forEach { $0.orderOut(nil); $0.close() }
        panels.removeAll()
        frames = next
        for screen in frames {
            for box in Self.corners(screen) {
                let panel = InfillPanel(contentRect: box, styleMask: [.borderless, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
                panel.isReleasedWhenClosed = false
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.ignoresMouseEvents = true
                panel.hidesOnDeactivate = false
                panel.hasShadow = false
                panel.animationBehavior = .none
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
                panel.level = .popUpMenu
                panel.contentView = InfillView(frame: .init(origin: .zero, size: box.size))
                panel.contentView?.setBoundsOrigin(CGPoint(x: box.minX - screen.minX, y: box.minY - screen.minY))
                (panel.contentView as? InfillView)?.displaySize = screen.size
                panel.setFrame(box, display: false)
                panel.orderFrontRegardless()
                panels.append(panel)
            }
        }
    }
}

private final class InfillPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class InfillView: NSView {
    var displaySize: CGSize = .zero
    override func draw(_ dirtyRect: NSRect) {
        let radius = CornerInfill.radius
        let mask = NSBezierPath(rect: bounds)
        mask.append(NSBezierPath(roundedRect: .init(origin: .zero, size: displaySize), xRadius: radius, yRadius: radius))
        mask.windingRule = .evenOdd
        NSColor.black.setFill()
        mask.fill()
    }
}
