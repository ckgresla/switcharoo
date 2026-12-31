import AppKit
import Carbon.HIToolbox
import Combine

final class WindowManager: NSObject, ObservableObject {
    static let shared = WindowManager()
    @Published private(set) var configuration: WMConfiguration
    @Published private(set) var issues: [String] = []
    @Published private(set) var lastOutcome: WMOutcome?
    @Published var capturing = false
    var configurationDidChange: (() -> Void)?
    private let executor = WMExecutor()
    private var registrations: [WMShortcut: EventHotKeyRef] = [:]
    private var actionsByHotkey: [UInt32: String] = [:]
    private var handler: EventHandlerRef?
    private(set) var lastExternalPID: pid_t?
    private var observer: NSObjectProtocol?
    private var loadIssue: String?
    private var feedbackPanel: NSPanel?
    private var feedbackGeneration = 0
    static let signature: OSType = 0x574D_4752  // WMGR
    static var settingsURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("switcharoo/window-management.json")
    }
    override init() {
        let url = Self.settingsURL
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                configuration = try JSONDecoder().decode(WMConfiguration.self, from: Data(contentsOf: url))
                    .validated()
            } catch {
                var defaults = WMConfiguration()
                defaults.enabled = false
                configuration = defaults
                loadIssue =
                    "Could not load saved settings: \(error.localizedDescription). The file has been preserved."
            }
        } else {
            configuration = WMConfiguration()
        }
        super.init()
    }
    func start() {
        lastExternalPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                app.processIdentifier != ProcessInfo.processInfo.processIdentifier
            else { return }
            self?.lastExternalPID = app.processIdentifier
        }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ in
                var id = EventHotKeyID()
                guard
                    GetEventParameter(
                        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                        MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                    id.signature == WindowManager.signature
                else { return OSStatus(eventNotHandledErr) }
                WindowManager.shared.handleHotkey(id.id)
                return noErr
            }, 1, &spec, nil, &handler)
        rebind()
    }
    static func screens() -> [WMScreen] {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return NSScreen.screens.map { screen in
            WMScreen(
                id: (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                    ?? 0,
                name: screen.localizedName, frame: WMGeometry.fromAppKit(screen.frame, primaryTop: top),
                visible: WMGeometry.fromAppKit(screen.visibleFrame, primaryTop: top))
        }
    }
    static func cursor() -> CGPoint {
        .init(x: NSEvent.mouseLocation.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - NSEvent.mouseLocation.y)
    }
    func target() -> WMTarget? {
        if LauncherController.shared.isVisible { return LauncherController.shared.actionTarget }
        if let app = NSApp.delegate as? App, app.panel?.isVisible == true,
            app.selected >= 0, app.selected < app.rows.count, app.rows[app.selected].commandID == nil
        {
            let r = app.rows[app.selected]
            return .init(pid: r.pid, windowID: r.windowID == 0 ? nil : r.windowID)
        }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if front == ProcessInfo.processInfo.processIdentifier, let own = ToolWindowHost.shared.nativeWindow(nil) {
            return .init(pid: ProcessInfo.processInfo.processIdentifier, windowID: CGWindowID(own.windowNumber))
        }
        guard let pid = front == ProcessInfo.processInfo.processIdentifier ? lastExternalPID : front,
            pid != ProcessInfo.processInfo.processIdentifier
        else { return nil }
        return .init(pid: pid, windowID: nil)
    }
    func executeAction(_ id: String) {
        if id.hasPrefix("tool:"), let tool = SwitcharooTool(rawValue: String(id.dropFirst(5))) {
            LauncherController.shared.show(tool == .schedule ? .schedule : .timers)
            return
        }
        if id.hasPrefix("scene:"),
            let scene = configuration.scenes.first(where: { "scene:\($0.id.uuidString)" == id })
        {
            restore(scene)
        } else {
            execute(id: id)
        }
    }
    func execute(id: String) {
        guard let command = configuration.commands.first(where: { $0.id == id && $0.enabled }) else { return }
        execute(command: command)
    }
    func execute(command: WMCommand) {
        var validation = WMConfiguration()
        validation.commands = [command]
        do { _ = try validation.validated() } catch {
            showFeedback(error.localizedDescription)
            return
        }
        guard let target = target() else {
            showOutcome(.init(message: "Select an app window first.", milliseconds: 0, failed: true))
            return
        }
        executor.enqueue(
            command: command, target: target, screens: Self.screens(), cursor: Self.cursor(), config: configuration
        ) { [weak self] result in
            self?.showOutcome(result)
        }
    }
    func showOutcome(_ result: WMOutcome) {
        lastOutcome = result
        if result.failed { showFeedback(result.message) }
        // Log only the action and timing. No window titles or document contents.
        switcharooLog(
            "wm: \(result.message) latency=\(String(format: "%.1f",result.milliseconds))ms failed=\(result.failed)"
        )
    }
    private func showFeedback(_ message: String) {
        if feedbackPanel == nil {
            let panel = NSPanel(
                contentRect: .init(x: 0, y: 0, width: 440, height: 70),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.ignoresMouseEvents = true
            feedbackPanel = panel
        }
        guard let panel = feedbackPanel, let screen = NSScreen.main else { return }
        let background = NSVisualEffectView(frame: .init(x: 0, y: 0, width: 440, height: 70))
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 14
        let label = NSTextField(wrappingLabelWithString: message)
        label.font = SwitcharooTypography.font(size: 13)
        label.frame = .init(x: 18, y: 16, width: 404, height: 40)
        background.addSubview(label)
        panel.contentView = background
        panel.setFrameOrigin(.init(x: screen.visibleFrame.midX - 220, y: screen.visibleFrame.minY + 80))
        panel.orderFrontRegardless()
        feedbackGeneration += 1
        let generation = feedbackGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if self?.feedbackGeneration == generation { self?.feedbackPanel?.orderOut(nil) }
        }
    }
    func save(_ draft: WMConfiguration) throws {
        let validated = try draft.validated()
        let reserved = AppShortcuts.shared.configuration.reserved
        let bindings =
            validated.commands.filter(\.enabled).compactMap(\.shortcut) + validated.scenes.compactMap(\.shortcut)
        guard !bindings.contains(where: reserved.contains) else {
            throw WMValidationError(message: "That shortcut is assigned to Switcharoo's launcher or switcher.")
        }
        let data = try Self.encode(validated)
        let url = Self.settingsURL
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: url.path) {
            // Keep the last readable configuration available for rollback.
            let prior = try Data(contentsOf: url)
            try prior.write(to: url.appendingPathExtension("previous"), options: .atomic)
        }
        try data.write(to: url, options: .atomic)
        configuration = validated
        loadIssue = nil
        rebind()
        configurationDidChange?()
    }
    static func encode(_ config: WMConfiguration) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(config)
    }
    func importSettings(_ url: URL) throws {
        guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= 2_000_000 else {
            throw WMValidationError(message: "Settings file is too large.")
        }
        try save(JSONDecoder().decode(WMConfiguration.self, from: Data(contentsOf: url)))
    }
    func suspendForRecording() {
        for ref in registrations.values { UnregisterEventHotKey(ref) }
        registrations = [:]
        actionsByHotkey = [:]
    }
    func rebind() {
        for ref in registrations.values { UnregisterEventHotKey(ref) }
        registrations = [:]
        actionsByHotkey = [:]
        issues = loadIssue.map { [$0] } ?? []
        guard configuration.enabled else { return }
        var bindings = configuration.commands.filter(\.enabled).compactMap { c in
            c.shortcut.map { (c.id, c.name, $0) }
        }
        bindings += configuration.scenes.compactMap { c in
            c.shortcut.map { ("scene:\(c.id.uuidString)", c.name, $0) }
        }
        for (index, entry) in bindings.enumerated() {
            let id = UInt32(index + 100)
            var ref: EventHotKeyRef?
            let error = RegisterEventHotKey(
                entry.2.keyCode, entry.2.modifiers, EventHotKeyID(signature: Self.signature, id: id),
                GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
            if error == noErr, let ref {
                registrations[entry.2] = ref
                actionsByHotkey[id] = entry.0
            } else {
                issues.append("\(entry.1): shortcut in use (\(error))")
            }
        }
        switcharooLog("wm: registered=\(registrations.count) conflicts=\(issues.count)")
    }
    private func handleHotkey(_ id: UInt32) {
        guard let action = actionsByHotkey[id] else { return }
        if action.hasPrefix("scene:"), let uuid = UUID(uuidString: String(action.dropFirst(6))),
            let scene = configuration.scenes.first(where: { $0.id == uuid })
        {
            restore(scene)
        } else {
            execute(id: action)
        }
    }
    @objc func retryShortcuts() { rebind() }
    func toggleShortcuts() {
        var draft = configuration
        draft.enabled.toggle()
        do { try save(draft) } catch { showFeedback(error.localizedDescription) }
    }
    func captureLayout(completion: @escaping (WMScene?) -> Void) {
        guard AXIsProcessTrusted() else {
            showFeedback("Allow Accessibility access before capturing a layout.")
            completion(nil)
            return
        }
        capturing = true
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isHidden
                && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
        .compactMap { app -> (pid_t, String, String)? in
            guard let bundle = app.bundleIdentifier else { return nil }
            return (app.processIdentifier, bundle, app.localizedName ?? bundle)
        }
        let info =
            CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let visibleIDs = Set(info.compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
        executor.capture(apps: apps, screens: Self.screens(), visibleIDs: visibleIDs) { [weak self] windows in
            self?.capturing = false
            completion(
                windows.isEmpty
                    ? nil
                    : .init(
                        name: "Workspace \(Date.now.formatted(date: .omitted,time: .shortened))", windows: windows)
            )
        }
    }
    func restore(_ scene: WMScene) {
        var validation = WMConfiguration()
        validation.commands = []
        validation.scenes = [scene]
        do { _ = try validation.validated() } catch {
            showFeedback(error.localizedDescription)
            return
        }
        var apps: [String: pid_t] = [:]
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier { apps[id] = app.processIdentifier }
        }
        executor.restore(
            scene: scene, screens: Self.screens(), cursor: Self.cursor(), config: configuration, apps: apps
        ) { [weak self] result in self?.showOutcome(result) }
    }
    func handleURL(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        var args: [String: String] = [:]
        for item in items { if args[item.name] == nil { args[item.name] = item.value } }
        if url.host == "window", let id = args["id"] ?? url.path.split(separator: "/").first.map(String.init) {
            execute(id: id)
        }
        if url.host == "layout", let id = args["id"],
            let scene = configuration.scenes.first(where: { $0.id.uuidString == id || $0.name == id })
        {
            restore(scene)
        }
        if url.host == "launcher" { LauncherController.shared.show() }
        if let host = url.host, let tool = SwitcharooTool(rawValue: host) {
            if args["fullscreen"] == "true" || args["window"] == "true" {
                ToolWindowHost.shared.show(tool, fullscreen: args["fullscreen"] == "true")
            } else {
                LauncherController.shared.show(tool == .schedule ? .schedule : .timers)
            }
        }
        if url.host == "preferences" { LauncherController.shared.showSettings() }
        if url.host == "snippets" { LauncherController.shared.show(.snippets) }
        if url.host == "dictation" { LauncherController.shared.show(.dictation) }
        if url.host == "resize" {
            func measure(_ s: String?) -> WMMeasure? {
                guard let s else { return nil }
                if s.hasSuffix("%"), let n = Double(s.dropLast()) { return .percent(n) }
                return Double(s).map(WMMeasure.points)
            }
            var p = WMPlacement(
                width: measure(args["width"]), height: measure(args["height"]),
                anchor: WMAnchor(rawValue: args["anchor"] ?? "center") ?? .center, useGaps: false)
            if let x = measure(args["x"]) { p.offsetX = x }
            if let y = measure(args["y"]) { p.offsetY = y }
            let c = WMCommand(id: "temporary", name: "Custom placement", placement: p)
            var validation = WMConfiguration()
            validation.commands = [c]
            do {
                _ = try validation.validated()
                // A malformed explicit dimension must not silently become "keep size".
                guard args["width"] == nil || p.width != nil, args["height"] == nil || p.height != nil,
                    args["x"] == nil || measure(args["x"]) != nil, args["y"] == nil || measure(args["y"]) != nil
                else { throw WMValidationError(message: "Invalid size or offset in window link.") }
                execute(command: c)
            } catch { showFeedback(error.localizedDescription) }
        }
    }
}
