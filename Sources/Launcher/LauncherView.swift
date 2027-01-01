import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

struct LauncherView: View {
    @ObservedObject var model: LauncherModel
    @ObservedObject var catalog: ApplicationCatalog
    let manager: WindowManager
    @ObservedObject var calculator: CalculatorModel
    @ObservedObject private var workspace = Workspace.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let preview: Bool
    @Environment(\.colorScheme) private var scheme
    init(
        model: LauncherModel, catalog: ApplicationCatalog, manager: WindowManager, calculator: CalculatorModel,
        preview: Bool
    ) {
        self.model = model
        self.catalog = catalog
        self.manager = manager
        self.calculator = calculator
        self.preview = preview
    }
    private var results: [LauncherResult] {
        model.results(apps: catalog.applications)
    }
    var body: some View {
        let motion = PanelMotion.current
        VStack(spacing: 0) {
            Group {
                if !model.route.isLookup && model.route != .settings && model.route != .search
                    && model.route != .schedule && model.route != .explorer
                    && model.route != .timers && model.route != .snippets && model.route != .dictation
                {
                    PanelHeader(model.route.title, back: model.back) { EmptyView() }
                }
                switch model.route {
                case .search:
                    // The results footer can be taller than the available space
                    // during a resize. Never let its minimum size move the field
                    // or grow the rounded background beyond the window.
                    GeometryReader { bounds in
                        let bar = LauncherPlacement.barSize.height
                        let remaining = max(0, bounds.size.height - bar)
                        VStack(spacing: 0) {
                            if model.expandsUpward { resultSpace(remaining) }
                            composer
                            if !model.expandsUpward { resultSpace(remaining) }
                        }
                    }
                case .explorer:
                    if let explorer = model.explorer {
                        ExplorerView(model: explorer, back: model.back)
                    }
                case .settings:
                    if model.editingLayout {
                        LayoutEditor(model: model)
                    } else if model.settingsSection == "Window Management" {
                        WMPreferencesView(manager: manager, model: model)
                    } else if model.settingsSection == "Vocabulary" {
                        VocabularyPage(value: preview ? .init(words: ["Parakeet", "Switcharoo"]) : .saved) {
                            model.openSection("Voice")
                        }
                    } else {
                        SwitcharooSettingsView(model: model)
                    }
                case .lookup(let lookup): LookupPage(lookup: lookup, back: model.back)
                case .schedule: LauncherScheduleContent(preview: preview)
                case .timers: LauncherTimersContent(preview: preview)
                case .calculator: CalculatorWorkspaceView(calculator: calculator, query: $model.query)
                case .reader: ReaderPage(model: model)
                case .snippets: SnippetPage(model: model)
                case .dictation:
                    DictationPage(launcher: model).onAppear { if !preview && !Dictation.shared.compact { Dictation.shared.scan() } }
                }
            }.transition(motion.transition)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).font(SwitcharooTypography.ui(size: 14)).background(
            ToolStyle.background(scheme)
        ).clipShape(
            RoundedRectangle(cornerRadius: workspace.currentRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: workspace.currentRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
        }
        .tint(ToolStyle.accent(scheme))
        .animation(motion.animation, value: model.route)
        .animation(motion.animation, value: model.editingLayout)
        .animation(motion.animation, value: calculator.plotting)
        .animation(motion.animation, value: model.showingCommands)
        .transaction {
            if motion == .instant {
                $0.disablesAnimations = true
                $0.animation = nil
            }
        }
        .onChange(of: model.query) { _, _ in updateSearch() }
        .onChange(of: model.scope) { _, _ in updateSearch() }
        .onChange(of: model.route) { _, route in
            if route == .search && model.scope != .main { updateSearch() }
        }
        .onChange(of: workspace.config.launcherScopes) { _, scopes in
            if !scopes.contains(model.scope) { model.setScope(.main) }
        }
        .onChange(of: [workspace.config.fileContents, workspace.config.relatedFiles]) { _, _ in
            if model.scope == .files { updateSearch() }
        }
        .onChange(of: workspace.config.fullLauncher) { _, _ in
            model.resetBrowsing()
            updateSearch()
        }
        .onChange(of: workspace.config.sources) { _, _ in updateSearch() }
        .onChange(of: workspace.snippets) { _, _ in updateSearch() }
        .onChange(of: catalog.applications.count) { _, _ in LauncherController.shared.resize() }
        .onExitCommand(perform: exitSearch)
        .alert(
            "Switcharoo",
            isPresented: Binding(get: { !model.message.isEmpty }, set: { if !$0 { model.message = "" } })
        ) {
            Button("OK") { model.message = "" }
        } message: {
            Text(model.message)
        }
        .popover(item: $model.actionItem, arrowEdge: .bottom) { item in
            LauncherActionsPopover(item: item, model: model)
                .onDisappear { model.focusGeneration += 1 }
        }
    }
    private func updateSearch() {
        calculator.update(model.calculatorQuery)
        if model.scope != .main {
            if model.route == .search, preview || LauncherController.shared.isVisible {
                model.scoped.update(model.query, scope: model.scope,
                    examples: preview && model.scope == .files ? LauncherDiagnostics.exampleFiles : nil)
            }
        } else if !calculator.hasContent {
            let id = results.first?.id ?? ""
            if model.selectedID != id { model.selectedID = id }
        }
        if !preview || LauncherController.shared.model === model { LauncherController.shared.resize() }
    }
    private var hasSearchContent: Bool {
        model.scope != .main || model.searchHeight(calculator, count: (!model.showingCommands && model.query.isEmpty) || calculator.hasContent ? 0 : results.count) > 0
    }
    private func resultSpace(_ height: CGFloat) -> some View {
        ZStack(alignment: model.expandsUpward ? .bottom : .top) {
            if hasSearchContent { searchContent.transition(PanelMotion.current.transition) }
        }.frame(maxWidth: .infinity).frame(height: height, alignment: model.expandsUpward ? .bottom : .top)
            .clipped()
    }
    @ViewBuilder private var searchContent: some View {
        if model.scope != .main {
            ScopedResults(search: model.scoped, scope: model.scope, query: model.query, upward: model.expandsUpward)
        } else if calculator.plotting {
            ScrollView {
                PlotResult(model: calculator.graph, query: $model.query, expand: { model.navigate(.calculator) })
            }
        } else if calculator.hasContent {
            ScrollView {
                CalculatorAnswerView(
                    model: calculator,
                    replaceQuery: { model.query = $0 })
            }
        } else {
            resultList
        }
    }
    private func exitSearch() { model.back() }
    @ViewBuilder private func resultIcon(_ result: LauncherResult, size: CGFloat) -> some View {
        if case .application(let app) = result.action {
            Image(nsImage: catalog.icon(app)).resizable().frame(width: size, height: size)
        } else {
            Image(systemName: result.symbol).font(SwitcharooTypography.ui(size: size - 3, weight: .light)).frame(
                width: size, height: size)
        }
    }
    @ViewBuilder private func pinAction(_ result: LauncherResult) -> some View {
        if case .openURL = result.action {
            EmptyView()
        } else if case .route(.reader) = result.action {
            EmptyView()
        } else if model.usage.pinned.contains(result.id) {
            Button("Unpin from bar") { model.togglePin(result.id) }
        } else {
            Button(model.usage.pinned.count < 3 ? "Pin to bar" : "3 items pinned") { model.togglePin(result.id) }
                .disabled(model.usage.pinned.count >= 3)
        }
    }
    private var resultList: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.expandsUpward ? Array(results.reversed()) : results) { result in
                            Button {
                                model.selectedID = result.id
                                model.choose(result)
                            } label: {
                                HStack(spacing: 12) {
                                    resultIcon(result, size: 20)
                                    Text(result.title).font(SwitcharooTypography.ui(size: 14)).lineLimit(1)
                                    Spacer()
                                    if model.usage.pinned.contains(result.id) {
                                        Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(
                                            .secondary)
                                    }
                                    Text(result.detail).font(SwitcharooTypography.ui(size: 12)).foregroundStyle(
                                        ToolStyle.secondary(scheme)
                                    ).lineLimit(1).truncationMode(.middle)
                                }.foregroundStyle(.primary).padding(.horizontal, 14).frame(height: 38)
                                    .background(
                                        model.selectedID == result.id ? Color.primary.opacity(0.065) : .clear,
                                        in: RoundedRectangle(cornerRadius: 10)
                                    ).contentShape(Rectangle())
                            }.buttonStyle(LauncherHoverStyle(horizontal: 0, vertical: 0, radius: 10)).id(result.id)
                                .contextMenu { pinAction(result) }
                        }
                        if results.isEmpty && !workspace.config.sources.contains(.snippets) {
                            Text("No results").foregroundStyle(.secondary).frame(height: 38)
                        } else if results.isEmpty {
                            Button {
                                model.editSnippet(model.query)
                                model.clearSubmittedQuery()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "text.badge.plus").frame(width: 20)
                                    Text("Create snippet")
                                    Spacer()
                                    Text("Save this text").font(.system(size: 12)).foregroundStyle(.secondary)
                                }.padding(.horizontal, 14).frame(height: 38).contentShape(Rectangle())
                            }.buttonStyle(LauncherHoverStyle()).disabled(model.query.isEmpty || calculator.pending)
                        }
                    }.padding(.horizontal, 10)
                }.onChange(of: model.selectedID) { _, id in proxy.scrollTo(id) }
                    .onAppear { proxy.scrollTo(model.selectedID, anchor: model.expandsUpward ? .bottom : .top) }
                    // Keep this outside the scrolling content: scrollTo must not remove the inset.
                    .padding(.top, 4).padding(.bottom, 6)
            }
            HStack(spacing: 10) {
                Spacer()
                Text(selectedPrimaryTitle).foregroundStyle(.secondary)
                LauncherKeycap(text: "↩")
                Button {
                    model.openActions()
                } label: {
                    HStack(spacing: 7) {
                        Text("Actions")
                        LauncherKeycap(text: "⌘ K")
                    }
                }.buttonStyle(LauncherHoverStyle(horizontal: 6, vertical: 4)).disabled(results.isEmpty)
            }.font(SwitcharooTypography.ui(size: 11)).padding(.horizontal, 24).frame(height: 62)
        }
    }
    private var selectedPrimaryTitle: String {
        guard let item = results.first(where: { $0.id == model.selectedID }) ?? results.first else {
            return workspace.config.sources.contains(.snippets) ? "Create Snippet" : "No results"
        }
        return LauncherItemAction.actions(for: item, model: model).first?.title ?? "Open"
    }
    private var pinnedItems: [LauncherResult] {
        model.quickResults(apps: catalog.applications)
    }
    private func modeName(_ mode: LauncherModel.Intent) -> String {
        switch mode {
        case .google: return model.lookup?.service ?? "Google"
        case .search: return "Browse commands"
        case .calculator: return "Calculator"
        case .document: return "Open text"
        case .freeText: return "Create snippet"
        case .web: return "Open in browser"
        }
    }
    @ViewBuilder private func indicator(_ mode: LauncherModel.Intent) -> some View {
        if model.scope != .main {
            Image(systemName: model.scope.symbol).font(.system(size: 21))
        } else if mode == .google, let lookup = model.lookup {
            Image(systemName: lookup.category.icon).font(.system(size: 21))
        } else {
            LauncherGlyph(mode: mode)
        }
    }
    private var motionFeedback: Animation? { PanelMotion.current.feedback }
    private var composer: some View {
        let mode = model.scope == .main ? model.composerIntent(calculator, apps: catalog.applications) : .search
        let modeName = model.scope == .main ? modeName(mode) : "Return to search"
        return HStack(spacing: 12) {
            Button {
                if model.scope != .main {
                    model.setScope(.main)
                } else if mode == .search {
                    model.showingCommands.toggle()
                    model.selectedID = results.first?.id ?? ""
                    model.focusGeneration += 1
                    LauncherController.shared.resize()
                } else {
                    chooseSelected()
                }
            } label: {
                indicator(mode).id(mode).transition(.opacity).frame(width: 30, height: 34)
                    .foregroundStyle(.primary.opacity(0.72))
                    .animation(motionFeedback, value: mode)
            }.buttonStyle(LauncherHoverStyle()).help(modeName).accessibilityLabel(modeName)
                .contextMenu {
                    if model.canCycle {
                        ForEach(workspace.config.launcherScopes.filter { $0 != model.scope }, id: \.self) { scope in
                            Button(scope.rawValue) { model.setScope(scope) }
                        }
                    }
                    Button("Edit layout") {
                        model.navigate(.settings)
                        model.openSection("Layout")
                    }
                    Button("Pin an item") { model.showingPinPicker = true }
                    Button("Settings") { model.navigate(.settings) }
                }
                .popover(isPresented: $model.showingPinPicker, arrowEdge: .bottom) {
                    LauncherPinPicker(model: model, catalog: catalog)
                        .onDisappear { model.focusGeneration += 1 }
                }
            VStack(spacing: 0) {
                LauncherDragArea()
                LauncherSearchField(
                    text: Binding(get: { model.query }, set: model.updateQuery),
                    focusGeneration: model.focusGeneration, move: move,
                    submit: { modifiers in
                        if model.scope != .main {
                            if model.scope == .files && modifiers.contains(.option) {
                                model.explore(model.scoped.selectedHit(model.query))
                            } else {
                                model.scoped.submit(model.query, alternate: modifiers.contains(.command))
                            }
                        } else if modifiers.contains(.command), calculator.hasContent, calculator.canCopy,
                            calculator.evaluatedQuery == model.query, let value = calculator.answer?.value
                        {
                            if modifiers.contains(.shift) {
                                copyCalculationAndDismiss(includeQuery: true)
                            } else {
                                model.clearSubmittedQuery()
                                TextDelivery.insert(value)
                            }
                        } else if let event = NSApp.currentEvent, model.handleShortcut(event) {
                        } else {
                            chooseSelected()
                        }
                    }, escape: exitSearch, cycle: { model.cycleScope($0) }, scope: model.scope
                ).frame(height: SwitcharooSearchMetrics.fieldHeight)
                LauncherDragArea()
            }
            if model.scope != .main {
                Button { model.cycleScope(1) } label: {
                    HStack(spacing: 7) {
                        Text(model.scope.rawValue).font(.system(size: 12, weight: .medium))
                        Image(systemName: "arrow.right.to.line").font(.system(size: 11))
                    }.foregroundStyle(.secondary).padding(.horizontal, 11).frame(height: 28)
                        .background(Color.primary.opacity(0.055), in: Capsule())
                }.buttonStyle(LauncherHoverStyle(radius: 14)).help("Next mode · Tab")
            } else if model.isNow {
                if calculator.canCopy, calculator.evaluatedQuery == model.query, let answer = calculator.answer {
                    Button(action: chooseSelected) {
                        TimeAnswer(value: answer.value)
                    }.buttonStyle(LauncherHoverStyle(horizontal: 6, vertical: 5))
                        .help("Copy time · Return").accessibilityLabel("Copy " + answer.value)
                        .contextMenu {
                            Button("Copy time") { chooseSelected() }
                            Button("Add clock to layout") { workspace.addWidget(.clock) }
                        }
                }
            } else if mode == .google {
                Button(action: chooseSelected) {
                    HStack(spacing: 6) {
                        Text(modeName)
                        Image(systemName: "return").font(.system(size: 12))
                    }.font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary).fixedSize()
                }.buttonStyle(LauncherHoverStyle(horizontal: 6, vertical: 6)).help("View results · Return")
            } else if mode == .web || mode == .document {
                Button(action: chooseSelected) {
                    Image(systemName: mode == .web ? "arrow.up.right" : "return")
                        .font(.system(size: 16)).frame(width: 32, height: 32).foregroundStyle(.secondary)
                }.buttonStyle(LauncherHoverStyle()).help(modeName).accessibilityLabel(modeName)
            } else if !model.query.isEmpty && model.canCycle && (mode == .search || mode == .freeText) {
                Button { model.cycleScope(1) } label: {
                    Image(systemName: "arrow.right.to.line").font(.system(size: 14))
                        .foregroundStyle(.secondary).frame(width: 30, height: 30)
                }.buttonStyle(LauncherHoverStyle())
                    .help("Search " + (workspace.config.launcherScopes.dropFirst().first?.rawValue ?? "") + " · Tab")
            } else if model.query.isEmpty {
                ForEach(pinnedItems) { result in
                    Button {
                        model.choose(result)
                    } label: {
                        resultIcon(result, size: 19).frame(width: 26, height: 30)
                    }
                    .buttonStyle(LauncherHoverStyle()).help(result.title).accessibilityLabel(result.title)
                    .contextMenu { pinAction(result) }
                }
                if workspace.config.showTimers == true {
                    ActiveTimerButton(model: preview ? LauncherDiagnostics.timers : .shared) { model.navigate(.timers) }
                }
                if workspace.config.showTime { BarTime(style: workspace.config.barClockStyle ?? .standard).fixedSize() }
                if model.showingCommands {
                    Button { model.navigate(.settings) } label: {
                        Image(systemName: "gearshape").font(.system(size: 18))
                            .foregroundStyle(.secondary).frame(width: 34, height: 34)
                    }.buttonStyle(LauncherHoverStyle(radius: 10))
                        .help("Settings").accessibilityLabel("Settings")
                }
            }
        }.padding(.leading, 19).padding(.trailing, 18).frame(height: LauncherPlacement.barSize.height)
    }
    private func copyCalculationAndDismiss(raw: Bool = false, includeQuery: Bool = false) {
        guard calculator.canCopy, calculator.evaluatedQuery == model.query else { return }
        calculator.copy(raw: raw, includeQuery: includeQuery)
        model.clearSubmittedQuery()
        LauncherController.shared.dismiss(restoreFocus: true)
    }
    private func chooseSelected() {
        let mode = model.intent(answer: calculator.hasContent)
        if model.staged || mode == .web || mode == .google, let item = results.first {
            model.choose(item)
            return
        }
        if calculator.plotting || PlotInput(model.calculatorQuery) != nil {
            model.navigate(.calculator)
            return
        }
        if calculator.hasContent {
            copyCalculationAndDismiss()
            return
        }
        if calculator.isDraft && !hasSearchContent { return }
        if !model.showingCommands && model.query.isEmpty {
            model.showingCommands = true
            model.selectedID = results.first?.id ?? ""
            LauncherController.shared.resize()
            return
        }
        if let result = results.first(where: { $0.id == model.selectedID }) ?? results.first {
            model.choose(result)
        } else if !model.query.isEmpty, workspace.config.sources.contains(.snippets), !calculator.pending {
            model.editSnippet(model.query)
            model.clearSubmittedQuery()
        }
    }
    private func move(_ physicalOffset: Int) {
        let offset = model.expandsUpward ? -physicalOffset : physicalOffset
        if model.scope != .main { model.scoped.move(offset); return }
        guard !results.isEmpty else { return }
        if calculator.isDraft && !hasSearchContent { return }
        if !model.showingCommands && model.query.isEmpty {
            model.showingCommands = true
            model.selectedID = (offset > 0 ? results.first : results.last)?.id ?? ""
            LauncherController.shared.resize()
            return
        }
        let index = results.firstIndex { $0.id == model.selectedID } ?? 0
        model.selectedID = results[(index + offset + results.count) % results.count].id
    }
}

private struct LauncherScheduleContent: View {
    @State private var model: ScheduleModel
    init(preview: Bool) { _model = State(initialValue: preview ? ScheduleModel.preview() : .shared) }
    var body: some View {
        ScheduleView(model: model, embedded: true, onBack: { LauncherController.shared.model.back() })
    }
}
private struct LauncherTimersContent: View {
    @State private var model: CountdownModel
    init(preview: Bool) { _model = State(initialValue: preview ? LauncherDiagnostics.timers : .shared) }
    var body: some View { CountdownView(model: model, embedded: true) }
}
