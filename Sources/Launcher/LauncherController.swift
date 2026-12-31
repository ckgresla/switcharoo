import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { LauncherController.shared.model.back() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let recorder = firstResponder as? WMRecorderButton, recorder.recording {
            recorder.keyDown(with: event)
            return true
        }
        if isKeyWindow, AppShortcuts.shared.matches(.settings, event: event) {
            LauncherController.shared.showSettings()
            return true
        }
        if isKeyWindow, LauncherController.shared.model.handleShortcut(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
}
final class LauncherController: NSObject, NSWindowDelegate {
    static let shared = LauncherController()
    let model = LauncherModel()
    let calculator = CalculatorModel()
    private(set) var panel: LauncherPanel?
    private var hotkey: EventHotKeyRef?
    private var voiceHotkey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var catalogSubscription: AnyCancellable?
    let previousFocus = LauncherFocus()
    private(set) var demo = false
    private let guides = LauncherGuides()
    private var dragging = false
    private var dragOrigin: (mouse: CGPoint, frame: CGRect)?
    private var settingFrame = false
    var barFrame: CGRect?
    private var dragEndMonitor: Any?
    private var dragEndTimer: Timer?
    private var position: LauncherPosition? { Workspace.shared.config.position ?? legacyPosition }
    private var legacyPosition: LauncherPosition? = {
        guard let data = launcherPreferences.defaults.data(forKey: "launcher.position") else { return nil }
        return try? JSONDecoder().decode(LauncherPosition.self, from: data)
    }()
    private(set) var actionTarget: WMTarget?
    private(set) var hotkeyIssue: String?
    private var resizeTimer: Timer?
    private var resizeTarget: CGRect?
    private var fadeTimer: Timer?
    private var closing = false
    var isVisible: Bool { panel?.isVisible == true && !closing }
    private var motion: PanelMotion { demo ? .instant : .current }

    private func fade(_ panel: NSPanel, to alpha: CGFloat) {
        fadeTimer?.invalidate()
        let start = CACurrentMediaTime()
        let initial = panel.alphaValue
        let seconds = min(motion.duration, alpha == 0 ? 0.095 : 0.14)
        closing = alpha == 0
        panel.ignoresMouseEvents = closing
        func complete() {
            if alpha == 0 { panel.orderOut(nil) }
            panel.alphaValue = 1
            panel.ignoresMouseEvents = false
            closing = false
        }
        guard seconds > 0 else {
            complete()
            return
        }
        let timer = Timer(timeInterval: 1 / 90, repeats: true) { tick in
            let t = (CACurrentMediaTime() - start) / seconds
            if t >= 1 {
                tick.invalidate()
                complete()
                return
            }
            panel.alphaValue = initial + (alpha - initial) * (1 - pow(1 - t, 3))
        }
        fadeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    private func stopResizing() {
        resizeTimer?.invalidate()
        resizeTimer = nil
        resizeTarget = nil
    }
    private func setPanelFrame(_ frame: CGRect, panel: NSPanel) {
        let style = motion
        let animate = isVisible && !dragging && style != .instant && style != .fade
        if animate && resizeTarget == frame { return }
        stopResizing()
        let from = panel.frame
        guard from != frame else { return }
        guard animate else {
            panel.setFrame(frame, display: true)
            return
        }
        resizeTarget = frame
        let start = CACurrentMediaTime()
        let duration = model.route == .search && frame.height > 72 ? 0.105 : style.duration
        let timer = Timer(timeInterval: 1 / 90, repeats: true) { [weak self, weak panel] tick in
            guard let self, let panel else {
                tick.invalidate()
                return
            }
            let t = (CACurrentMediaTime() - start) / duration
            if t >= 1 {
                self.stopResizing()
                panel.setFrame(frame, display: true)
            } else {
                let f = style.progress(t)
                func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { (a + (b - a) * f).rounded() }
                let step = CGRect(
                    x: mix(from.minX, frame.minX), y: mix(from.minY, frame.minY),
                    width: mix(from.width, frame.width), height: mix(from.height, frame.height))
                panel.setFrame(step, display: true)
            }
        }
        resizeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override init() {
        super.init()
        model.didChangeRoute = { [weak self] in
            if self?.model.route == .search { self?.barFrame = nil }
            self?.resize()
            self?.syncGuides()
        }
        calculator.didChange = { [weak self] in self?.resize() }
        catalogSubscription = Publishers.CombineLatest(
            ApplicationCatalog.shared.$applications,
            ApplicationCatalog.shared.$runningPaths
        )
        .receive(on: DispatchQueue.main).sink { [weak self] apps, _ in
            self?.model.prepareResults(apps: apps)
        }
    }
    func start() {
        ApplicationCatalog.shared.refresh()
        var specs = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                var id = EventHotKeyID()
                guard
                    GetEventParameter(
                        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                        MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr, id.signature == 0x4C4D_4F44
                else { return OSStatus(eventNotHandledErr) }
                let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                if id.id == 2 {
                    LauncherController.shared.voiceShortcut(pressed: pressed)
                } else if pressed {
                    LauncherController.shared.toggle()
                }
                return noErr
            }, 2, &specs, nil, &handler)
        retryShortcut()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let start = CACurrentMediaTime()
            self.prepare(preview: false)
            self.resize()
            self.panel?.contentView?.layoutSubtreeIfNeeded()
            CalculatorEngine.shared.prewarm()
            switcharooLog("launcher: prewarm=\(String(format: "%.1f",(CACurrentMediaTime()-start)*1000))ms")
        }
    }
    private var voiceKey = VoiceShortcutState()
    private func voiceShortcut(pressed: Bool) {
        let voice = Dictation.shared
        switch voiceKey.event(pressed: pressed, hold: Workspace.shared.config.pushToTalk != false) {
        case .toggle: toggleDictation()
        case .begin:
            if voice.phase == .idle && voice.download == nil { toggleDictation() }
        case .finish:
            guard voice.compact && model.route == .dictation else { return }
            if voice.phase == .recording { voice.finish(insert: true) }
            else if voice.phase == .preparing || voice.phase == .idle {
                // A short press must never start recording after release.
                dismiss(restoreFocus: true)
            }
        case .ignore: break
        }
    }
    func toggleDictation() {
        if isVisible && model.route == .dictation && Dictation.shared.phase == .recording {
            Dictation.shared.finish(insert: true)
        } else if Dictation.shared.phase == .idle, Dictation.shared.download == nil {
            Dictation.shared.compact = true
            show(.dictation)
            Dictation.shared.scan(start: true)
        }
    }
    func suspendShortcut() {
        voiceKey = VoiceShortcutState()
        if let hotkey { UnregisterEventHotKey(hotkey) }
        if let voiceHotkey { UnregisterEventHotKey(voiceHotkey) }
        hotkey = nil
        voiceHotkey = nil
    }
    @objc func retryShortcut() {
        suspendShortcut()
        let key = AppShortcuts.shared.configuration[.launcher]
        let status = RegisterEventHotKey(
            key.keyCode, key.modifiers, EventHotKeyID(signature: 0x4C4D_4F44, id: 1), GetApplicationEventTarget(),
            OptionBits(kEventHotKeyExclusive), &hotkey)
        let dictation = AppShortcuts.shared.configuration[.dictation]
        let voiceStatus = RegisterEventHotKey(
            dictation.keyCode, dictation.modifiers, EventHotKeyID(signature: 0x4C4D_4F44, id: 2),
            GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &voiceHotkey)
        hotkeyIssue =
            status != noErr
            ? "Launcher shortcut is in use" : voiceStatus != noErr ? "Dictation shortcut is in use" : nil
        switcharooLog(
            "launcher: shortcut=\(WMRecorderButton.label(key)) registered=\(status == noErr) status=\(status)")
    }
    func showSettings() {
        model.actionItem = nil
        model.showingPinPicker = false
        show(.settings)
    }
    // Ordering out keeps the hosting view, its selection, scroll position and drafts alive.
    // Explicit completion or Escape still ends the current task.
    @objc func toggle() {
        if isVisible {
            dismiss(restoreFocus: true, suspend: true)
        } else {
            show(model.suspended ? model.route : .search, resume: model.suspended)
        }
    }
    func show(_ route: LauncherRoute = .search, preview: Bool = false, resume: Bool = false) {
        let start = CACurrentMediaTime()
        let opening = !isVisible
        if opening {
            if closing {
                fadeTimer?.invalidate()
                panel?.orderOut(nil)
                closing = false
            }
            // Keep the search session across dismissals. Refresh a calculation
            // without removing its last answer (notably dates and live rates).
            if calculator.hasContent || calculator.pending {
                calculator.update(model.calculatorQuery, force: true)
            }
            if let app = NSApp.delegate as? App, app.panel?.isVisible == true {
                previousFocus.inherit(from: app.previousFocus)
                actionTarget = previousFocus.applicationPID.map { WMTarget(pid: $0, windowID: nil) }
            } else {
                actionTarget = WindowManager.shared.target()
                previousFocus.capture(fallbackPID: WindowManager.shared.lastExternalPID)
            }
        }
        if let app = NSApp.delegate as? App, app.panel?.isVisible == true { app.dismissPanel() }
        let beforePrepare = CACurrentMediaTime()
        prepare(preview: preview)
        let afterPrepare = CACurrentMediaTime()
        ApplicationCatalog.shared.refresh()
        model.open(route, resume: resume)
        resize()
        let beforeOrder = CACurrentMediaTime()
        NSApp.activate(ignoringOtherApps: true)
        if !preview { Desktop.shared.setLauncherVisible(true) }
        if opening, let panel {
            panel.alphaValue = motion == .instant ? 1 : 0
            fade(panel, to: 1)
        }
        panel?.makeKeyAndOrderFront(nil)
        syncGuides()
        let afterOrder = CACurrentMediaTime()
        panel?.contentView?.layoutSubtreeIfNeeded()
        if route == .search { focusSearch() }
        panel?.displayIfNeeded()
        switcharooLog(
            "launcher: open=\(String(format: "%.1f",(CACurrentMediaTime()-start)*1000))ms compact=\(!model.showingCommands) size=\(panel?.frame.size ?? .zero) prepare=\(String(format:"%.1f",(afterPrepare-beforePrepare)*1000))ms order=\(String(format:"%.1f",(afterOrder-beforeOrder)*1000))ms layout=\(String(format:"%.1f",(CACurrentMediaTime()-afterOrder)*1000))ms"
        )
    }
    func windowDidBecomeKey(_ notification: Notification) {
        if model.route == .search && model.actionItem == nil && !model.showingPinPicker { focusSearch() }
        if model.route == .settings { model.focusGeneration += 1 }
    }
    func focusSearch() {
        guard panel?.isVisible == true, panel?.isKeyWindow == true, model.route == .search else { return }
        func find(_ view: NSView) -> NSView? {
            if view.identifier?.rawValue == "launcher-search" { return view }
            for child in view.subviews { if let found = find(child) { return found } }
            return nil
        }
        if let content = panel?.contentView, let field = find(content) { panel?.makeFirstResponder(field) }
    }
    private func prepare(preview: Bool) {
        if panel == nil {
            demo = preview
            let panel = LauncherPanel(
                contentRect: .init(origin: .zero, size: LauncherPlacement.barSize),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.title = "Switcharoo Launcher"
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.hidesOnDeactivate = false
            panel.isMovableByWindowBackground = false
            panel.delegate = self
            panel.contentView = LauncherHostingView(
                rootView: LauncherView(
                    model: model, catalog: .shared, manager: .shared, calculator: calculator, preview: preview))
            (panel.contentView as? LauncherHostingView)?.sizingOptions = []
            self.panel = panel
        }
    }
    func dismiss(restoreFocus: Bool = false, suspend: Bool = false) {
        guard !closing, panel?.isVisible == true else { return }
        model.hide(suspend: suspend)
        calculator.suspendClock()
        finishDrag()
        if restoreFocus { previousFocus.restore() }
        stopResizing()
        if let panel { fade(panel, to: 0) }
        if !demo { Desktop.shared.setLauncherVisible(false) }
        guides.hide()
    }
    private var returningKey = false
    func windowDidResignKey(_ notification: Notification) {
        // A nonactivating panel can retain keyboard focus without activating the
        // whole app. Leave sheets, system prompts and other app-owned panels alone.
        guard !returningKey else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isVisible, !self.demo, let panel = self.panel,
                !panel.isKeyWindow, panel.attachedSheet == nil, NSApp.modalWindow == nil,
                NSApp.keyWindow == nil, self.model.actionItem == nil, !self.model.addingWidget,
                !self.model.showingPinPicker, self.model.route != .dictation,
                NSWorkspace.shared.frontmostApplication?.activationPolicy == .regular else { return }
            self.returningKey = true
            panel.makeKey()
            self.returningKey = false
        }
    }
    private func syncGuides() {
        guard isVisible, !demo, model.editingLayout || dragging, let panel else {
            guides.hide()
            return
        }
        guides.show()
        guides.update(frame: barFrame ?? composerFrame(in: panel.frame), screen: panel.screen)
    }
    func resize() {
        guard let panel, !dragging else { return }
        let savedScreen = position.flatMap { saved in
            NSScreen.screens.first { Self.displayID($0) == saved.displayID }
        }
        guard let screen = (panel.isVisible && barFrame != nil ? panel.screen : savedScreen) ?? NSScreen.main
        else { return }
        let hasResults = model.showingCommands || !model.query.isEmpty
        let showsCalculation = calculator.hasContent
        let count =
            hasResults && !showsCalculation && model.route == .search
            ? model.results(
                apps: ApplicationCatalog.shared.applications
            ).count : 0
        let barSize = LauncherPlacement.barSize
        let preferred: CGFloat
        switch model.route {
        case .search: preferred = barSize.height + model.searchHeight(calculator, count: count)
        case .settings: preferred = model.settingsHeight
        case .dictation: preferred = Dictation.shared.compact ? 72 : 400
        case .timers: preferred = CountdownModel.shared.panelHeight
        case .snippets: preferred = 430
        default: preferred = 600
        }
        let anchor: CGRect
        if panel.isVisible, let barFrame {
            anchor = barFrame
        } else if let position {
            anchor = position.frame(size: barSize, on: screen.visibleFrame)
        } else {
            anchor = LauncherPlacement.initialBar(on: screen.visibleFrame)
        }
        let expansion = LauncherExpansion(bar: anchor, preferredHeight: preferred, screen: screen.visibleFrame)
        barFrame = expansion.bar
        if model.expandsUpward != expansion.upward { model.expandsUpward = expansion.upward }
        var frame = expansion.frame
        if model.route != .search {
            // A tall editor can borrow space across the anchor. Returning always restores the exact bar.
            frame.size.height = preferred
            if !expansion.upward { frame.origin.y = expansion.bar.maxY - preferred }
            if ![.settings, .dictation, .snippets, .timers].contains(model.route) {
                frame.origin.x = anchor.midX - 350
                frame.size.width = 700
            }
            if model.route == .dictation && Dictation.shared.compact {
                frame.size.width = Dictation.shared.showsLiveText ? 492 : 334
                frame.origin.x = anchor.midX - frame.width / 2
            }
            frame = LauncherPlacement.clamp(frame, to: screen.visibleFrame)
        }
        setPanelFrame(frame, panel: panel)
    }
    private static func displayID(_ screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    func dragBody(translation: CGSize) {
        guard let panel else { return }
        if dragOrigin == nil {
            stopResizing()
            dragging = true
            let mouse = NSEvent.mouseLocation
            dragOrigin = (CGPoint(x: mouse.x - translation.width, y: mouse.y + translation.height), panel.frame)
            guides.show()
        }
        guard let origin = dragOrigin else { return }
        let mouse = NSEvent.mouseLocation
        panel.setFrameOrigin(
            CGPoint(
                x: origin.frame.minX + mouse.x - origin.mouse.x, y: origin.frame.minY + mouse.y - origin.mouse.y))
        guides.update(frame: composerFrame(in: panel.frame), screen: panel.screen)
    }
    private func composerFrame(in frame: CGRect) -> CGRect {
        let size = LauncherPlacement.barSize
        return CGRect(
            x: frame.midX - size.width / 2, y: model.expandsUpward ? frame.minY : frame.maxY - size.height,
            width: size.width, height: size.height)
    }
    func endBodyDrag() { finishDrag() }
    func windowDidMove(_ notification: Notification) {
        guard dragging else { return }
        if let panel { guides.update(frame: composerFrame(in: panel.frame), screen: panel.screen) }
        // AppKit's native drag loop can consume mouse-up before local monitors see it.
        if NSEvent.pressedMouseButtons & 1 == 0 { finishDrag() }
    }
    private func finishDrag() {
        dragOrigin = nil
        if !model.editingLayout { guides.hide() }
        dragEndTimer?.invalidate()
        dragEndTimer = nil
        if let dragEndMonitor { NSEvent.removeMonitor(dragEndMonitor) }
        dragEndMonitor = nil
        guard dragging, let panel, let screen = panel.screen else {
            dragging = false
            return
        }
        dragging = false
        settingFrame = true
        // Snap the composer itself; expanded content must not redefine the anchor.
        let bar = composerFrame(in: panel.frame)
        let snapped =
            NSEvent.modifierFlags.contains(.option)
            ? LauncherPlacement.clamp(bar, to: screen.visibleFrame)
            : LauncherPlacement.snap(bar, to: screen.visibleFrame)
        barFrame = snapped
        settingFrame = false
        savePosition(snapped, screen: screen)
        resize()
        syncGuides()
    }
    func savePosition(_ frame: CGRect, screen: NSScreen) {
        let saved = LauncherPosition(frame: frame, screen: screen.visibleFrame, displayID: Self.displayID(screen))
        if !Workspace.shared.edit({ $0.position = saved }) { model.message = Workspace.shared.issue }
    }

}

private final class LauncherHostingView: NSHostingView<LauncherView> {
    override var mouseDownCanMoveWindow: Bool { false }
}
