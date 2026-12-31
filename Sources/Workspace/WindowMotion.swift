import AppKit
import QuartzCore
import CoreImage

// One interruptible presentation per window. Animating the backing layer
// leaves the saved position, hit targets and focused field untouched.
final class WindowMotion {
    private static var association: UInt8 = 0
    static func driver(for window: NSWindow) -> WindowMotion {
        if let driver = objc_getAssociatedObject(window, &association) as? WindowMotion { return driver }
        let driver = WindowMotion()
        objc_setAssociatedObject(window, &association, driver, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return driver
    }
    private var tick: Timer?
    private var previousMouseSetting: Bool?
    private weak var animatedLayer: CALayer?
    private var oldFilters: [Any]?
    private var blurring = false
    private(set) var closing = false
    private func clearLayer() {
        if let layer = animatedLayer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.removeAnimation(forKey: "switcharoo.presentation")
            if blurring { layer.filters = oldFilters }
            CATransaction.commit()
        }
        blurring = false
        oldFilters = nil
        animatedLayer = nil
    }
    func cancel(_ window: NSWindow) {
        tick?.invalidate()
        tick = nil
        clearLayer()
        if let previousMouseSetting { window.ignoresMouseEvents = previousMouseSetting }
        previousMouseSetting = nil
        window.alphaValue = 1
        closing = false
    }
    private func effect(_ view: NSView, style: PanelMotion, entering: Bool, duration: Double) {
        guard style != .fade && style != .instant else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        animatedLayer = layer
        let anim: CABasicAnimation
        if style == .haze, let filter = CIFilter(name: "CIGaussianBlur") {
            filter.name = "switcharooHaze"
            filter.setValue(0, forKey: kCIInputRadiusKey)
            oldFilters = layer.filters
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.filters = (oldFilters ?? []) + [filter]
            CATransaction.commit()
            blurring = true
            anim = CABasicAnimation(keyPath: "filters.switcharooHaze.inputRadius")
            anim.fromValue = entering ? style.blurRadius : 0
            anim.toValue = entering ? 0 : style.blurRadius
        } else {
            let scale = style.initialScale
            let x = layer.bounds.width * (0.5 - layer.anchorPoint.x) * (1 - scale)
            let y = style == .glide ? (view.isFlipped ? style.travel : -style.travel)
                : layer.bounds.height * (0.5 - layer.anchorPoint.y) * (1 - scale)
            let offset = CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), scale, scale, 1)
            anim = CABasicAnimation(keyPath: "transform")
            anim.fromValue = NSValue(caTransform3D: entering ? offset : CATransform3DIdentity)
            anim.toValue = NSValue(caTransform3D: entering ? CATransform3DIdentity : offset)
        }
        anim.timingFunction = CAMediaTimingFunction(name: entering ? .easeOut : .easeIn)
        anim.duration = duration
        anim.fillMode = .forwards
        anim.isRemovedOnCompletion = false
        layer.add(anim, forKey: "switcharoo.presentation")
    }
    func run(_ window: NSWindow, entering: Bool, style: PanelMotion, completion: @escaping () -> Void = {}) {
        let startAlpha = tick != nil ? window.alphaValue : (entering ? 0 : 1)
        cancel(window)
        window.animationBehavior = .none
        guard style != .instant, entering || startAlpha > 0.04 else {
            completion()
            return
        }
        closing = !entering
        if closing {
            previousMouseSetting = window.ignoresMouseEvents
            window.ignoresMouseEvents = true
        }
        let seconds = entering ? style.duration : style.exitDuration
        window.alphaValue = startAlpha
        if let content = window.contentView { effect(content, style: style, entering: entering, duration: seconds) }
        let start = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1 / 90, repeats: true) { [weak self, weak window] timer in
            guard let self, let window else { timer.invalidate(); return }
            let t = (CACurrentMediaTime() - start) / seconds
            if t >= 1 {
                if !entering { window.alphaValue = 0 }
                completion()
                self.cancel(window)
            } else {
                window.alphaValue = startAlpha + ((entering ? 1 : 0) - startAlpha) * style.progress(t)
            }
        }
        tick = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}

extension NSWindow {
    var presentation: WindowMotion { WindowMotion.driver(for: self) }
    var presented: Bool { isVisible && !presentation.closing }
    func revealWindow(key: Bool = false, style: PanelMotion = .current) {
        if !presented { presentation.run(self, entering: true, style: style) }
        if key { makeKeyAndOrderFront(nil) } else { orderFrontRegardless() }
    }
    func dismissWindow(style: PanelMotion = .current, after: @escaping () -> Void = {}) {
        guard presented else { return }
        presentation.run(self, entering: false, style: style) { [weak self] in
            self?.orderOut(nil)
            after()
        }
    }
}
