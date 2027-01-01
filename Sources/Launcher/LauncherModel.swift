import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

enum LauncherRoute: Equatable {
    case search, explorer, settings, schedule, timers, calculator, reader, snippets, dictation
    case lookup(GoogleLookup)
    var isLookup: Bool { if case .lookup = self { return true }; return false }
    var title: String {
        switch self {
        case .lookup(let lookup): return lookup.service
        case .search: return "Switcharoo"
        case .explorer: return "File Explorer"
        case .settings: return "Settings"
        case .schedule: return "My Schedule"
        case .timers: return "Timers"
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
        case toggleSystemAppearance
        case route(LauncherRoute)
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
    @Published private(set) var scope = LauncherScope.main
    let scoped = ScopedSearch()
    private(set) var explorer: ExplorerModel?

    func explore(_ hit: SearchHit? = nil) {
        let url = hit?.url ?? FileManager.default.homeDirectoryForCurrentUser
        let directory = hit?.isFolder ?? true
        let session = ExplorerModel(directory: directory ? url : url.deletingLastPathComponent(),
                                    selected: directory ? nil : url)
        session.close = { LauncherController.shared.dismiss() }
        session.detach = { [weak session] in
            guard let session else { return }
            let launcher = LauncherController.shared
            launcher.model.back()
            launcher.dismiss(suspend: true)
            ToolWindowHost.shared.openExplorer(session)
        }
        explorer = session
        navigate(.explorer)
    }
    var canCycle: Bool {
        route == .search && !staged && actionItem == nil
            && Workspace.shared.config.launcherScopes.count > 1
    }
    @discardableResult func cycleScope(_ offset: Int) -> Bool {
        guard canCycle else { return false }
        let modes = Workspace.shared.config.launcherScopes
        let index = modes.firstIndex(of: scope) ?? 0
        setScope(modes[SettingsNavigation.step(index, by: offset, count: modes.count)])
        return true
    }
    func setScope(_ value: LauncherScope) {
        guard scope != value else { return }
        scoped.stop()
        scope = value
    }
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
        case "Advanced": return 408
        case "Search": return 416
        case "Tab modes": return 292
        case "Animations": return 486
        case "Window Management": return 604
        case "General": return 669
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
        if name == "Window Management" { WMPreferencesState.shared.editing = false }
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
    enum Intent { case search, calculator, document, freeText, web, google }

    /// Unmatched, typed text keeps its snippet row. Only a staged document
    /// opens in the reader and replaces the results area.
    func composerIntent(_ calculator: CalculatorModel, apps: [LaunchableApplication]) -> Intent {
        let mode = intent(answer: calculator.hasContent)
        guard mode == .search, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              Workspace.shared.config.sources.contains(.snippets), results(apps: apps).isEmpty,
              searchHeight(calculator, count: 0) > 0 else { return mode }
        return .freeText
    }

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
            && TemporalInput.isClock(query)
    }
    func hasInlineResult(_ calculator: CalculatorModel) -> Bool {
        switch intent(answer: calculator.hasContent) {
        case .document, .web, .google: return true
        case .calculator: return isNow || TemporalInput.isClock(calculator.evaluatedQuery)
        case .search, .freeText: return false
        }
    }
    func searchHeight(_ calculator: CalculatorModel, count: Int) -> CGFloat {
        if !showingCommands && query.isEmpty { return 0 }
        if hasInlineResult(calculator) { return 0 }
        if calculator.plotting { return calculator.graphHeight }
        if calculator.hasContent { return 148 }
        // Hide the fallback rows while an expression is still taking shape.
        // Ambiguous app prefixes become searchable as soon as they settle.
        if !query.isEmpty, calculator.evaluatedQuery != query, Workspace.shared.config.sources.contains(.calculator) {
            if TemporalInput.clockPrefix(query) || TemporalInput.unfinished(query) {
                return 0
            }
            if count == 0 && (calculator.isDraft || calculator.query != query) && !calculatorQuery.isEmpty {
                // Keep the single fallback row while extending a word. A fresh
                // calculation still waits for the worker before showing results.
                let prior = calculator.evaluatedQuery
                if prior.isEmpty || !query.hasPrefix(prior) || !query.allSatisfy(\.isLetter) { return 0 }
            }
        }
        return CGFloat(min(8, max(1, count)) * 40 + 72)
    }
    var calculatorQuery: String {
        guard scope == .main, !staged, lookup == nil, Workspace.shared.config.sources.contains(.calculator),
            query.utf8.count <= 1600, LauncherSearch.webURL(query) == nil
        else { return "" }
        return query
    }
    private var cachedSources: [SearchSource] = []
    private var cachedSnippets: [Snippet] = []
    @Published var actionItem: LauncherResult? {
        didSet {
            guard oldValue?.id != actionItem?.id else { return }
            focusGeneration += 1
            didChangeRoute?()
        }
    }
    static let favoritesContext = LauncherResult(id: "launcher-favorites", title: "Favorites",
        detail: "", symbol: "star", action: .route(.search))
    func favoriteCandidates(apps: [LaunchableApplication]) -> [LauncherResult] {
        prepareResults(apps: apps)
        return cachedRanked
    }
    var actionsHeight: CGFloat? {
        guard let actionItem else { return nil }
        let count = actionItem.id == Self.favoritesContext.id ? 8 :
            LauncherItemAction.actions(for: actionItem, model: self).count
        return 68 + CGFloat(count) * 42 + 14
    }
    var selectedVisibleResult: LauncherResult? {
        guard showingCommands || !query.isEmpty else { return nil }
        let visible = results(apps: ApplicationCatalog.shared.applications)
        return visible.first { $0.id == selectedID } ?? visible.first
    }
    static var barContext: LauncherResult {
        .init(
            id: "launcher-bar", title: "Switcharoo", detail: "Launcher", symbol: "rectangle",
            action: .route(.search))
    }
    func openActions() { actionItem = selectedVisibleResult ?? Self.barContext }
    func handleShortcut(_ event: NSEvent) -> Bool {
        guard route == .search else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if let actionItem {
            if flags == .command && key == "k" { self.actionItem = nil; return true }
            guard flags.contains(.command), actionItem.id != Self.favoritesContext.id,
                  let action = LauncherItemAction.actions(for: actionItem, model: self).first(where: {
                      !$0.key.isEmpty && $0.key == key && $0.modifiers == flags && $0.enabled
                  }) else { return false }
            self.actionItem = nil
            action.run()
            return true
        }
        if scope != .main {
            if scope == .files, flags == .option, event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter {
                explore(scoped.selectedHit(query))
                return true
            }
            if flags == .command && (event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter) {
                scoped.submit(query, alternate: true)
                return true
            }
            if scope == .files && key == "c" && flags == [.command, .option] {
                scoped.copyPath(query)
                return true
            }
            return false
        }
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
            !$0.key.isEmpty && $0.key == key && $0.modifiers == flags && $0.enabled
        }) {
            action.run()
            return true
        }
        return false
    }
    @Published var showingCommands = Workspace.shared.config.fullLauncher == true
    func resetBrowsing() {
        showingCommands = Workspace.shared.config.fullLauncher == true
    }
    @Published var expandsUpward = false
    @Published var usage: LauncherUsage = {
        var stored = launcherPreferences.usage
        stored.favorites.removeAll {
            ["calculator-history", "calculator-settings", "window-controls"].contains($0)
                || $0.hasPrefix("appearance:") || $0.hasPrefix("command:") || $0.hasPrefix("scene:")
        }
        return stored
    }()
    { didSet { rankingDirty = true } }
    func saveUsage() {
        launcherPreferences.usage = usage
        didChangeRoute?()
    }
    func toggleFavorite(_ id: String) {
        usage.toggleFavorite(id)
        saveUsage()
        selectedID = results(apps: ApplicationCatalog.shared.applications).first?.id ?? ""
    }
    func resetRanking(_ id: String) {
        usage.resetRanking(id)
        if id.hasPrefix("app:") {
            // Earlier releases also stored a separate list of recent app paths.
            let defaults = launcherPreferences.defaults
            if let paths = defaults.stringArray(forKey: "launcher.recent-apps") {
                defaults.set(paths.filter { "app:" + $0 != id }, forKey: "launcher.recent-apps")
            }
        }
        saveUsage()
        selectedID = results(apps: ApplicationCatalog.shared.applications).first?.id ?? ""
    }
    private var cachedFilesEnabled = true
    private var cachedApps: [LaunchableApplication] = []
    private var rankingDirty = true
    private var searchKeys: [SearchKey] = []
    private var cachedRanked: [LauncherResult] = []
    private var availableFavorites = 0
    private var cachedQuery: String?
    private var cachedMatches: [LauncherResult] = []
    func prepareResults(apps: [LaunchableApplication]) {
        let workspace = Workspace.shared
        guard
            rankingDirty || cachedApps != apps
                || cachedFilesEnabled != (workspace.config.filesMode != false)
                || cachedSources != workspace.config.sources || cachedSnippets != workspace.snippets
        else { return }
        cachedFilesEnabled = workspace.config.filesMode != false
        cachedSources = workspace.config.sources
        cachedSnippets = workspace.snippets
        rankingDirty = false
        cachedApps = apps
        cachedQuery = nil
        let items = allResults(apps: apps)
        let lookup = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        cachedRanked = usage.ranked(available: items.map(\.id)).compactMap { lookup[$0] }
        availableFavorites = usage.favorites.filter { lookup[$0] != nil }.count
        searchKeys = cachedRanked.map { SearchKey($0.title, $0.keywords) }
    }
    private func allResults(apps: [LaunchableApplication]) -> [LauncherResult] {
        let applications = apps.map {
            LauncherResult(
                id: "app:" + $0.id, title: $0.name, detail: "Application", symbol: "app", action: .application($0))
        }
        let enabled = Set(cachedSources)
        var items = toolResults.filter { result in
            switch result.id {
            case "settings": return true
            case "calculator": return enabled.contains(.calculator)
            case "explorer": return enabled.contains(.tools) && Workspace.shared.config.filesMode != false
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
        if enabled.contains(.applications) { items += applications }
        return items
    }
    private var toolResults: [LauncherResult] {
        [
            .init(
                id: "snippets", title: "Snippets", detail: "Writing", symbol: "text.quote",
                keywords: "prompts saved text template", action: .route(.snippets)),
            .init(
                id: "dictation", title: "Voice Transcription", detail: "Voice", symbol: "waveform",
                keywords: "dictation transcribe microphone speech dictate history", action: .route(.dictation)),
            .init(
                id: "calculator", title: "Calculator", detail: "Math", symbol: "plus.forwardslash.minus",
                keywords: "calculate math graph units conversion", action: .route(.calculator)),
            .init(
                id: "timers", title: "Timers", detail: "Timer", symbol: "timer", keywords: "countdown focus",
                action: .route(.timers)),
            .init(
                id: "explorer", title: "File Explorer", detail: "Files", symbol: "folder",
                keywords: "browse files folders finder directory tree", action: .route(.explorer)),
            .init(
                id: "system-appearance", title: "Toggle System Appearance", detail: "macOS",
                symbol: "circle.lefthalf.filled", keywords: "light mode dark mode theme switch",
                action: .toggleSystemAppearance),
            .init(
                id: "settings", title: "Switcharoo Settings", detail: "Settings", symbol: "gearshape",
                keywords: "preferences", action: .route(.settings)),
        ]
    }
    @Published var selectedID = ""
    @Published var route: LauncherRoute = .search
    @Published var focusGeneration = 0
    @Published var message = ""
    var didChangeRoute: (() -> Void)?
    private(set) var suspended = false
    func open(_ route: LauncherRoute, resume: Bool) {
        let continuing = resume && suspended && self.route == route
        suspended = false
        if !continuing { navigate(route) }
    }
    func hide(suspend: Bool) {
        scoped.stop(remember: suspend)
        if !suspend { setScope(.main); explorer = nil }
        suspended = suspend && !(route == .dictation && Dictation.shared.compact)
        addingWidget = false
        if !suspended { actionItem = nil }
        if route == .dictation { Dictation.shared.cancel(keepOverlay: true) }
        if !suspended {
            if route == .reader || staged { clearDocument() }
            if route.isLookup { route = .search }
            if query.isEmpty { resetBrowsing() }
        }
    }
    func navigate(_ route: LauncherRoute) {
        if actionItem != nil { actionItem = nil }
        if route != .explorer { explorer = nil }
        if route != .search { scoped.stop(remember: route == .explorer) }
        if route == .search && !Workspace.shared.config.launcherScopes.contains(scope) { setScope(.main) }
        if route == .settings {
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
        if actionItem != nil { actionItem = nil; return }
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
        if route == .settings && settingsSection == "Window Management" && WMPreferencesState.shared.editing {
            WMPreferencesState.shared.editing = false
            focusGeneration += 1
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
        if route == .settings && settingsSection == "Tab modes" {
            openSection("Search")
            return
        }
        if route == .settings && settingsSection != "General" {
            openSection("General")
            return
        }
        if route == .explorer {
            navigate(.search)
            return
        }
        if route == .search {
            if scope != .main { setScope(.main); return }
            LauncherController.shared.dismiss(restoreFocus: true)
        } else {
            navigate(.search)
        }
    }
    func results(apps: [LaunchableApplication]) -> [LauncherResult] {
        prepareResults(apps: apps)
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
            cachedMatches = SearchKey.matches(trimmed, in: searchKeys, favoriteCount: availableFavorites).map { cachedRanked[$0] }
        }
        return cachedMatches
    }
    func clearSubmittedQuery() {
        if staged { clearDocument() }
        query = ""
        resetBrowsing()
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
        case .toggleSystemAppearance:
            guard let system = SystemAppearance.current else {
                message = "This version of macOS doesn’t support switching appearance from Switcharoo."
                return
            }
            system.toggle()
            complete()
            LauncherController.shared.dismiss(restoreFocus: true)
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
            if route == .explorer { explore() } else { navigate(route) }
        case .application(let app):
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
