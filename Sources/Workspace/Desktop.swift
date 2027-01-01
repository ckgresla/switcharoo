import AppKit
import Combine
import SwiftUI

struct BarTime: View {
    @ObservedObject private var system = SystemTime.shared
    var style: WidgetStyle = .standard
    var body: some View {
        TimelineView(.everyMinute) { context in
            Group {
                switch style {
                case .compact: Text(context.date, style: .time)
                case .standard: Text(context.date, format: .dateTime.weekday(.abbreviated).hour().minute())
                case .large:
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(context.date, style: .time)
                        Text(context.date, format: .dateTime.month().day()).font(.system(size: 10))
                    }
                }
            }.environment(\.timeZone, system.zone)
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
    var expanded = false
    var toggle: () -> Void = {}
    var music: NowPlaying = .shared
    @Environment(\.colorScheme) private var scheme
    private var layout: WidgetStyle { clock.layout }
    private var large: Bool { layout == .large }
    private var compact: Bool { layout == .compact }
    var body: some View {
        if clock.kind == .music {
            MusicCard(player: music, clock: clock, expanded: expanded, toggle: toggle)
        } else { regular }
    }
    @ViewBuilder private var regular: some View {
        let zone = clock.resolvedZone(local: system.zone)
        let radius: CGFloat = compact ? 22 : large ? 24 : 19
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 3) {
                switch clock.kind ?? .clock {
                case .clock:
                    if !compact { Text(clock.label).font(.system(size: 13)).opacity(0.72).lineLimit(1) }
                    let format = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: zone)
                    if large {
                        Text(context.date.formatted(format)).font(.system(size: 36, weight: .medium)).monospacedDigit()
                        Text(context.date, format: .dateTime.weekday(.wide).month().day())
                            .font(.system(size: 13)).opacity(0.72)
                    } else { TimeAnswer(value: context.date.formatted(format)) }
                case .date:
                    if !compact { Text(context.date, format: .dateTime.weekday(.wide)).font(.system(size: 13)).opacity(0.72) }
                    Text(context.date, format: compact ? .dateTime.weekday().month().day() : .dateTime.month(.wide).day())
                        .font(.system(size: compact ? 15 : large ? 29 : 21, weight: .medium))
                    if large { Text(context.date, format: .dateTime.year()).font(.system(size: 13)).opacity(0.72) }
                case .batteries: BatteryWidget(layout: layout)
                case .timers: TimerWidget(model: .shared, layout: layout)
                case .music: EmptyView()
                case .text: Text(clock.label).font(.system(size: 17, weight: .medium)).lineLimit(2)
                }
            }.lineLimit(1).minimumScaleFactor(0.65).environment(\.timeZone, zone)
        }.padding(.horizontal, compact ? 12 : 18)
            .frame(width: layout.size.width, height: layout.size.height, alignment: compact ? .center : .leading)
            .foregroundStyle(clock.hasBackground ? Color.primary : .white)
            .shadow(color: clock.hasBackground ? .clear : .black.opacity(0.85), radius: 1, y: 1)
            .background(clock.hasBackground ? ToolStyle.background(scheme) : .clear, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(.primary.opacity(clock.hasBackground ? 0.1 : 0)))
    }
}

private final class ClockPanel: NSPanel {
    let id: UUID
    private(set) var widget: ClockWidget
    private let guides = LauncherGuides()
    private var anchor: (mouse: CGPoint, origin: CGPoint)?
    private var expanded = false
    var moving: Bool { anchor != nil }
    init(_ clock: ClockWidget) {
        id = clock.id
        widget = clock
        super.init(
            contentRect: .init(origin: .zero, size: clock.size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: face)
        host.sizingOptions = []
        contentView = host
    }
    private var face: ClockFace {
        ClockFace(clock: widget, expanded: expanded, toggle: { [weak self] in self?.toggleMusic() })
    }
    private func toggleMusic() {
        guard widget.kind == .music, let area = screen?.visibleFrame else { return }
        expanded.toggle()
        (contentView as? NSHostingView<ClockFace>)?.rootView = face
        render(widget, area: area)
        presentation.run(self, entering: true, style: .current)
    }
    func render(_ clock: ClockWidget, area: CGRect) {
        let resized = widget.layout != clock.layout
        if clock != widget {
            widget = clock
            if clock.kind != .music { expanded = false }
            (contentView as? NSHostingView<ClockFace>)?.rootView = face
        }
        let collapsed = clock.frame(in: area)
        let size = MusicCard.openSize
        let target = expanded ? LauncherPlacement.clamp(
            CGRect(x: collapsed.midX - size.width / 2, y: collapsed.midY - size.height / 2,
                   width: size.width, height: size.height), to: area) : collapsed
        hasShadow = expanded || clock.hasBackground
        if target != frame { setFrame(target, display: true) }
        if resized && presented { presentation.run(self, entering: true, style: .current) }
    }
    override func sendEvent(_ event: NSEvent) {
        if expanded && event.type != .rightMouseDown {
            super.sendEvent(event)
            return
        }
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
        } else if event.type == .leftMouseUp, let origin = anchor {
            guides.hide()
            if widget.kind == .music, hypot(NSEvent.mouseLocation.x - origin.mouse.x,
                                            NSEvent.mouseLocation.y - origin.mouse.y) < 4 {
                anchor = nil
                toggleMusic()
                return
            }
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
                for style in WidgetStyle.allCases {
                    let item = menu.addItem(withTitle: style.rawValue.capitalized, action: #selector(selectStyle(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = style
                    item.state = widget.layout == style ? .on : .off
                }
                menu.addItem(.separator())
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
    @objc private func selectStyle(_ sender: NSMenuItem) {
        guard let style = sender.representedObject as? WidgetStyle else { return }
        update { $0.style = style }
    }
    @objc private func toggleBackground() { update { $0.background = !$0.hasBackground } }
    @objc private func toggleAlways() { update { $0.alwaysVisible = $0.alwaysVisible != true } }
    @objc private func removeClock() { Workspace.shared.edit { $0.clocks.removeAll { $0.id == id } } }
}

final class Desktop: NSObject {
    static let shared = Desktop()
    private var launcherVisible = false
    private let infill = CornerInfill()
    func setLauncherVisible(_ visible: Bool) {
        guard launcherVisible != visible else { return }
        launcherVisible = visible
        NowPlaying.shared.configure(Workspace.shared.config.clocks, launcher: visible)
        PowerLevels.shared.setVisible(Workspace.shared.config.clocks.contains { $0.kind == .batteries && $0.visible(launcher: visible) })
        for clock in Workspace.shared.config.clocks {
            if clock.visible(launcher: visible) {
                panels[clock.id]?.revealWindow()
            } else {
                panels[clock.id]?.dismissWindow()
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
        infill.update(enabled: config.cornerInfill == true)
        NowPlaying.shared.configure(config.clocks, launcher: launcherVisible)
        PowerLevels.shared.setVisible(config.clocks.contains { $0.kind == .batteries && $0.visible(launcher: launcherVisible) })
        if config.visibleMenu.isEmpty && config.hiddenBar != true {
            if let status { NSStatusBar.system.removeStatusItem(status) }
            status = nil
        } else {
            if status == nil {
                status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                status?.autosaveName = "SwitcharooMenu"
                // An unexpected exit can leave AppKit's saved visibility off.
                status?.isVisible = true
                status?.button?.toolTip = "Switcharoo"
                if let url = Bundle.main.url(forResource: "MenuKangaroo", withExtension: "png"),
                   let logo = NSImage(contentsOf: url) {
                    logo.size = NSSize(width: 18, height: 18)
                    logo.isTemplate = true
                    logo.accessibilityDescription = "Switcharoo"
                    status?.button?.image = logo
                } else { status?.button?.title = "S" }
            }
            let menu = NSMenu()
            if config.hiddenBar == true {
                menu.addItem(withTitle: "Show All Menu Bar Icons", action: #selector(MenuShade.showAll),
                    keyEquivalent: "").target = MenuShade.shared
                if !config.visibleMenu.isEmpty { menu.addItem(.separator()) }
            }
            for action in config.visibleMenu {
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
            let restart = NSMenuItem(title: "Restart Switcharoo", action: #selector(MenuRecovery.restart),
                                     keyEquivalent: "")
            restart.target = MenuRecovery.shared
            let position = config.visibleMenu.last == .quit ? menu.numberOfItems - 1 : menu.numberOfItems
            if position > 0 { menu.insertItem(.separator(), at: position) }
            menu.insertItem(restart, at: position > 0 ? position + 1 : 0)
            status?.menu = menu
        }
        MenuShade.shared.configure(enabled: config.hiddenBar == true, menu: status)
        for (id, panel) in panels where !config.clocks.contains(where: { $0.id == id }) {
            if panel.presented { panel.dismissWindow { panel.close() } }
            else { panel.close() }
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
            panel.render(clock, area: area)
            if clock.visible(launcher: launcherVisible) {
                panel.revealWindow()
            } else {
                panel.dismissWindow()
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
