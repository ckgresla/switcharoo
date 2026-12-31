import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

struct LauncherView: View {
    @ObservedObject var model: LauncherModel
    @ObservedObject var catalog: ApplicationCatalog
    @ObservedObject var manager: WindowManager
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
        model.results(apps: catalog.applications, config: manager.configuration)
    }
    var body: some View {
        let motion = PanelMotion.current
        VStack(spacing: 0) {
            Group {
                if model.route != .settings && model.route != .search && model.route != .windowControls
                    && model.route != .schedule
                    && model.route != .timers && model.route != .snippets
                {
                    PanelHeader(model.route.title, back: model.back) { EmptyView() }
                }
                switch model.route {
                case .search:
                    if model.expandsUpward {
                        if hasSearchContent {
                            searchContent
                        }
                    }
                    composer
                    if !model.expandsUpward {
                        if hasSearchContent {
                            searchContent
                        }
                    }
                case .settings:
                    if model.editingLayout {
                        LayoutEditor(model: model)
                    } else {
                        SwitcharooSettingsView(model: model)
                    }
                case .schedule: LauncherScheduleContent(preview: preview)
                case .timers: LauncherTimersContent(preview: preview)
                case .calculator: CalculatorWorkspaceView(initialQuery: model.query)
                case .reader: ReaderPage(model: model)
                case .snippets: SnippetPage(model: model)
                case .dictation:
                    DictationPage(launcher: model).onAppear { if !preview { Dictation.shared.scan() } }
                case .windowControls: WMPreferencesView(manager: manager, embedded: true, onBack: { model.back() })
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
        .transaction {
            if motion == .instant {
                $0.disablesAnimations = true
                $0.animation = nil
            }
        }
        .onChange(of: model.query) { _, _ in updateSearch() }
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
        model.selectedID = results.first?.id ?? ""
        calculator.update(model.calculatorQuery)
        if !preview || LauncherController.shared.model === model { LauncherController.shared.resize() }
    }
    private var hasSearchContent: Bool {
        model.searchHeight(calculator, count: model.query.isEmpty || calculator.hasContent ? 0 : results.count) > 0
    }
    @ViewBuilder private var searchContent: some View {
        if calculator.hasContent {
            ScrollView {
                CalculatorAnswerView(
                    model: calculator, openGraph: { model.navigate(.calculator) },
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
                                    if case .appearance(let mode) = result.action,
                                        mode == SwitcharooAppearance.saved
                                    {
                                        Image(systemName: "checkmark").font(.system(size: 10)).foregroundStyle(
                                            .secondary)
                                    }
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
                    .padding(.vertical, 16)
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
            }.font(SwitcharooTypography.ui(size: 11)).padding(.horizontal, 18).frame(height: 35)
        }
    }
    private var selectedPrimaryTitle: String {
        guard let item = results.first(where: { $0.id == model.selectedID }) ?? results.first else {
            return workspace.config.sources.contains(.snippets) ? "Create Snippet" : "No results"
        }
        return LauncherItemAction.actions(for: item, model: model).first?.title ?? "Open"
    }
    private var pinnedItems: [LauncherResult] {
        model.quickResults(apps: catalog.applications, config: manager.configuration)
    }
    private var mode: LauncherModel.Intent { model.intent(answer: calculator.hasContent) }
    private var modeName: String {
        switch mode {
        case .search: return "Browse commands"
        case .calculator: return "Calculator"
        case .document: return "Open in Reader"
        case .web: return "Open in browser"
        }
    }
    @ViewBuilder private var indicator: some View {
        if mode == .calculator {
            Canvas { context, size in
                let ink = GraphicsContext.Shading.color(.primary)
                context.stroke(
                    Path(roundedRect: CGRect(x: 3, y: 1, width: 16, height: 20), cornerRadius: 3.5), with: ink,
                    lineWidth: 1.45)
                var display = Path()
                display.move(to: CGPoint(x: 6.5, y: 6.3))
                display.addLine(to: CGPoint(x: 15.5, y: 6.3))
                context.stroke(display, with: ink, style: .init(lineWidth: 1.45, lineCap: .round))
                for y in [10.0, 13.4, 16.8] {
                    for x in [7.0, 11.0, 15.0] {
                        context.fill(
                            Path(ellipseIn: CGRect(x: x - 0.92, y: y - 0.92, width: 1.84, height: 1.84)), with: ink
                        )
                    }
                }
            }.frame(width: 22, height: 22)
        } else if mode == .web {
            Canvas { context, _ in
                let stroke = GraphicsContext.Shading.color(.primary)
                var p = Path(ellipseIn: CGRect(x: 1.5, y: 1.5, width: 19, height: 19))
                p.addEllipse(in: CGRect(x: 6.8, y: 1.5, width: 8.4, height: 19))
                p.move(to: CGPoint(x: 1.5, y: 11))
                p.addLine(to: CGPoint(x: 20.5, y: 11))
                context.stroke(p, with: stroke, lineWidth: 1.4)
            }.frame(width: 22, height: 22)
        } else {
            Image(systemName: mode == .document ? "doc.text" : "magnifyingglass")
                .font(.system(size: 21, weight: .regular))
        }
    }
    private var motionFeedback: Animation? { PanelMotion.current.feedback }
    private var composer: some View {
        HStack(spacing: 12) {
            Button {
                if mode == .search {
                    model.showingCommands.toggle()
                    model.selectedID = results.first?.id ?? ""
                    model.focusGeneration += 1
                    LauncherController.shared.resize()
                } else {
                    chooseSelected()
                }
            } label: {
                indicator.id(mode).transition(.opacity).frame(width: 30, height: 34)
                    .foregroundStyle(.primary.opacity(0.72))
                    .animation(motionFeedback, value: mode)
            }.buttonStyle(LauncherHoverStyle()).help(modeName).accessibilityLabel(modeName)
                .contextMenu {
                    Button("Edit layout") {
                        model.navigate(.settings)
                        model.openSection("Layout")
                    }
                    Button("Pin an item") { model.showingPinPicker = true }
                    Button("Settings") { model.navigate(.settings) }
                }
                .popover(isPresented: $model.showingPinPicker, arrowEdge: .bottom) {
                    LauncherPinPicker(model: model, catalog: catalog, manager: manager)
                        .onDisappear { model.focusGeneration += 1 }
                }
            VStack(spacing: 0) {
                LauncherDragArea()
                LauncherSearchField(
                    text: Binding(get: { model.query }, set: model.updateQuery),
                    focusGeneration: model.focusGeneration, move: move,
                    submit: { modifiers in
                        if modifiers.contains(.command), calculator.hasContent, calculator.canCopy,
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
                    }, escape: exitSearch
                ).frame(height: SwitcharooSearchMetrics.fieldHeight)
                LauncherDragArea()
            }
            if model.isNow {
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
            } else if mode == .web || mode == .document {
                Button(action: chooseSelected) {
                    Image(systemName: mode == .web ? "arrow.up.right" : "return")
                        .font(.system(size: 16)).frame(width: 32, height: 32).foregroundStyle(.secondary)
                }.buttonStyle(LauncherHoverStyle()).help(modeName).accessibilityLabel(modeName)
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
                if workspace.config.showTime { BarTime().fixedSize() }
            }
            if !model.isNow {
                Button {
                    model.navigate(.dictation)
                    Dictation.shared.scan(start: true)
                } label: {
                    Image(systemName: "waveform").font(.system(size: 18, weight: .medium)).frame(
                        width: 38, height: 38
                    )
                    .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                    .background(scheme == .dark ? Color.white : Color.black, in: Circle())
                }.buttonStyle(LauncherHoverStyle(radius: 19)).help("Dictate · ⇧⌘D").accessibilityLabel("Dictate")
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
        if model.staged || mode == .web, let item = results.first {
            model.choose(item)
            return
        }
        if calculator.hasContent {
            copyCalculationAndDismiss()
            return
        }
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
        guard !results.isEmpty else { return }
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
