import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

enum LauncherRoute: Equatable {
    case search, settings, schedule, timers, windowControls, calculator, reader, snippets, dictation
    case lookup(GoogleLookup)
    var isLookup: Bool { if case .lookup = self { return true }; return false }
    var title: String {
        switch self {
        case .lookup(let lookup): return lookup.service
        case .search: return "Switcharoo"
        case .settings: return "Settings"
        case .schedule: return "My Schedule"
        case .timers: return "Timers"
        case .windowControls: return "Window controls"
        case .calculator: return "Calculator"
        case .reader: return "Text"
        case .snippets: return "Snippets"
        case .dictation: return "Voice Transcription"
        }
    }
    var tool: SwitcharooTool? { self == .schedule ? .schedule : self == .timers ? .timer : nil }
}
struct LauncherResult: Identifiable {
    enum Action {
        case snippet(UUID)
        case openURL(URL)
        case application(LaunchableApplication)
        case route(LauncherRoute)
        case command(String)
        case toggleSystemAppearance
        case appearance(SwitcharooAppearance)
    }
    var id: String
    var title: String
    var detail: String
    var symbol: String
    var keywords = ""
    var action: Action
}
let launcherPreferences = LauncherPreferences(
    defaults:
        CommandLine.arguments.dropFirst().contains { $0.hasPrefix("--") }
        ? UserDefaults(suiteName: "switcharoo.launcher-preview")! : .standard)
final class LauncherModel: ObservableObject {
    @Published var query = "" { didSet { queryRevision &+= 1 } }
    private var queryRevision = 0
    @Published var document = ""
    @Published var settingsSection = "General"
    @Published var settingsFilter = ""
    @Published var filterPinned = false
    var settingsHeight: CGFloat {
        switch settingsSection {
        case "Layout": return LauncherPlacement.barSize.height
        case "Voice": return 614
        case "Vocabulary": return 492
        case "Shortcuts": return 330
        case "Advanced": return 366
        case "Search": return 506
        default: return 628
        }
    }
    var editingLayout: Bool { route == .settings && settingsSection == "Layout" }
    @Published var addingWidget = false
    @Published var snippetEditor = false
    func openSection(_ name: String) {
        settingsFilter = ""
        addingWidget = false
        filterPinned = false
        settingsSection = name
        focusGeneration += 1
        didChangeRoute?()
    }
    @Published var draft = Snippet()
    @Published var staged = false
    func editSnippet(_ text: String) {
        draft = Snippet(title: String(text.split(whereSeparator: \.isNewline).first?.prefix(55) ?? ""), text: text)
        snippetEditor = true
        navigate(.snippets)
    }
    func stage(_ text: String) {
        guard text.utf8.count <= 2_000_000 else {
            message = "Text accepts up to 2 MB."
            return
        }
        document = text
        staged = true
        let title = text.prefix(120).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        query = String((title.lowercased().hasPrefix("#+title:") ? String(title.dropFirst(8)) : title).drop(while: { $0 == "#" || $0 == "*" || $0.isWhitespace }).prefix(72))
        if query.isEmpty { query = "Pasted document" }
        selectedID = "reader"
        LauncherController.shared.calculator.update("")
        didChangeRoute?()
    }
    func clearDocument() {
        document = ""
        if staged {
            staged = false
            query = ""
        }
    }
    func updateQuery(_ text: String) {
        if staged { clearDocument() }
        query = text
    }
    private lazy var lookupCache = (query: "", result: Optional<GoogleLookup>.none)
    var lookup: GoogleLookup? {
        guard !staged, Workspace.shared.config.sources.contains(.google) else { return nil }
        if lookupCache.query != query { lookupCache = (query, GoogleLookup.parse(query)) }
        return lookupCache.result
    }
    enum Intent { case search, calculator, document, web, google }
    func intent(answer: Bool) -> Intent {
        if staged { return .document }
        let sources = Workspace.shared.config.sources
        if lookup != nil { return .google }
        if sources.contains(.links),
            LauncherSearch.webURL(query.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
        {
            return .web
        }
        if sources.contains(.calculator), answer || isNow { return .calculator }
        return .search
    }
    var isNow: Bool {
        !staged && Workspace.shared.config.sources.contains(.calculator)
            && ["now", "time"].contains(query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
    func hasInlineResult(_ calculator: CalculatorModel) -> Bool {
        switch intent(answer: calculator.hasContent) {
        case .document, .web, .google: return true
        case .calculator: return isNow
        case .search: return false
        }
    }
    func searchHeight(_ calculator: CalculatorModel, count: Int) -> CGFloat {
        if hasInlineResult(calculator) { return 0 }
        if calculator.hasContent { return 148 }
        if !showingCommands && query.isEmpty || count == 0 && calculator.pending { return 0 }
        return CGFloat(min(8, max(1, count)) * 40 + 68)
    }
    var calculatorQuery: String {
        guard !staged, lookup == nil, Workspace.shared.config.sources.contains(.calculator),
            query.utf8.count <= 1600, LauncherSearch.webURL(query) == nil
        else { return "" }
        return query
    }
    private var cachedSources: [SearchSource] = []
    private var cachedSnippets: [Snippet] = []
    @Published var actionItem: LauncherResult?
    @Published var showingPinPicker = false
    func pinCandidates(apps: [LaunchableApplication], config: WMConfiguration) -> [LauncherResult] {
        prepareResults(apps: apps, config: config)
        return cachedRanked
    }
    var selectedVisibleResult: LauncherResult? {
        guard showingCommands || !query.isEmpty else { return nil }
        return results(apps: ApplicationCatalog.shared.applications, config: WindowManager.shared.configuration)
            .first { $0.id == selectedID }
    }
    static var barContext: LauncherResult {
        .init(
            id: "launcher-bar", title: "Switcharoo", detail: "Launcher", symbol: "rectangle",
            action: .route(.search))
    }
    func openActions() { actionItem = selectedVisibleResult ?? Self.barContext }
    func handleShortcut(_ event: NSEvent) -> Bool {
        guard route == .search, !showingPinPicker, actionItem == nil else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command && key == "v", let value = NSPasteboard.general.string(forType: .string),
            PasteIntent.isDocument(value)
        {
            stage(value)
            return true
        }
        if flags == [.command, .shift] && key == "d" {
            navigate(.dictation)
            Dictation.shared.scan(start: true)
            return true
        }
        if flags == .command && key == "k" && !LauncherController.shared.calculator.hasContent {
            openActions()
            return true
        }
        let calculator = LauncherController.shared.calculator
        if calculator.hasContent {
            guard calculator.canCopy, calculator.evaluatedQuery == query, let answer = calculator.answer else {
                return false
            }
            if key == "c" && (flags == [.command, .option] || flags == [.command, .option, .shift]) {
                calculator.copy(raw: !flags.contains(.shift), includeQuery: flags.contains(.shift))
                clearSubmittedQuery()
                LauncherController.shared.dismiss(restoreFocus: true)
                return true
            }
            if key == "\r" && flags == .command {
                clearSubmittedQuery()
                TextDelivery.insert(answer.value)
                return true
            }
            return false
        }
        guard let selected = selectedVisibleResult else { return false }
        if let action = LauncherItemAction.actions(for: selected, model: self).first(where: {
            $0.key == key && $0.modifiers == flags && $0.enabled
        }) {
            action.run()
            return true
        }
        return false
    }
    @Published var showingCommands = launcherPreferences.commandsOpen {
        didSet { launcherPreferences.commandsOpen = showingCommands }
    }
    @Published var expandsUpward = false
    @Published var usage: LauncherUsage = {
        var stored = launcherPreferences.usage
        stored.pinned.removeAll { ["calculator-history", "calculator-settings"].contains($0) }
        return stored
    }()
    { didSet { cachedConfig = nil } }
    func saveUsage() {
        launcherPreferences.usage = usage
        didChangeRoute?()
    }
    func togglePin(_ id: String) {
        usage.togglePin(id)
        saveUsage()
    }
    private var cachedApps: [LaunchableApplication] = []
    private var cachedConfig: WMConfiguration?
    private var cachedRunning = Set<String>()
    private var cachedAll: [LauncherResult] = []
    private var searchKeys: [SearchKey] = []
    private var cachedRanked: [LauncherResult] = []
    private var cachedQuick: [LauncherResult] = []
    private var cachedQuery: String?
    private var cachedMatches: [LauncherResult] = []
    func prepareResults(apps: [LaunchableApplication], config: WMConfiguration) {
        let running = ApplicationCatalog.shared.runningPaths
        let workspace = Workspace.shared
        guard
            cachedConfig != config || cachedApps != apps || cachedRunning != running
                || cachedSources != workspace.config.sources || cachedSnippets != workspace.snippets
        else { return }
        cachedSources = workspace.config.sources
        cachedSnippets = workspace.snippets
        cachedConfig = config
        cachedApps = apps
        cachedRunning = running
        cachedQuery = nil
        cachedAll = allResults(apps: apps, config: config)
        let lookup = Dictionary(cachedAll.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let fallback =
            recentApps.map { "app:" + $0 } + apps.filter { running.contains($0.id) }.map { "app:" + $0.id } + [
                "schedule", "timers", "window-controls",
            ]
        let available = cachedAll.map(\.id)
        let quickIDs = usage.topThree(available: available, fallback: fallback)
        cachedQuick = quickIDs.compactMap { lookup[$0] }
        cachedRanked = usage.ranked(available: available, fallback: quickIDs).compactMap { lookup[$0] }
        searchKeys = cachedRanked.map { SearchKey($0.title, $0.keywords) }
    }
    func quickResults(apps: [LaunchableApplication], config: WMConfiguration) -> [LauncherResult] {
        prepareResults(apps: apps, config: config)
        return cachedQuick
    }
    private func allResults(apps: [LaunchableApplication], config: WMConfiguration) -> [LauncherResult] {
        let applications = apps.map {
            LauncherResult(
                id: "app:" + $0.id, title: $0.name, detail: "Application", symbol: "app", action: .application($0))
        }
        let commands = config.commands.filter(\.enabled).map {
            LauncherResult(
                id: "command:" + $0.id, title: $0.name, detail: "Window", symbol: "rectangle.split.2x1",
                keywords: $0.alias, action: .command($0.id))
        }
        let scenes = config.scenes.map {
            LauncherResult(
                id: "scene:" + $0.id.uuidString, title: $0.name, detail: "Layout", symbol: "rectangle.3.group",
                action: .command("scene:" + $0.id.uuidString))
        }
        let enabled = Set(cachedSources)
        var items = toolResults.filter { result in
            switch result.id {
            case "settings": return true
            case "window-controls": return enabled.contains(.windows)
            case "calculator": return enabled.contains(.calculator)
            case "snippets": return enabled.contains(.snippets)
            default: return enabled.contains(.tools)
            }
        }
        if enabled.contains(.snippets) {
            items += cachedSnippets.map { snippet in
                LauncherResult(
                    id: "snippet:" + snippet.id.uuidString, title: snippet.title, detail: "Snippet",
                    symbol: "text.quote", action: .snippet(snippet.id))
            }
        }
        if enabled.contains(.appearance) { items += appearanceResults }
        if enabled.contains(.applications) { items += applications }
        if enabled.contains(.windows) { items += commands }
        if enabled.contains(.layouts) { items += scenes }
        return items
    }
    private var appearanceResults: [LauncherResult] {
        [
            .init(
                id: "system-appearance", title: "Toggle System Appearance", detail: "System",
                symbol: "circle.lefthalf.filled", keywords: "dark light mode theme",
                action: .toggleSystemAppearance)
        ]
            + SwitcharooAppearance.allCases.map { mode in
                LauncherResult(
                    id: "appearance:" + mode.rawValue, title: "Switcharoo Appearance: " + mode.title,
                    detail: "Appearance",
                    symbol: mode == .system ? "desktopcomputer" : mode == .dark ? "moon" : "sun.max",
                    keywords: "theme dark light system automatic", action: .appearance(mode))
            }
    }
    private var toolResults: [LauncherResult] {
        [
            .init(
                id: "schedule", title: "My Schedule", detail: "Calendar", symbol: "calendar",
                keywords: "agenda meetings", action: .route(.schedule)),
            .init(
                id: "snippets", title: "Snippets", detail: "Writing", symbol: "text.quote",
                keywords: "prompts saved text template", action: .route(.snippets)),
            .init(
                id: "dictation", title: "Voice Transcription", detail: "Voice", symbol: "waveform",
                keywords: "dictation transcribe microphone speech dictate history", action: .route(.dictation)),
            .init(
                id: "calculator", title: "Calculator", detail: "Math", symbol: "function",
                keywords: "calculate math graph units conversion", action: .route(.calculator)),
            .init(
                id: "timers", title: "Timers", detail: "Timer", symbol: "timer", keywords: "countdown focus",
                action: .route(.timers)),
            .init(
                id: "settings", title: "Switcharoo Settings", detail: "Settings", symbol: "gearshape",
                keywords: "preferences appearance startup keyboard", action: .route(.settings)),
            .init(
                id: "window-controls", title: "Window Management", detail: "Settings",
                symbol: "slider.horizontal.3", keywords: "window management shortcuts settings preferences",
                action: .route(.windowControls)),
        ]
    }
    @Published var selectedID = "schedule"
    @Published var route: LauncherRoute = .search
    @Published var focusGeneration = 0
    @Published var message = ""
    var didChangeRoute: (() -> Void)?
    var recentApps: [String] = UserDefaults.standard.stringArray(forKey: "launcher.recent-apps") ?? [] {
        didSet { cachedConfig = nil }
    }
    func navigate(_ route: LauncherRoute) {
        if route == .settings && self.route != .windowControls {
            filterPinned = false
            settingsSection = "General"
            settingsFilter = ""
        }
        if route != .settings { addingWidget = false }
        if self.route == .reader && route != .reader { clearDocument() }
        if self.route == .dictation && route != .dictation { Dictation.shared.cancel() }
        if self.route != route { self.route = route }
        if !message.isEmpty { message = "" }
        focusGeneration += 1
        didChangeRoute?()
    }
    func back() {
        if route == .dictation {
            if Dictation.shared.compact {
                LauncherController.shared.dismiss(restoreFocus: true)
                return
            }
            if VoiceHistory.shared.visible { VoiceHistory.shared.back(); return }
        }
        if editingLayout {
            if addingWidget { addingWidget = false } else { navigate(.search) }
            return
        }
        if route == .snippets && snippetEditor {
            snippetEditor = false
            return
        }
        if route == .settings && !settingsFilter.isEmpty {
            settingsFilter = ""
            return
        }
        if route == .settings && filterPinned {
            filterPinned = false
            return
        }
        if route == .settings && settingsSection == "Vocabulary" {
            openSection("Voice")
            return
        }
        if route == .settings && settingsSection != "General" {
            openSection("General")
            return
        }
        if route == .search {
            LauncherController.shared.dismiss(restoreFocus: true)
        } else {
            navigate(route == .windowControls ? .settings : .search)
        }
    }
    func results(apps: [LaunchableApplication], config: WMConfiguration) -> [LauncherResult] {
        prepareResults(apps: apps, config: config)
        if staged {
            return [
                .init(
                    id: "reader", title: "Open text",
                    detail: "\(document.utf8.count.formatted()) bytes · Temporary", symbol: "doc.richtext",
                    action: .route(.reader))
            ]
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return cachedRanked }
        if cachedQuery == trimmed { return cachedMatches }
        cachedQuery = trimmed
        if let lookup {
            cachedMatches = [.init(id: "google-lookup", title: lookup.category.rawValue,
                detail: lookup.service, symbol: lookup.category.icon, action: .route(.lookup(lookup)))]
        } else if cachedSources.contains(.links), let url = LauncherSearch.webURL(trimmed) {
            cachedMatches = [
                .init(
                    id: "open-url", title: "Open URL", detail: url.absoluteString, symbol: "globe",
                    action: .openURL(url))
            ]
        } else {
            cachedMatches = SearchKey.matches(trimmed, in: searchKeys).map { cachedRanked[$0] }
        }
        return cachedMatches
    }
    func clearSubmittedQuery() {
        if staged { clearDocument() }
        query = ""
        selectedID = ""
        LauncherController.shared.calculator.update("")
    }
    func choose(_ result: LauncherResult) {
        if case .route(.lookup(let lookup)) = result.action {
            guard self.lookup == lookup else { return }
            navigate(.lookup(lookup))
            return
        }
        if staged, case .route(.reader) = result.action {
            staged = false
            clearSubmittedQuery()
            navigate(.reader)
            return
        }
        let revision = queryRevision
        // An asynchronous launch must not erase text entered after submission.
        let complete = { if self.queryRevision == revision { self.clearSubmittedQuery() } }

        if case .openURL = result.action { /* Transient URLs are not saved in launch history. */
        } else {
            usage.record(result.id)
            saveUsage()
        }
        switch result.action {
        case .snippet(let id):
            if let item = Workspace.shared.snippets.first(where: { $0.id == id }) {
                TextDelivery.copy(item.text)
                complete()
                LauncherController.shared.dismiss(restoreFocus: true)
            }
        case .openURL(let url):
            LauncherController.shared.dismiss()
            if NSWorkspace.shared.open(url) {
                complete()
            } else {
                LauncherController.shared.show()
                message = "Could not open URL in the default browser."
            }
        case .route(let route):
            complete()
            navigate(route)
        case .appearance(let mode):
            mode.save()
            complete()
            focusGeneration += 1
        case .toggleSystemAppearance:
            SystemAppearance.toggle { error in
                if let error {
                    self.message = error
                } else {
                    complete()
                    if LauncherController.shared.isVisible && NSApp.isActive {
                        LauncherController.shared.dismiss(restoreFocus: true)
                    }
                }
            }
        case .command(let id):
            WindowManager.shared.executeAction(id)
            complete()
            LauncherController.shared.dismiss()
        case .application(let app):
            recentApps.removeAll { $0 == app.id }
            recentApps.insert(app.id, at: 0)
            recentApps = Array(recentApps.prefix(20))
            UserDefaults.standard.set(recentApps, forKey: "launcher.recent-apps")
            LauncherController.shared.dismiss()
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: app.url, configuration: configuration) { _, error in
                DispatchQueue.main.async {
                    if let error {
                        LauncherController.shared.show()
                        self.message = error.localizedDescription
                    } else {
                        complete()
                    }
                }
            }
        }
    }
}
