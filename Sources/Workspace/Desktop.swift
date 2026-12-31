import AppKit
import Combine
import SwiftUI

struct BarTime: View {
    @ObservedObject private var system = SystemTime.shared
    var body: some View {
        TimelineView(.everyMinute) { context in
            Text(context.date, format: .dateTime.weekday(.abbreviated).hour().minute()).environment(\.timeZone, system.zone)
                .monospacedDigit().font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
        }
    }
}

struct TimeAnswer: View {
    let value: String
    var body: some View {
        let parts = value.split(whereSeparator: \.isWhitespace)
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if parts.count == 2 && parts[1].allSatisfy(\.isLetter) {
                Text(parts[0])
                Text(parts[1]).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            } else {
                Text(value)
            }
        }.font(.system(size: 22, weight: .medium)).monospacedDigit().fixedSize()
    }
}

struct ClockFace: View {
    @ObservedObject private var system = SystemTime.shared
    var clock: ClockWidget
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 3) {
                switch clock.kind ?? .clock {
                case .clock:
                    Text(clock.label).font(.system(size: 13)).opacity(0.72).lineLimit(1)
                    let style = Date.FormatStyle(date: .omitted, time: .shortened,
                        timeZone: clock.resolvedZone(local: system.zone))
                    TimeAnswer(value: context.date.formatted(style))
                case .date:
                    Text(context.date, format: .dateTime.weekday(.wide)).font(.system(size: 13)).opacity(0.72)
                    Text(context.date, format: .dateTime.month(.wide).day()).font(
                        .system(size: 21, weight: .medium))
                case .batteries: BatteryWidget()
                case .timers: TimerWidget(model: .shared)
                case .text:
                    Text(clock.label).font(.system(size: 17, weight: .medium)).lineLimit(2)
                }
            }.environment(\.timeZone, clock.resolvedZone(local: system.zone))
        }.padding(.horizontal, 18).frame(width: 204, height: 78, alignment: .leading)
            .foregroundStyle(clock.hasBackground ? Color.primary : .white)
            .shadow(color: clock.hasBackground ? .clear : .black.opacity(0.85), radius: 2, y: 1)
            .background(
                clock.hasBackground ? ToolStyle.background(scheme) : .clear, in: RoundedRectangle(cornerRadius: 19)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 19).strokeBorder(.primary.opacity(clock.hasBackground ? 0.1 : 0)))
    }
}

private final class ClockPanel: NSPanel {
    let id: UUID
    private let guides = LauncherGuides()
    private var anchor: (mouse: CGPoint, origin: CGPoint)?
    var moving: Bool { anchor != nil }
    init(_ clock: ClockWidget) {
        id = clock.id
        super.init(
            contentRect: .init(x: 0, y: 0, width: 204, height: 78), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        contentView = NSHostingView(rootView: ClockFace(clock: clock))
    }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            anchor = (NSEvent.mouseLocation, frame.origin)
        } else if event.type == .leftMouseDragged, let anchor {
            guides.show()
            let point = NSEvent.mouseLocation
            setFrameOrigin(
                .init(
                    x: anchor.origin.x + point.x - anchor.mouse.x,
                    y: anchor.origin.y + point.y - anchor.mouse.y))
            guides.update(frame: frame, screen: screen)
        } else if event.type == .leftMouseUp, moving {
            guides.hide()
            anchor = nil
            guard let screen else { return }
            let area = screen.visibleFrame
            let frame = NSEvent.modifierFlags.contains(.option) ? LauncherPlacement.clamp(self.frame, to: area) : LauncherPlacement.snap(self.frame, to: area)
            setFrame(frame, display: true)
            Workspace.shared.edit { config in
                guard let i = config.clocks.firstIndex(where: { $0.id == id }) else { return }
                config.clocks[i].display = Desktop.displayID(screen)
                config.clocks[i].x = (frame.midX - area.minX) / area.width
                config.clocks[i].y = (frame.midY - area.minY) / area.height
            }
        } else if event.type == .rightMouseDown {
            let menu = NSMenu()
            if let widget = Workspace.shared.config.clocks.first(where: { $0.id == id }) {
                let background = menu.addItem(
                    withTitle: "Background", action: #selector(toggleBackground), keyEquivalent: "")
                background.target = self
                background.state = widget.hasBackground ? .on : .off
                let always = menu.addItem(
                    withTitle: "Always show", action: #selector(toggleAlways), keyEquivalent: "")
                always.target = self
                always.state = widget.alwaysVisible == true ? .on : .off
                menu.addItem(.separator())
            }
            menu.addItem(withTitle: "Remove Widget", action: #selector(removeClock), keyEquivalent: "").target =
                self
            NSMenu.popUpContextMenu(menu, with: event, for: contentView!)
        } else {
            super.sendEvent(event)
        }
    }
    private func update(_ change: (inout ClockWidget) -> Void) {
        Workspace.shared.edit { cfg in
            if let i = cfg.clocks.firstIndex(where: { $0.id == id }) { change(&cfg.clocks[i]) }
        }
    }
    @objc private func toggleBackground() { update { $0.background = !$0.hasBackground } }
    @objc private func toggleAlways() { update { $0.alwaysVisible = $0.alwaysVisible != true } }
    @objc private func removeClock() { Workspace.shared.edit { $0.clocks.removeAll { $0.id == id } } }
}

final class Desktop: NSObject {
    static let shared = Desktop()
    private var launcherVisible = false
    func setLauncherVisible(_ visible: Bool) {
        guard launcherVisible != visible else { return }
        launcherVisible = visible
        PowerLevels.shared.setVisible(Workspace.shared.config.clocks.contains { $0.kind == .batteries && $0.visible(launcher: visible) })
        for clock in Workspace.shared.config.clocks {
            if clock.visible(launcher: visible) {
                panels[clock.id]?.orderFrontRegardless()
            } else {
                panels[clock.id]?.orderOut(nil)
            }
        }
    }
    private var status: NSStatusItem?
    private var panels: [UUID: ClockPanel] = [:]
    private var subscriptions = Set<AnyCancellable>()
    static func displayID(_ screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
    func start() {
        WindowManager.shared.configurationDidChange = { [weak self] in self?.render(Workspace.shared.config) }
        Workspace.shared.$config.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] config in self?.render(config) }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.render(Workspace.shared.config) }.store(in: &subscriptions)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(reload),
            name: .init("systems.wafer.switcharoo.reload"), object: nil)
    }
    @objc private func reload() { DispatchQueue.main.async { Workspace.shared.reload() } }
    private func render(_ config: WorkspaceConfiguration) {
        PowerLevels.shared.setVisible(config.clocks.contains { $0.kind == .batteries && $0.visible(launcher: launcherVisible) })
        if config.menu.isEmpty {
            if let status { NSStatusBar.system.removeStatusItem(status) }
            status = nil
        } else {
            if status == nil { status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength) }
            status?.button?.image = NSImage(
                systemSymbolName: "rectangle.2.swap", accessibilityDescription: "Switcharoo")
            let menu = NSMenu()
            for action in config.menu {
                let item = menu.addItem(withTitle: action.label, action: #selector(run(_:)), keyEquivalent: "")
                if action == .placements {
                    let list = NSMenu()
                    let config = WindowManager.shared.configuration
                    for (name, id) in config.commands.filter(\.enabled).map({ ($0.name, $0.id) })
                        + config.scenes.map({ ($0.name, "scene:" + $0.id.uuidString) })
                    {
                        let entry = list.addItem(withTitle: name, action: #selector(place(_:)), keyEquivalent: "")
                        entry.target = self
                        entry.representedObject = id
                    }
                    item.submenu = list
                }
                if action == .shortcuts {
                    item.title =
                        WindowManager.shared.configuration.enabled
                        ? "Pause Window Shortcuts" : "Enable Window Shortcuts"
                }
                item.target = self
                item.representedObject = action
            }
            status?.menu = menu
        }
        for (id, panel) in panels where !config.clocks.contains(where: { $0.id == id }) {
            panel.close()
            panels[id] = nil
        }
        for clock in config.clocks {
            guard
                let screen = NSScreen.screens.first(where: { Self.displayID($0) == clock.display })
                    ?? NSScreen.main
            else { continue }
            let panel = panels[clock.id] ?? ClockPanel(clock)
            panels[clock.id] = panel
            guard !panel.moving else { continue }
            let area = screen.visibleFrame
            panel.hasShadow = clock.hasBackground
            panel.contentView = NSHostingView(rootView: ClockFace(clock: clock))
            panel.setFrame(clock.frame(in: area), display: true)
            if clock.visible(launcher: launcherVisible) {
                panel.orderFrontRegardless()
            } else {
                panel.orderOut(nil)
            }
        }
    }
    @objc private func place(_ item: NSMenuItem) {
        if let id = item.representedObject as? String { WindowManager.shared.executeAction(id) }
    }
    @objc private func run(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? MenuCommand else { return }
        let launcher = LauncherController.shared
        switch action {
        case .launcher: launcher.show()
        case .switcher: (NSApp.delegate as? App)?.show(startReversed: false)
        case .windows: launcher.showSettings(); launcher.model.openSection("Window Management")
        case .placements: break
        case .retry: WindowManager.shared.retryShortcuts()
        case .shortcuts: WindowManager.shared.toggleShortcuts()
        case .dictate: launcher.toggleDictation()
        case .snippets: launcher.show(.snippets)
        case .schedule: launcher.show(.schedule)
        case .timers: launcher.show(.timers)
        case .settings: launcher.showSettings()
        case .quit: NSApp.terminate(nil)
        }
    }
}
