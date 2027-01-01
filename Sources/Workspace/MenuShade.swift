import AppKit
import ApplicationServices

/// Hidden Bar's native bridge holds a temporary menu-only visibility
/// restriction. Never change other apps' preferences or move their icons.
final class MenuShade: NSObject, ObservableObject {
    static let shared = MenuShade()
    @Published private(set) var collapsed = false
    @Published private(set) var message = ""
    private var arrow: NSStatusItem?
    private var capture: CaptureActivityMonitoring?
    private let bridge: NativeVisibilityProviding
    private var assertion: NativeVisibilityAssertion?
    private var revision = 0
    private var pending = false
    private var clockGuard: Any?
    private var appObserver: NSObjectProtocol?
    private static let ownID = "systems.wafer.switcharoo"

    init(bridge: NativeVisibilityProviding = NativeVisibilityBridge()) {
        self.bridge = bridge
        super.init()
    }

    func configure(enabled: Bool) {
        guard enabled else {
            if let arrow {
                showAll()
                NSStatusBar.system.removeStatusItem(arrow)
                self.arrow = nil
            }
            capture = nil
            return
        }
        guard arrow == nil else { return }
        let control = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        control.autosaveName = "SwitcharooHiddenBar"
        control.button?.target = self
        control.button?.action = #selector(toggle)
        arrow = control
        updateIcon()
    }

    private func updateIcon() {
        let label = collapsed || pending ? "Show all menu bar icons" : "Hide icons to the left · ⌘-drag to arrange"
        arrow?.button?.image = NSImage(systemSymbolName: collapsed || pending ? "chevron.left" : "chevron.right",
                                     accessibilityDescription: label)
        arrow?.button?.toolTip = message.isEmpty ? label : message
    }

    @objc func showAll() {
        revision &+= 1
        pending = false
        assertion?.invalidate()
        assertion = nil
        if let clockGuard { NSEvent.removeMonitor(clockGuard); self.clockGuard = nil }
        if let appObserver { NSWorkspace.shared.notificationCenter.removeObserver(appObserver); self.appObserver = nil }
        capture = nil
        collapsed = false
        message = ""
        updateIcon()
    }

    private func unavailable(_ reason: String) {
        showAll()
        message = reason
        updateIcon()
        if let button = arrow?.button {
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
    static func positions(screen: CGRect, owners: [pid_t: String]) -> [String: [CGFloat]] {
        var coordinates = [String: [CGFloat]]()
        for (pid, frames) in MenuBarAgentItems.read(everyBar: true) {
            guard let id = owners[pid] else { continue }
            // Keep owners seen only on another display in the allow-list.
            if coordinates[id] == nil { coordinates[id] = [] }
            for frame in frames where screen.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                coordinates[id, default: []].append(frame.midX)
            }
        }
        return coordinates
    }

    static func hiddenIDs(_ positions: [String: [CGFloat]], boundary: CGFloat, screen: CGRect) -> Set<String> {
        Set(positions.compactMap { id, xs in
            guard id != ownID, !id.hasPrefix("com.apple."), !xs.isEmpty,
                  xs.allSatisfy({ $0 >= screen.minX && $0 < boundary && $0 < screen.maxX }) else { return nil }
            return id
        })
    }

    @objc func toggle() {
        if pending || collapsed { showAll(); return }
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27, bridge.isAvailable,
              Bundle.main.bundleURL.path.hasPrefix("/Applications/") else {
            unavailable("Menu bar hiding requires a supported macOS release and Switcharoo in Applications.")
            return
        }
        guard AXIsProcessTrusted() else {
            unavailable("Allow Switcharoo in Privacy & Security → Accessibility to read menu bar positions.")
            return
        }
        guard let window = arrow?.button?.window, let screen = window.screen,
              screen.frame.contains(CGPoint(x: window.frame.midX, y: window.frame.midY)) else {
            unavailable("Show the menu bar and try again."); return
        }
        let boundary = window.frame.midX
        let screenFrame = screen.frame
        let axScreen = CGRect(x: screenFrame.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screenFrame.maxY,
                              width: screenFrame.width, height: screenFrame.height)
        let monitor = CaptureActivityMonitor()
        watchCapture(monitor)
        guard !monitor.isActive else { unavailable("Icons stay visible while a microphone or camera is active."); return }
        pending = true
        message = ""
        revision &+= 1
        let ticket = revision
        updateIcon()
        var apps: [pid_t: String] = [:]
        for app in NSWorkspace.shared.runningApplications { apps[app.processIdentifier] = app.bundleIdentifier }
        DispatchQueue.global(qos: .userInitiated).async { [weak self, apps] in
            let coordinates = Self.positions(screen: axScreen, owners: apps)
            let hidden = Self.hiddenIDs(coordinates, boundary: boundary, screen: screenFrame)
            DispatchQueue.main.async { [weak self] in
                guard let self, ticket == self.revision else { return }
                guard !hidden.isEmpty else {
                    self.unavailable("⌘-drag an app icon to the left of the chevron, then click the chevron to hide it.")
                    return
                }
                self.apply(hidden: hidden, owners: Set(coordinates.keys))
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
            guard let self, self.capture?.isActive == true else { return }
            self.showAll()
        }
    }

    func apply(hidden: Set<String>, owners: Set<String>) {
        guard capture?.isActive == false else { showAll(); return }
        let ticket = revision
        var allowed = owners.subtracting(hidden)
        allowed.insert(Self.ownID)
        bridge.activate(allowedSystemItems: Array(0..<64), allowedBundleIdentifiers: allowed.sorted()) { [weak self] result in
            guard let self, self.revision == ticket, self.capture?.isActive == false else {
                if case .success(let handle) = result { handle.invalidate() }
                if self?.revision == ticket { self?.showAll() }
                return
            }
            switch result {
            case .failure:
                self.unavailable("macOS declined menu bar hiding. All icons are visible.")
            case .success(let handle):
                self.assertion = handle
                self.collapsed = true
                self.pending = false
                self.updateIcon()
                self.protectClock()
            }
        }
    }

    private func protectClock() {
        // Release before a clock click so Notification Center remains reachable.
        clockGuard = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            let point = NSEvent.mouseLocation
            if NSScreen.screens.contains(where: {
                $0.frame.contains(point) && point.y >= $0.frame.maxY - NSStatusBar.system.thickness &&
                    point.x >= $0.frame.maxX - 115
            }) { self?.showAll() }
        }
        appObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.activationPolicy != .prohibited else { return }
                self?.showAll()
            }
    }
}
