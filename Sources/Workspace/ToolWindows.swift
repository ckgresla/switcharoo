import AppKit
import SwiftUI

// Each tool owns its view and state; the host owns native window behavior.
// Additional tools register here without changing the window switcher or AX engine.
enum SwitcharooTool: String, CaseIterable, Identifiable {
    case schedule, timer
    var id: String { rawValue }
    var title: String { self == .schedule ? "My Schedule" : "Timers" }
    var symbol: String { self == .schedule ? "calendar" : "timer" }
    var keywords: String { self == .schedule ? "calendar agenda meetings my schedule" : "timer countdown focus" }
}

enum ToolStyle {
    static func background(_ scheme: ColorScheme) -> Color { Color(white: scheme == .dark ? 0.137 : 1) }
    static func secondary(_ scheme: ColorScheme) -> Color { Color(white: scheme == .dark ? 0.65 : 0.43) }
    static func raised(_ scheme: ColorScheme) -> Color { Color(white: scheme == .dark ? 0.17 : 0.965) }
    static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .white : .black
    }
}
struct ToolButton: ButtonStyle {
    var prominent = false
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(SwitcharooTypography.ui(size: 13, weight: .medium))
            .padding(.horizontal, 14).padding(.vertical, 9)
            .foregroundStyle(prominent ? (scheme == .dark ? Color.black : .white) : .primary)
            .background(
                prominent ? (scheme == .dark ? Color.white : Color(white: 0.15)) : ToolStyle.raised(scheme),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

final class ToolWindowHost: NSObject, NSWindowDelegate {
    static let shared = ToolWindowHost()
    private var windows: [SwitcharooTool: NSWindow] = [:]
    private var readers: [NSWindow] = []

    func openExplorer(_ session: ExplorerModel) {
        let window = makeExplorer(session)
        NSApp.activate(ignoringOtherApps: true)
        window.revealWindow(key: true)
    }

    func makeExplorer(_ session: ExplorerModel) -> ExplorerWindow {
        let area = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let window = ExplorerWindow(contentRect: ExplorerGeometry.frame(in: area, key: "explorer.window"),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        session.detached = true
        session.close = { [weak window] in window?.performClose(nil) }
        session.detach = nil
        window.session = session
        window.title = "Switcharoo · File Explorer"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.contentMinSize = ExplorerGeometry.minimum
        window.collectionBehavior = [.fullScreenPrimary]
        let host = NSHostingView(rootView: ExplorerView(model: session, back: nil))
        host.sizingOptions = []
        window.contentView = host
        window.center()
        readers.append(window)
        return window
    }

    func openReader(_ source: String) {
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 720, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Text"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.minSize = .init(width: 360, height: 250)
        window.collectionBehavior = [.fullScreenPrimary]
        let content = NSHostingView(rootView: ReaderBody(source: source))
        content.sizingOptions = []
        window.contentView = content
        window.center()
        readers.append(window)
        NSApp.activate(ignoringOtherApps: true)
        window.revealWindow(key: true)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender.presentation.closing { return false }
        guard sender.isVisible, PanelMotion.current != .instant,
            !sender.styleMask.contains(.fullScreen) else { return true }
        sender.presentation.run(sender, entering: false, style: .current) { [weak sender] in sender?.close() }
        return false
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard let window = notification.object as? ExplorerWindow, !window.styleMask.contains(.fullScreen) else { return }
        ExplorerGeometry.save(window.contentLayoutRect.size, key: "explorer.window")
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow { readers.removeAll { $0 === window } }
    }

    func show(_ tool: SwitcharooTool, fullscreen: Bool = false, preview: Bool = false) {
        let window: NSWindow
        if let existing = windows[tool] {
            window = existing
        } else {
            window = NSWindow(
                contentRect: .init(x: 0, y: 0, width: tool == .timer ? 600 : 940, height: tool == .timer ? 410 : 740),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.title = tool.title
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.minSize = tool == .timer ? .init(width: 530, height: 390) : .init(width: 640, height: 500)
            window.collectionBehavior = [.fullScreenPrimary]
            if !preview { window.setFrameAutosaveName("Switcharoo.tool.\(tool.id)") }
            window.delegate = self
            window.toolbarStyle = .unified
            switch tool {
            case .schedule:
                window.contentView = NSHostingView(
                    rootView: ScheduleView(model: preview ? ScheduleModel.preview() : .shared))
            case .timer:
                window.contentView = NSHostingView(
                    rootView: CountdownView(model: preview ? CountdownModel.sample() : .shared))
            }
            if window.frame.origin == .zero { window.center() }
            windows[tool] = window
        }
        window.deminiaturize(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.revealWindow(key: true)
        if fullscreen && !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
    }
    func nativeWindow(_ id: CGWindowID?) -> NSWindow? {
        let available = Array(windows.values) + readers
        if let id { return available.first { $0.windowNumber == Int(id) && ($0.isVisible || $0.isMiniaturized) } }
        return available.first { $0.isKeyWindow || $0.isMainWindow }
    }
    func snapshot(_ tool: SwitcharooTool, to url: URL, dark: Bool) {
        show(tool, preview: true)
        windows[tool]?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let view = self?.windows[tool]?.contentView,
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }
}

/// nil appearance deliberately preserves AppKit's live system inheritance.
enum SwitcharooAppearance: String, CaseIterable {
    case system, light, dark
    var title: String { rawValue.capitalized }
    static var saved: Self {
        Self(rawValue: UserDefaults.standard.string(forKey: "appearance.mode") ?? "system") ?? .system
    }
    func apply() {
        NSApp.appearance = self == .system ? nil : NSAppearance(named: self == .dark ? .darkAqua : .aqua)
    }
    func save() {
        UserDefaults.standard.set(rawValue, forKey: "appearance.mode")
        apply()
    }
}
