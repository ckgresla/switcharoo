import Combine
import Foundation

/// Plot intent is explicit or inferred from a free x. Ordinary equations in x
/// belong to the equation solver. Do not turn app names or "2 x 3" into plots.
struct PlotInput: Equatable {
    let expressions: [String]
    let variables: [String]
    let implicit: Bool
    init?(_ query: String) {
        guard query.utf8.count <= 1600 else { return nil }
        var text = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard text.contains("x") || text.contains("y") || text.hasPrefix("plot ") || text.hasPrefix("graph ") else { return nil }
        let explicit = text.hasPrefix("plot ") || text.hasPrefix("graph ")
        if explicit { text = String(text.dropFirst(text.hasPrefix("plot ") ? 5 : 6)) }
        text = text.replacingOccurrences(of: "²", with: "^2").replacingOccurrences(of: "³", with: "^3")
            .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "÷", with: "/")
        let parts = text.components(separatedBy: ";").map {
            $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(
                of: #"^f\s*\(\s*x\s*\)\s*="#, with: "y =", options: .regularExpression)
        }
        guard let first = parts.first, !first.isEmpty else { return nil }
        if !explicit {
            if first.contains("=") {
                guard first.range(of: #"(?<![a-z])y(?![a-z])"#, options: .regularExpression) != nil else { return nil }
            } else {
                guard first.range(of: #"(?<![a-z])x(?![a-z0-9])"#, options: .regularExpression) != nil,
                    first.range(of: #"\d\s*x\s*\d"#, options: .regularExpression) == nil,
                    first.range(of: #"[a-z]{2,}\s+x\b"#, options: .regularExpression) == nil,
                    first.range(of: #"\bx\s+[a-z]{2,}"#, options: .regularExpression) == nil else { return nil }
            }
        }
        expressions = parts
        implicit = parts.contains { $0.contains("=") && $0.range(of: #"^y\s*="#, options: .regularExpression) == nil }
        let words = parts.flatMap { $0.split { !$0.isLetter } }
        variables = Set(words.filter { $0.count == 1 && "abcdfghijklmnopqrstuvwz".contains($0) }.map(String.init)).sorted()
    }
}

final class CalculatorGraphModel: ObservableObject {
    private let evaluate: CalculatorModel.Evaluator
    private(set) var input: PlotInput?
    @Published private(set) var curves: [CalculatorCurve] = []
    @Published private(set) var error: String?
    @Published var parameters: [String: Double] = [:]
    @Published var center = CGPoint.zero
    @Published var span = CGSize(width: 20, height: 10)
    @Published var hidden = Set<Int>()
    private var pending: DispatchWorkItem?
    private var evaluation: DispatchWorkItem?
    private var generation = 0
    private var fit = true
    var xmin: Double { center.x - span.width / 2 }
    var xmax: Double { center.x + span.width / 2 }
    var variables: [String] { input?.variables ?? [] }
    init(evaluate: @escaping CalculatorModel.Evaluator) { self.evaluate = evaluate }
    func replace(_ value: PlotInput?) {
        guard value != input else { return }
        input = value
        curves = []
        hidden = []
        error = nil
        parameters = parameters.filter { variables.contains($0.key) }
        reset()
    }
    func update(manual: Bool = false) {
        generation &+= 1
        let current = generation
        pending?.cancel()
        evaluation?.cancel()
        guard let input else { return }
        if manual { fit = false }
        guard input.expressions.count <= 6 else { error = "Use up to six curves"; return }
        let job = DispatchWorkItem { [weak self] in
            guard let self, current == self.generation else { return }
            self.evaluation = self.evaluate([
                "mode": "graph", "expressions": input.expressions,
                "xmin": self.xmin, "xmax": self.xmax, "a": self.parameters["a"] ?? 1,
                "ymin": self.center.y - self.span.height/2, "ymax": self.center.y + self.span.height/2,
                "parameters": Dictionary(uniqueKeysWithValues: input.variables.map { ($0, self.parameters[$0] ?? 1) }),
            ]) { [weak self] response in
                guard let self, current == self.generation else { return }
                self.curves = response.curves ?? []
                let values = self.curves.flatMap(\.points).compactMap { $0.count == 2 ? $0[1] : nil }
                    .filter { $0.isFinite && abs($0) < 1e14 }
                self.error = response.error ?? self.curves.compactMap(\.error).first
                    ?? (values.isEmpty ? "No real points in this range" : nil)
                if self.fit && !input.implicit && !values.isEmpty {
                    let sorted = values.sorted()
                    let trim = sorted.count / 100
                    let low = sorted[trim], high = sorted[sorted.count - 1 - trim]
                    self.center.y = (low + high) / 2
                    self.span.height = high == low ? max(4, abs(low) * 0.4) : max(1e-5, (high - low) * 1.32)
                }
            }
        }
        pending = job
        DispatchQueue.main.asyncAfter(deadline: .now() + (manual ? 0.035 : 0.085), execute: job)
    }
    func zoom(_ factor: Double) {
        let width = span.width * factor
        guard width > 0.00001, width < 1e7, span.height * factor > 1e-8 else { return }
        span = CGSize(width: width, height: span.height * factor)
        update(manual: true)
    }
    func reset() {
        fit = true
        center = .zero
        span = CGSize(width: 20, height: 10)
        update()
    }
}
