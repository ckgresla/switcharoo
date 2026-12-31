import AppKit
import Combine
import SwiftUI

struct CalculatorAnswerView: View {
    @ObservedObject var model: CalculatorModel
    @ObservedObject private var workspace = Workspace.shared
    @Environment(\.colorScheme) private var scheme
    var replaceQuery: ((String) -> Void)?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let answer = model.answer {
                HStack(spacing: 18) {
                    if let rgba = answer.rgba, rgba.count == 4 {
                        RoundedRectangle(cornerRadius: 13)
                            .fill(Color(.sRGB, red: rgba[0], green: rgba[1], blue: rgba[2], opacity: rgba[3]))
                            .frame(width: 50, height: 50)
                            .overlay {
                                RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.12))
                            }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(answer.value).font(.system(size: 29, weight: .medium)).monospacedDigit()
                            .lineLimit(2).minimumScaleFactor(0.65).textSelection(.enabled)
                        Text(subtitle(answer)).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                    }.opacity(model.canCopy ? 1 : 0.55)
                    Spacer()
                    if model.pending { ProgressView().controlSize(.small) }
                    if let swap = answer.swap, let replaceQuery {
                        Button {
                            replaceQuery(swap)
                        } label: {
                            Image(systemName: "arrow.left.arrow.right").frame(width: 30, height: 30)
                        }
                        .disabled(!model.canCopy).buttonStyle(LauncherHoverStyle()).help("Swap units")
                    }
                }.padding(.horizontal, 24).frame(height: 101)
                HStack(spacing: 10) {
                    Spacer()
                    Button("Copy answer") { model.copy() }.disabled(!model.canCopy)
                    LauncherKeycap(text: "↩")
                    Menu("Actions") {
                        Button("Copy Answer") { model.copy() }
                        Button("Insert Answer") { TextDelivery.insert(answer.value) }
                        Button("Copy Unformatted Answer") { model.copy(raw: true) }.keyboardShortcut(
                            "c", modifiers: [.command, .option])
                        Button("Copy Question and Answer") { model.copy(includeQuery: true) }.keyboardShortcut(
                            "c", modifiers: [.command, .option, .shift])
                        Button("Copy Question") { model.copy(questionOnly: true) }
                        if let formats = answer.formats {
                            Divider()
                            ForEach(formats, id: \.name) { format in
                                Button("Copy " + format.name) {
                                    guard model.canCopy else { return }
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(format.value, forType: .string)
                                }
                            }
                        }
                        if let replaceQuery {
                            Button("Use Answer as Input") { replaceQuery(answer.raw) }
                            if let swap = answer.swap { Button("Swap Units") { replaceQuery(swap) } }
                        }
                        Divider()
                        if model.hasRates { Button("Refresh Rates") { model.refresh() } }
                    }.menuStyle(.borderlessButton).fixedSize().disabled(!model.canCopy).keyboardShortcut(
                        "k", modifiers: .command)
                }.font(.system(size: 12)).buttonStyle(LauncherHoverStyle(horizontal: 5, vertical: 4))
                    .padding(.horizontal, 18).frame(height: 44)
            } else {
                HStack {
                    Text(model.error ?? "Fetching rate…").foregroundStyle(.secondary)
                    Spacer()
                    if model.error != nil { Button("Retry") { model.refresh() }.buttonStyle(ToolButton()) }
                }.padding(24)
            }
        }.frame(maxWidth: .infinity, minHeight: 146, alignment: .leading)
    }
    private func subtitle(_ answer: CalculatorAnswer) -> String {
        if model.query.lowercased() == "now" {
            let city =
                TimeZone.current.identifier.components(separatedBy: "/").last?.replacingOccurrences(
                    of: "_", with: " ") ?? "Local time"
            return city + "  ·  " + Date().formatted(.dateTime.weekday(.wide).month(.wide).day())
        }
        return model.attribution ?? answer.kind
    }
}

struct CalculatorWorkspaceView: View {
    @ObservedObject var calculator: CalculatorModel
    @Binding var query: String
    @FocusState private var focused: Bool
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: calculator.plotting ? "chart.xyaxis.line" : "plus.forwardslash.minus")
                    .font(.system(size: 18)).foregroundStyle(.secondary).frame(width: 22)
                TextField("Calculate, convert or plot", text: $query)
                    .textFieldStyle(.plain).font(.system(size: 20)).focused($focused)
                    .onSubmit { if calculator.evaluatedQuery == query { calculator.copy() } }
                if !query.isEmpty {
                    Button { query = ""; focused = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }.buttonStyle(.plain).accessibilityLabel("Clear expression")
                }
            }.padding(.horizontal, 24).frame(height: 52)
            Group {
                if calculator.plotting {
                    PlotResult(model: calculator.graph, query: $query)
                } else if calculator.hasContent && (calculator.evaluatedQuery == query || calculator.hasRates) {
                    CalculatorAnswerView(model: calculator, replaceQuery: { query = $0 })
                } else if calculator.pending {
                    ProgressView().controlSize(.small).frame(maxHeight: .infinity)
                } else if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    HStack(spacing: 10) {
                        ForEach(["18% of 240", "8 km in mi", "today", "sin(x)"], id: \.self) { example in
                            Button { query = example; focused = true } label: {
                                Text(example).padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(.primary.opacity(0.05), in: Capsule())
                            }.buttonStyle(.plain)
                        }
                        Spacer()
                    }.font(.system(size: 13)).padding(.horizontal, 22).frame(height: 64)
                } else {
                    Text("Check the expression or try a function such as sin(x).")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).frame(height: 64)
                }
            }.transition(PanelMotion.current.transition)
        }.frame(maxHeight: .infinity, alignment: .top)
            .animation(PanelMotion.current.animation, value: calculator.plotting)
            .onAppear { focused = true; calculator.update(query) }
    }
}

struct PlotResult: View {
    @ObservedObject var model: CalculatorGraphModel
    @Binding var query: String
    var expand: (() -> Void)?
    @State private var trace: CGPoint?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(spacing: 0) {
            CalculatorPlot(trace: $trace, model: model)
                .frame(height: 280).background(.primary.opacity(0.025))
                .clipShape(RoundedRectangle(cornerRadius: 16))
            if !model.variables.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(model.variables, id: \.self) { key in
                            HStack {
                                Text(key)
                                Slider(value: Binding(get: { model.parameters[key] ?? 1 },
                                    set: { model.parameters[key] = $0; model.update() }), in: -10...10, step: 0.1)
                                    .accessibilityLabel("Parameter " + key)
                                Text(model.parameters[key] ?? 1, format: .number.precision(.fractionLength(1)))
                                    .monospacedDigit().frame(width: 44, alignment: .trailing)
                            }.font(.system(size: 13)).frame(height: 34)
                        }
                    }
                }.frame(height: CGFloat(min(3, model.variables.count)) * 34).padding(.horizontal, 9)
            }
            HStack(spacing: 10) {
                if let error = model.error {
                    Text(error).lineLimit(1).help(error)
                } else if let trace {
                    Text("x  \(Self.format(trace.x))     y  \(Self.format(trace.y))").monospacedDigit()
                } else if let input = model.input, input.expressions.count > 1 {
                    ForEach(Array(input.expressions.prefix(6).enumerated()), id: \.offset) { i, text in
                        Button {
                            if !model.hidden.insert(i).inserted { model.hidden.remove(i) }
                        } label: {
                            HStack(spacing: 5) {
                                Circle().fill(curveColor(i, scheme)).frame(width: 7, height: 7)
                                Text(text).lineLimit(1)
                            }.opacity(model.hidden.contains(i) ? 0.4 : 1)
                        }.help("Show or hide " + text)
                    }
                } else {
                    Text("Drag to pan · Hover to inspect").lineLimit(1)
                }
                Spacer(minLength: 4)
                Button { model.zoom(1.25) } label: { Image(systemName: "minus") }.help("Zoom out")
                Button { model.zoom(0.8) } label: { Image(systemName: "plus") }.help("Zoom in")
                Button { model.reset() } label: { Image(systemName: "arrow.counterclockwise") }.help("Reset graph")
                if let expand {
                    Button(action: expand) { HStack { Text("Calculator"); LauncherKeycap(text: "↩") } }
                } else {
                    Button { query += "; " } label: { Label("Curve", systemImage: "plus") }
                        .disabled((model.input?.expressions.count ?? 0) >= 6 || query.trimmingCharacters(in: .whitespaces).hasSuffix(";"))
                }
            }.font(.system(size: 12)).foregroundStyle(.secondary)
                .buttonStyle(LauncherHoverStyle()).frame(height: 56).padding(.horizontal, 6)
        }.padding(.horizontal, 20).padding(.top, 8).onChange(of: query) { trace = nil }
    }
    private static func format(_ value: CGFloat) -> String {
        Double(value).formatted(.number.precision(.significantDigits(1...5)))
    }
}

private func curveColor(_ index: Int, _ scheme: ColorScheme) -> Color {
    if index == 0 { return .primary }
    let palette = scheme == .dark ? [0x96cdfb, 0xf28fad, 0x95d7a7, 0xc9cbff, 0xf2b27f]
        : [0x3f78b5, 0xc85f65, 0x4f8a67, 0x8278b8, 0xcc7a3a]
    let rgb = palette[(index - 1) % palette.count]
    return Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
}
private struct CalculatorPlot: View {
    @Binding var trace: CGPoint?
    @ObservedObject var model: CalculatorGraphModel
    @Environment(\.colorScheme) private var scheme
    @State private var dragStart: CGPoint?
    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let xmin = model.xmin
                let xmax = model.xmax
                let ymin = model.center.y - model.span.height / 2
                let ymax = model.center.y + model.span.height / 2
                func px(_ x: Double) -> Double { (x - xmin) / (xmax - xmin) * size.width }
                func py(_ y: Double) -> Double { (ymax - y) / (ymax - ymin) * size.height }
                func ticks(_ range: Double) -> Double {
                    let base = pow(10, floor(log10(range / 6)))
                    return [1.0, 2, 5, 10].map { $0 * base }.first { range / $0 <= 8 } ?? base * 10
                }
                let sx = ticks(model.span.width)
                let sy = ticks(model.span.height)
                for x in stride(from: ceil(xmin / sx) * sx, through: xmax, by: sx) {
                    var line = Path()
                    line.move(to: CGPoint(x: px(x), y: 0))
                    line.addLine(to: CGPoint(x: px(x), y: size.height))
                    context.stroke(
                        line, with: .color(.primary.opacity(abs(x) < sx * 0.01 ? 0.25 : 0.08)), lineWidth: 1)
                    if abs(x) > sx * 0.01, px(x) > 20, px(x) < size.width - 20 {
                        context.draw(
                            Text(x, format: .number.precision(.significantDigits(1...4))).font(
                                SwitcharooTypography.ui(size: 11)
                            ).foregroundColor(.secondary),
                            at: CGPoint(x: px(x), y: size.height - 13))
                    }
                }
                for y in stride(from: ceil(ymin / sy) * sy, through: ymax, by: sy) {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: py(y)))
                    line.addLine(to: CGPoint(x: size.width, y: py(y)))
                    context.stroke(
                        line, with: .color(.primary.opacity(abs(y) < sy * 0.01 ? 0.25 : 0.08)), lineWidth: 1)
                    if abs(y) > sy * 0.01, py(y) > 14, py(y) < size.height - 14 {
                        context.draw(
                            Text(y, format: .number.precision(.significantDigits(1...4))).font(
                                SwitcharooTypography.ui(size: 11)
                            ).foregroundColor(.secondary),
                            at: CGPoint(x: 20, y: py(y)))
                    }
                }
                context.draw(
                    Text("x").font(SwitcharooTypography.ui(size: 11)).foregroundColor(.secondary),
                    at: CGPoint(x: size.width - 10, y: min(size.height - 12, max(12, py(0) - 12))))
                context.draw(
                    Text("y").font(SwitcharooTypography.ui(size: 11)).foregroundColor(.secondary),
                    at: CGPoint(x: min(size.width - 12, max(12, px(0) + 12)), y: 12))
                context.clip(to: Path(CGRect(origin: .zero, size: size)))
                for (index, curve) in model.curves.enumerated() where !model.hidden.contains(index) {
                    var path = Path()
                    var previous: CGPoint?
                    for sample in curve.points {
                        guard sample.count == 2, let x = sample[0], let y = sample[1], y.isFinite else {
                            previous = nil
                            continue
                        }
                        let point = CGPoint(x: px(x), y: py(y))
                        guard abs(point.y) < size.height * 4 else {
                            previous = nil
                            continue
                        }
                        if let previous, abs(point.y - previous.y) < size.height * 0.8 {
                            path.addLine(to: point)
                        } else {
                            path.move(to: point)
                        }
                        previous = point
                    }
                    let dashes: [[CGFloat]] = [[], [6, 4], [2, 3], [10, 3, 2, 3], [12, 5], [2, 3, 2, 6]]
                    context.stroke(
                        path, with: .color(curveColor(index, scheme)),
                        style: StrokeStyle(lineWidth: 2, dash: dashes[index % 6]))
                }
                if let trace {
                    let dot = CGRect(x: px(trace.x) - 4, y: py(trace.y) - 4, width: 8, height: 8)
                    context.fill(Path(ellipseIn: dot), with: .color(.primary))
                }
            }.contentShape(Rectangle()).onContinuousHover { phase in
                guard case .active(let p) = phase, dragStart == nil else { trace = nil; return }
                let x = model.xmin + p.x / geometry.size.width * model.span.width
                let y = model.center.y + (0.5 - p.y / geometry.size.height) * model.span.height
                var best = Double.infinity
                var nearest: CGPoint?
                for (i, curve) in model.curves.enumerated() where !model.hidden.contains(i) {
                    for pt in curve.points {
                        guard pt.count == 2, let a = pt[0], let b = pt[1] else { continue }
                        let score = hypot((x - a) / model.span.width * 2, (y - b) / model.span.height)
                        if score < best { best = score; nearest = CGPoint(x: a, y: b) }
                    }
                }
                trace = nearest
            }.gesture(
                DragGesture().onChanged { value in
                    if dragStart == nil { dragStart = model.center }
                    guard let start = dragStart else { return }
                    model.center = CGPoint(
                        x: start.x - value.translation.width / geometry.size.width * model.span.width,
                        y: start.y + value.translation.height / geometry.size.height * model.span.height)
                    trace = nil
                    model.update(manual: true)
                }.onEnded { _ in dragStart = nil }
            )
            .accessibilityLabel("Graph of calculator expressions. Drag to pan; use zoom controls to change range.")
        }
    }
}
