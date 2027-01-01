import Combine
import Foundation

enum SearchSource: String, CaseIterable, Codable, Identifiable {
    // Decode retired values in version-one files, but never offer them in search.
    case applications, windows, layouts, calculator, links, google, tools, snippets, appearance
    static let allCases: [Self] = [.applications, .calculator, .links, .google, .tools, .snippets]
    var id: String { rawValue }
    var title: String {
        switch self {
        case .windows: return "Window commands"
        case .layouts: return "Saved layouts"
        case .links: return "Web addresses"
        case .google: return "Google lookups"
        case .tools: return "Timers, dictation and system appearance"
        default: return rawValue.capitalized
        }
    }
    var symbol: String {
        switch self {
        case .applications: return "square.grid.2x2"
        case .windows: return "rectangle.split.2x1"
        case .layouts: return "rectangle.3.group"
        case .calculator: return "plus.forwardslash.minus"
        case .links: return "link"
        case .google: return "globe"
        case .tools: return "wrench.and.screwdriver"
        case .snippets: return "text.quote"
        case .appearance: return "circle.lefthalf.filled"
        }
    }
}

enum MenuCommand: String, Codable, CaseIterable, Identifiable {
    case launcher, switcher, dictate, snippets, schedule, timers, windows, placements, shortcuts, retry, settings,
        quit
    var id: String { rawValue }
    var label: String {
        switch self {
        case .launcher: return "Open Switcharoo"
        case .switcher: return "Switch Windows"
        case .windows: return "Window Management…"
        case .placements: return "Placements and Layouts"
        case .shortcuts: return "Toggle Window Shortcuts"
        case .retry: return "Retry Shortcuts"
        case .schedule: return "My Schedule"
        case .settings: return "Settings…"
        case .quit: return "Quit Switcharoo"
        default: return rawValue.capitalized
        }
    }
}

enum WidgetKind: String, Codable, CaseIterable {
    // Keep existing note widgets readable while retiring the creation option.
    case clock, date, batteries, timers, music, text
    static let allCases: [Self] = [.clock, .date, .batteries, .timers, .music]
}
enum PanelMotion: String, Codable, CaseIterable {
    case instant, fade, smooth, glide, haze
    var duration: Double {
        switch self {
        case .instant: return 0
        case .fade: return 0.13
        case .smooth: return 0.21
        case .glide: return 0.24
        case .haze: return 0.18
        }
    }
    var exitDuration: Double { duration * 0.58 }
    var initialScale: CGFloat { self == .smooth ? 0.982 : 1 }
    var travel: CGFloat { self == .glide ? 9 : 0 }
    var blurRadius: CGFloat { self == .haze ? 4 : 0 }
    var next: Self {
        let modes = Self.allCases
        return modes[((modes.firstIndex(of: self) ?? 0) + 1) % modes.count]
    }
    func progress(_ fraction: Double) -> Double {
        let t = min(1, max(0, fraction))
        switch self {
        case .instant: return 1
        case .fade: return t
        case .glide: return 1 - pow(1 - t, 4)
        case .smooth, .haze: return t * t * (3 - 2 * t)
        }
    }
}

enum CornerStyle: String, Codable, CaseIterable {
    case rounded, soft, flat
    var radius: CGFloat {
        switch self {
        case .rounded: return 25
        case .soft: return 17
        case .flat: return 11
        }
    }
    var next: Self {
        switch self {
        case .rounded: return .soft
        case .soft: return .flat
        case .flat: return .rounded
        }
    }
}
enum WidgetStyle: String, Codable, CaseIterable {
    case compact, standard, large
    var size: CGSize {
        switch self {
        case .compact: return CGSize(width: 160, height: 44)
        case .standard: return CGSize(width: 204, height: 78)
        case .large: return CGSize(width: 248, height: 116)
        }
    }
}

struct ClockWidget: Codable, Equatable, Identifiable {
    var id = UUID()
    static let systemZone = "system"
    var zone: String
    func resolvedZone(local: TimeZone) -> TimeZone {
        if kind == .date || zone == Self.systemZone { return local }
        return TimeZone(identifier: zone) ?? local
    }
    var label: String
    var x = 0.5
    var y = 0.8
    var display: UInt32 = 0
    var kind: WidgetKind?
    var background: Bool?
    var alwaysVisible: Bool?
    var style: WidgetStyle?
    var layout: WidgetStyle { style ?? .standard }
    var size: CGSize {
        guard kind == .music else { return layout.size }
        let height: CGFloat = layout == .compact ? 44 : layout == .large ? 58 : 50
        return CGSize(width: layout.size.width, height: height)
    }
    var hasBackground: Bool { background ?? true }
    func visible(launcher: Bool) -> Bool { launcher || alwaysVisible == true }
    func frame(in area: CGRect) -> CGRect {
        LauncherPlacement.clamp(
            CGRect(
                x: area.minX + x * area.width - size.width / 2,
                y: area.minY + y * area.height - size.height / 2,
                width: size.width, height: size.height),
            to: area)
    }
}

enum LauncherScope: String {
    case main = "Search", files = "Files", snippets = "Snippets"
    var symbol: String {
        switch self {
        case .main: return "magnifyingglass"
        case .files: return "folder"
        case .snippets: return "text.quote"
        }
    }
}

struct WorkspaceConfiguration: Codable, Equatable {
    var version = 1
    var sources = SearchSource.allCases
    var showTime = false
    var barClockStyle: WidgetStyle?
    var showTimers: Bool?
    var cornerInfill: Bool?
    var fullLauncher: Bool?
    var filesMode: Bool?
    var snippetsMode: Bool?
    var fileContents: Bool?
    var relatedFiles: Bool?
    var launcherScopes: [LauncherScope] {
        var modes: [LauncherScope] = [.main]
        if filesMode != false { modes.append(.files) }
        if snippetsMode == true { modes.append(.snippets) }
        return modes
    }
    var saveDictations: Bool?
    var pushToTalk: Bool?
    var voiceFeedback: Bool?
    var liveDictation: Bool?
    var voiceTrailingSpace: Bool?
    var restoreVoiceClipboard: Bool?
    var copyVoiceOnly: Bool?
    var corners: CornerStyle?
    var radius: Double?
    var motion: PanelMotion?
    var cornerRadius: Double { radius ?? Double((corners ?? .rounded).radius) }
    static func roundedRadius(_ value: Double) -> Double { min(36, max(0, value.rounded())) }

    var position: LauncherPosition?
    var menu = MenuCommand.allCases
    var hiddenBar: Bool?
    // Hide Schedule without removing it from the user's saved order.
    var visibleMenu: [MenuCommand] { menu.filter { $0 != .schedule } }
    mutating func moveMenuItem(_ item: MenuCommand, by offset: Int) {
        let slots = menu.indices.filter { menu[$0] != .schedule }
        guard let index = slots.firstIndex(where: { menu[$0] == item }),
            slots.indices.contains(index + offset) else { return }
        menu.swapAt(slots[index], slots[index + offset])
    }
    var clocks: [ClockWidget] = []
    func validate() throws {
        if let radius, !(0...36).contains(radius) {
            throw WorkspaceError("Choose a corner radius from 0 to 36 points.")
        }
        if let position, !(0...1).contains(position.centerX) || !(0...1).contains(position.top) {
            throw WorkspaceError("Keep the launcher on the display.")
        }
        guard version == 1, Set(sources).count == sources.count, Set(menu).count == menu.count,
            clocks.count <= 12, Set(clocks.map(\.id)).count == clocks.count
        else {
            throw WorkspaceError("Check the version, duplicate entries and 12-widget limit.")
        }
        for clock in clocks {
            guard clock.zone == ClockWidget.systemZone || TimeZone(identifier: clock.zone) != nil, (1...36).contains(clock.label.count),
                (0...1).contains(clock.x), (0...1).contains(clock.y)
            else {
                throw WorkspaceError("Use a valid time zone, a short label and coordinates from 0 to 1.")
            }
        }
    }
}

struct Snippet: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = ""
    var text = ""
    var valid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.count <= 100
            && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.utf8.count <= 512_000
    }
}

struct WorkspaceError: LocalizedError {
    var errorDescription: String?
    init(_ description: String) { errorDescription = description }
}

/// Keep prompt contents out of the agent-editable preferences document.
/// A bad file is never overwritten by a preference change.
final class Workspace: ObservableObject {
    static let shared = Workspace(
        directory: CommandLine.arguments.count == 1
            || !CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("--") }) ? folder : nil)
    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("switcharoo", isDirectory: true)
    let directory: URL?
    @Published private(set) var config = WorkspaceConfiguration()
    @Published private(set) var snippets: [Snippet] = []
    @Published var issue = ""
    private var lastData: [String: Data] = [:]
    // Only commit on mouse-up. While dragging, SwiftUI reads this transient value.
    @Published var previewRadius: Double?
    var currentRadius: Double { previewRadius ?? config.cornerRadius }
    func setRadius(_ value: Double) {
        previewRadius = nil
        edit { $0.radius = WorkspaceConfiguration.roundedRadius(value) }
    }
    func usePreset(_ preset: CornerStyle) {
        previewRadius = nil
        edit { cfg in
            cfg.corners = preset
            cfg.radius = nil
        }
    }
    static let preferences = "workspace.json"
    static let prompts = "snippets.json"
    init(directory: URL?) {
        self.directory = directory
        reload()
    }
    static func read(_ url: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let bytes = try file.read(upToCount: 8_000_001) ?? Data()
        guard bytes.count <= 8_000_000 else { throw WorkspaceError("File exceeds 8 MB.") }
        return bytes
    }
    static func decode(_ bytes: Data) throws -> WorkspaceConfiguration {
        var value = try JSONDecoder().decode(WorkspaceConfiguration.self, from: bytes)
        try value.validate()
        value.sources.removeAll { !SearchSource.allCases.contains($0) }
        return value
    }
    func reload() {
        guard let directory else { return }
        var problems: [String] = []
        for name in [Self.preferences, Self.prompts] {
            do {
                let data = try Self.read(directory.appendingPathComponent(name))
                if name == Self.preferences {
                    let value = try data.map(Self.decode) ?? WorkspaceConfiguration()
                    if config != value { config = value }
                } else {
                    let items = try data.map { try JSONDecoder().decode([Snippet].self, from: $0) } ?? []
                    try validate(items)
                    if snippets != items { snippets = items }
                }
                lastData[name] = data
            } catch { problems.append(name + " · " + error.localizedDescription) }
        }
        issue = problems.joined(separator: "\n")
    }
    private func validate(_ items: [Snippet]) throws {
        guard items.allSatisfy(\.valid), Set(items.map(\.id)).count == items.count else {
            throw WorkspaceError(
                "Each snippet needs a unique ID, a title up to 100 characters and text up to 512 KB.")
        }
    }
    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }
    private func save<T: Encodable>(_ value: T, name: String) throws {
        guard let directory else { return }
        let data = try Self.encode(value)
        guard data.count <= 8_000_000 else { throw WorkspaceError("File exceeds 8 MB.") }
        let url = directory.appendingPathComponent(name)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        guard try Self.read(url) == lastData[name] else {
            throw WorkspaceError("File changed or could not be read. Reload before saving.")
        }
        try data.write(to: url, options: .atomic)
        lastData[name] = data
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    @discardableResult func edit(_ change: (inout WorkspaceConfiguration) -> Void) -> Bool {
        var next = config
        change(&next)
        do {
            try next.validate()
            try save(next, name: Self.preferences)
            config = next
            issue = ""
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }
    @discardableResult func update(_ item: Snippet, remove: Bool = false) -> Bool {
        var items = snippets.filter { $0.id != item.id }
        if !remove { items.insert(item, at: 0) }
        do {
            try validate(items)
            try save(items, name: Self.prompts)
            snippets = items
            issue = ""
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }
}

enum PasteIntent {
    static func isDocument(_ text: String) -> Bool {
        text.utf8.count > 400 || text.contains(where: \.isNewline) || text.hasPrefix("# ") || text.hasPrefix("* ") || text.hasPrefix("#+")
    }
}

extension Workspace {
    @discardableResult func addWidget(
        _ kind: WidgetKind, label: String = "", zone: String = ClockWidget.systemZone, display: UInt32 = 0,
        background: Bool = true, always: Bool = false, style: WidgetStyle = .standard, area: CGRect? = nil, avoiding: CGRect? = nil
    ) -> Bool {
        let city = zone == ClockWidget.systemZone ? "Local" :
            zone.split(separator: "/").last.map { String($0).replacingOccurrences(of: "_", with: " ") } ?? "Local"
        guard WidgetKind.allCases.contains(kind) else { return false }
        let name = label.isEmpty ? (kind == .clock ? city : kind.rawValue.capitalized) : label
        return edit { cfg in
            let n = cfg.clocks.count
            var widget = ClockWidget(
                zone: zone, label: name, x: n < 6 ? 0.84 : 0.16,
                y: 0.85 - Double(n % 6) * 0.14, display: display, kind: kind, background: background,
                alwaysVisible: always, style: style)
            if let area, let avoiding {
                let occupied =
                    cfg.clocks.filter { $0.display == 0 || $0.display == display }.map { $0.frame(in: area) } + [
                        avoiding
                    ]
                // Prefer the nearest empty space under the bar, then search above and alongside it.
                let candidates = (1...12).flatMap { row -> [CGPoint] in
                    let dy = (avoiding.height + widget.size.height) / 2 + 20 + Double(row - 1) * (widget.size.height + 20)
                    let dx = widget.size.width + 20
                    return [avoiding.midX, avoiding.midX - dx, avoiding.midX + dx].flatMap { x in
                        [CGPoint(x: x, y: avoiding.midY - dy), CGPoint(x: x, y: avoiding.midY + dy)]
                    }
                }
                for center in candidates {
                    var candidate = widget
                    candidate.x = (center.x - area.minX) / area.width
                    candidate.y = (center.y - area.minY) / area.height
                    let frame = candidate.frame(in: area)
                    if occupied.allSatisfy({ !$0.intersects(frame.insetBy(dx: -8, dy: -8)) }) {
                        widget.x = (frame.midX - area.minX) / area.width
                        widget.y = (frame.midY - area.minY) / area.height
                        break
                    }
                }
            }
            cfg.clocks.append(widget)
        }
    }
}
