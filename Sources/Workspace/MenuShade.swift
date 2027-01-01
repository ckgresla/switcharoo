import AppKit
import ApplicationServices

/// Hidden Bar's native bridge holds a temporary menu-only visibility
/// restriction. Never change other apps' preferences or move their icons.
final class MenuShade: NSObject, ObservableObject {
    static let shared = MenuShade()
    @Published private(set) var collapsed = false
    @Published private(set) var message = ""
    private var pouch: NSStatusItem?
    private weak var menu: NSStatusItem?
    private var menuHidden = false
    private var menuArtwork: NSImage?
    private var revealArtwork: DispatchWorkItem?
    private var capture: CaptureActivityMonitoring?
    private let bridge: NativeVisibilityProviding
    private var assertion: NativeVisibilityAssertion?
    private var revision = 0
    private var pending = false
    private var clockGuard: Any?
    private var waitingForClock = false
    private var waitingForCapture = false
    private var resume: DispatchWorkItem?
    private static let ownID = "systems.wafer.switcharoo"

    init(bridge: NativeVisibilityProviding = NativeVisibilityBridge()) {
        self.bridge = bridge
        super.init()
    }

    func configure(enabled: Bool, menu: NSStatusItem?) {
        guard enabled else {
            if let pouch {
                showAll()
                restoreMenuArtwork()
                NSStatusBar.system.removeStatusItem(pouch)
                self.pouch = nil
            }
            capture = nil
            self.menu = nil
            return
        }
        self.menu = menu
        guard pouch == nil else { return }
        // Register the device listeners once, outside the click path. Ignore
        // events when expanded unless a temporary suspension needs to resume.
        watchCapture(CaptureActivityMonitor())
        let control = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        control.autosaveName = "SwitcharooHiddenBar"
        control.button?.target = self
        control.button?.action = #selector(toggle)
        pouch = control
        updateIcon()
    }

    private func updateIcon() {
        guard let button = pouch?.button else { return }
        let image = collapsed || pending ? ScoutPouch.full : ScoutPouch.empty
        if button.image !== image { button.image = image }
        let hint = collapsed || pending ? "" : " · ⌘-drag to arrange"
        button.toolTip = message.isEmpty ? (image.accessibilityDescription ?? "Hidden Bar") + hint : message
    }

    // MenuBarAgent can draw a departing item in the next free slot while
    // it reflows the bar. Keep the square hit area stable during discovery
    // but remove the glyph before the agent starts moving items.
    private func maskMenuArtwork() {
        revealArtwork?.cancel()
        revealArtwork = nil
        guard menuArtwork == nil, let button = menu?.button, let image = button.image else { return }
        menuArtwork = image
        let blank = NSImage(size: image.size, flipped: false) { _ in true }
        blank.isTemplate = true
        button.image = blank
    }

    private func restoreMenuArtwork() {
        revealArtwork?.cancel()
        revealArtwork = nil
        if let menuArtwork { menu?.button?.image = menuArtwork }
        menuArtwork = nil
    }

    private func setMenuHidden(_ hidden: Bool) {
        guard hidden != menuHidden, let menu, !hidden || menu.isVisible else { return }
        menuHidden = hidden
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            menu.isVisible = !hidden
        }
    }

    private func releaseIcons() {
        let reflow = assertion != nil && menuHidden
        assertion?.invalidate()
        assertion = nil
        setMenuHidden(false)
        if reflow, menuArtwork != nil {
            // Reveal at the final position after the native layout pass.
            let work = DispatchWorkItem { [weak self] in self?.restoreMenuArtwork() }
            revealArtwork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.065, execute: work)
        } else {
            restoreMenuArtwork()
        }
    }

    @objc func showAll() {
        revision &+= 1
        pending = false
        releaseIcons()
        if let clockGuard { NSEvent.removeMonitor(clockGuard); self.clockGuard = nil }
        resume?.cancel()
        resume = nil
        waitingForCapture = false
        waitingForClock = false
        collapsed = false
        message = ""
        updateIcon()
    }

    private func unavailable(_ reason: String) {
        showAll()
        message = reason
        updateIcon()
        if let button = pouch?.button {
            let notice = NSPopover()
            let controller = NSViewController()
            let label = NSTextField(wrappingLabelWithString: reason)
            label.frame = NSRect(x: 14, y: 10, width: 246, height: 54)
            controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 274, height: 74))
            controller.view.addSubview(label)
            notice.contentViewController = controller
            notice.behavior = .transient
            notice.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { notice.close() }
        }
    }

    // App-local AXExtrasMenuBar can be empty on macOS 27 even when the
    // corresponding item is visible. Read the actual bar for this display.
    static func positions(screen: CGRect) -> [String: [CGFloat]] {
        var coordinates = [String: [CGFloat]]()
        for (pid, frames) in MenuBarAgentItems.read(everyBar: true) {
            guard let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { continue }
            // Keep owners seen only on another display in the allow-list.
            if coordinates[id] == nil { coordinates[id] = [] }
            for frame in frames where screen.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                coordinates[id, default: []].append(frame.midX)
            }
        }
        return coordinates
    }

    // macOS 27.2 exposes these AX identifiers under MenuBarAgent's extras
    // menu. The numbers are the corresponding native system allow-list IDs.
    // Leave unmapped controls, Control Center and the clock alone.
    static let systemItems = [
        "com.apple.menuextra.battery": 0, "com.apple.menuextra.bluetooth": 1,
        "com.apple.menuextra.display": 3, "com.apple.menuextra.keyboard-brightness": 4,
        "com.apple.menuextra.sound": 5, "com.apple.menuextra.wifi": 6,
        "com.apple.menuextra.screen-mirroring": 7
    ]

    private static func systemPositions(screen: CGRect) -> [String: [CGFloat]] {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27,
              let agent = NSRunningApplication.runningApplications(
                withBundleIdentifier: MenuBarAgentItems.bundleIdentifier).first else { return [:] }
        func read(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            AXUIElementSetMessagingTimeout(element, MenuBarAgentItems.messagingTimeout)
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
            return value
        }
        var result = [String: [CGFloat]]()
        func visit(_ element: AXUIElement, depth: Int) {
            guard depth > 0, let children = read(element, kAXChildrenAttribute) as? [AXUIElement] else { return }
            for child in children {
                var pid: pid_t = 0
                guard AXUIElementGetPid(child, &pid) == .success, pid == agent.processIdentifier else { continue }
                if let id = read(child, kAXIdentifierAttribute) as? String, systemItems[id] != nil,
                   let frame = AccessibilityMenuBarInventory.frame(of: child), !frame.isEmpty,
                   screen.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                    result[id, default: []].append(frame.midX)
                } else if depth > 1, read(child, kAXRoleAttribute) as? String == kAXGroupRole {
                    visit(child, depth: depth - 1)
                }
            }
        }
        let app = AXUIElementCreateApplication(agent.processIdentifier)
        if let extras = read(app, kAXExtrasMenuBarAttribute), CFGetTypeID(extras) == AXUIElementGetTypeID() {
            visit(extras as! AXUIElement, depth: 3)
        }
        return result
    }

    static func hiddenIDs(_ positions: [String: [CGFloat]], boundary: CGFloat, screen: CGRect) -> Set<String> {
        Set(positions.compactMap { id, xs in
            guard id != ownID, id != "com.apple.controlcenter", id != MenuBarAgentItems.bundleIdentifier, !xs.isEmpty,
                  xs.allSatisfy({ $0 >= screen.minX && $0 < boundary && $0 < screen.maxX }) else { return nil }
            return id
        })
    }

    // macOS filters by bundle. Keep our bundle allowed so the pouch remains
    // clickable, and manage just the kangaroo through its own NSStatusItem.
    static func menuIsOnLeft(_ frame: CGRect?, boundary: CGFloat, screen: CGRect) -> Bool {
        guard let frame, !frame.isEmpty else { return false }
        return frame.midX < boundary && screen.contains(CGPoint(x: frame.midX, y: frame.midY))
    }

    @objc func toggle() {
        if pending || collapsed || resume != nil || waitingForClock || waitingForCapture { showAll(); return }
        collapse()
    }

    private func collapse() {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27, bridge.isAvailable,
              Bundle.main.bundleURL.path.hasPrefix("/Applications/") else {
            unavailable("Menu bar hiding requires a supported macOS release and Switcharoo in Applications.")
            return
        }
        guard AXIsProcessTrusted() else {
            unavailable("Allow Switcharoo in Privacy & Security → Accessibility to read menu bar positions.")
            return
        }
        guard let window = pouch?.button?.window, let screen = window.screen,
              screen.frame.contains(CGPoint(x: window.frame.midX, y: window.frame.midY)) else {
            unavailable("Show the menu bar and try again."); return
        }
        let boundary = window.frame.midX
        let screenFrame = screen.frame
        let hideMenu = Self.menuIsOnLeft(menu?.button?.window?.frame, boundary: boundary, screen: screenFrame)
        let axScreen = CGRect(x: screenFrame.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screenFrame.maxY,
                              width: screenFrame.width, height: screenFrame.height)
        guard let capture else { return }
        guard !capture.isActive else {
            // No popover over the bar while dictating. A second click cancels.
            suspendForCapture()
            return
        }
        if hideMenu { maskMenuArtwork() }
        pending = true
        message = ""
        revision &+= 1
        let ticket = revision
        updateIcon()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let coordinates = Self.positions(screen: axScreen)
            let hidden = Self.hiddenIDs(coordinates, boundary: boundary, screen: axScreen)
            let system = Self.hiddenIDs(Self.systemPositions(screen: axScreen), boundary: boundary, screen: axScreen)
            let excluded = Set(system.compactMap { Self.systemItems[$0] })
            DispatchQueue.main.async { [weak self] in
                guard let self, ticket == self.revision else { return }
                guard hideMenu || !hidden.isEmpty || !excluded.isEmpty else {
                    self.unavailable("⌘-drag an app icon to the left of the pouch, then click the pouch to hide it.")
                    return
                }
                self.apply(hidden: hidden, owners: Set(coordinates.keys), excluding: excluded, hideMenu: hideMenu)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.pending, ticket == self.revision else { return }
            self.unavailable("macOS didn’t respond. All icons are visible.")
        }
    }

    func watchCapture(_ monitor: CaptureActivityMonitoring) {
        capture = monitor
        monitor.onChange = { [weak self] in
            guard let self, self.pending || self.collapsed || self.waitingForCapture ||
                  self.waitingForClock || self.resume != nil, let monitor = self.capture else { return }
            if monitor.isActive {
                self.suspendForCapture()
            } else if self.waitingForCapture {
                self.waitingForCapture = false
                self.scheduleResume()
            }
        }
    }

    private func suspendForCapture() {
        guard !waitingForCapture else { return }
        waitingForCapture = true
        suspend()
        message = "Icons stay visible until microphone and camera use ends. Click to keep them visible."
        updateIcon()
    }

    private func suspend() {
        revision &+= 1
        pending = false
        resume?.cancel()
        releaseIcons()
        collapsed = false
        updateIcon()
    }

    private func scheduleResume() {
        guard !waitingForCapture, !waitingForClock, pouch != nil else { return }
        let ticket = revision
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.revision == ticket, self.capture?.isActive == false else { return }
            self.showAll()
            self.collapse()
        }
        resume = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: task)
    }

    private func finishCollapse() {
        collapsed = true
        pending = false
        updateIcon()
        protectClock()
    }

    func apply(hidden: Set<String>, owners: Set<String>, excluding: Set<Int> = [], hideMenu: Bool = false) {
        guard capture?.isActive == false else { suspendForCapture(); return }
        if hidden.isEmpty && excluding.isEmpty && hideMenu {
            setMenuHidden(true)
            finishCollapse()
            return
        }
        let ticket = revision
        var allowed = owners.subtracting(hidden)
        allowed.insert(Self.ownID)
        bridge.activate(allowedSystemItems: (0..<64).filter { !excluding.contains($0) }, allowedBundleIdentifiers: allowed.sorted()) { [weak self] result in
            guard let self, self.revision == ticket, self.capture?.isActive == false else {
                if case .success(let handle) = result { handle.invalidate() }
                if self?.revision == ticket { self?.suspendForCapture() }
                return
            }
            switch result {
            case .failure:
                self.unavailable("macOS declined menu bar hiding. All icons are visible.")
            case .success(let handle):
                self.assertion = handle
                self.finishCollapse()
            }
        }
        // Submit both changes on this turn. Waiting for the native completion
        // lets the kangaroo move into the gap and then disappear separately.
        // showAll() restores it on cancellation, timeout or native failure.
        if revision == ticket && hideMenu { setMenuHidden(true) }
    }

    private func protectClock() {
        // Native hiding blocks Notification Center. Release on approach and
        // restore after the pointer leaves, unless Show All cancels the hold.
        clockGuard = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            guard let self else { return }
            let point = NSEvent.mouseLocation
            let nearClock = NSScreen.screens.contains {
                $0.frame.contains(point) && point.y >= $0.frame.maxY - NSStatusBar.system.thickness &&
                    point.x >= $0.frame.maxX - 115
            }
            guard nearClock != self.waitingForClock else { return }
            self.waitingForClock = nearClock
            if nearClock { self.suspend() } else { self.scheduleResume() }
        }
    }
}
