import AppKit
import Combine
import Foundation

/// Only settled input is evaluated. A stale answer stays visible but cannot be copied.
final class CalculatorModel: ObservableObject {
    typealias Evaluator = ([String: Any], @escaping (CalculatorResponse) -> Void) -> DispatchWorkItem
    typealias RateProvider = (String, String, Bool) async throws -> ExchangeRateSnapshot
    @Published private(set) var answer: CalculatorAnswer?
    @Published private(set) var error: String?
    @Published private(set) var pending = false
    @Published private(set) var attribution: String?
    @Published private(set) var hasRates = false
    var didChange: (() -> Void)?
    let graph: CalculatorGraphModel
    @Published private(set) var plotting = false
    var workspaceHeight: CGFloat {
        if plotting { return 104 + graphHeight }
        return hasContent ? 260 : 176
    }
    var graphHeight: CGFloat { 344 + 34 * CGFloat(min(3, graph.variables.count)) }
    private let evaluate: Evaluator
    private let liveClock: Bool
    private var minuteTimer: Timer?
    private let clock: SystemTime
    private var clockUpdates: AnyCancellable?
    private var suspended = false
    private let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()
    func suspendClock() {
        suspended = true
        minuteTimer?.invalidate()
        minuteTimer = nil
    }
    private func updateTime() {
        let now = clock.now()
        timeFormatter.locale = .autoupdatingCurrent
        timeFormatter.timeZone = clock.zone
        let value = timeFormatter.string(from: now)
        let answer = CalculatorAnswer(value: value, raw: value, kind: "Date & time")
        commit(.init(result: answer), text: query, snapshots: [], current: generation)
        let next = Calendar.current.dateInterval(of: .minute, for: now)?.end ?? now.addingTimeInterval(60)
        let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in self?.updateTime() }
        minuteTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    private let rateProvider: RateProvider
    private var generation = 0
    private var debounce: DispatchWorkItem?
    private var evaluation: DispatchWorkItem?
    private var network: Task<Void, Never>?
    private(set) var query = ""
    private(set) var evaluatedQuery = ""
    var isDraft: Bool { !plotting && !query.isEmpty && query != evaluatedQuery }
    var canCopy: Bool { !pending && query == evaluatedQuery && answer?.canCopy == true }
    var hasContent: Bool { plotting || answer != nil || error != nil || hasRates }
    init(
        liveClock: Bool = true, clock: SystemTime = .shared,
        evaluate: @escaping Evaluator = { CalculatorEngine.shared.evaluate($0, completion: $1) },
        rateProvider: @escaping RateProvider = {
            try await ExchangeRateService.shared.quote(source: $0, target: $1, forceRefresh: $2)
        }
    ) {
        self.liveClock = liveClock
        self.clock = clock
        self.evaluate = evaluate
        graph = CalculatorGraphModel(evaluate: evaluate)
        self.rateProvider = rateProvider
        if liveClock {
            clockUpdates = clock.$zone.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self, !self.suspended, !self.query.isEmpty else { return }
                if !self.hasRates { self.update(self.query, force: true) }
            }
        }
    }
    deinit {
        minuteTimer?.invalidate()
        debounce?.cancel()
        evaluation?.cancel()
        network?.cancel()
    }
    static func inputDelay(for text: String) -> TimeInterval {
        // Complete clock/date keywords are unambiguous; partial expressions still settle.
        let keyword = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Allow a short pause before switching to app results for "n", "no", etc.
        if TemporalInput.clockPrefix(keyword) { return 0.24 }
        return ["now", "today", "tomorrow", "yesterday"].contains(keyword) ? 0.02 : 0.1
    }
    func update(_ text: String, force: Bool = false) {
        guard force || text != query else { return }
        suspendClock()
        suspended = false
        query = text
        generation += 1
        let current = generation
        debounce?.cancel()
        evaluation?.cancel()
        network?.cancel()
        let plot = PlotInput(text)
        graph.replace(plot)
        if plotting != (plot != nil) { plotting = plot != nil }
        guard !plotting, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            answer = nil
            error = nil
            attribution = nil
            hasRates = false
            pending = false
            evaluatedQuery = ""
            didChange?()
            return
        }
        if liveClock && TemporalInput.isClock(text) {
            updateTime()
            return
        }
        // Cancel earlier work but never let the worker reinterpret a fragment
        // as a new clock, app search or conversion.
        if TemporalInput.unfinished(text) {
            if pending { pending = false }
            else { objectWillChange.send() }
            return
        }
        if !pending { pending = true }
        let work = DispatchWorkItem { [weak self] in self?.calculate(text, current: current, force: force) }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.inputDelay(for: text), execute: work)
    }
    private func calculate(
        _ text: String, current: Int, force: Bool, rates: [String: String] = [:],
        snapshots: [ExchangeRateSnapshot] = []
    ) {
        guard current == generation else { return }
        var request: [String: Any] = [
            "query": text, "locale": Locale.current.identifier,
            "rem": 16,
            "automaticUnits": true,
        ]
        request["rates"] = rates
        evaluation = evaluate(request) { [weak self] response in
            guard let self, current == self.generation else { return }
            if let missing = response.currencyRequests, !missing.isEmpty {
                guard missing.count <= 12, rates.count < 24, !missing.contains(where: { $0.historical }) else {
                    self.commit(
                        .init(error: "Historical or complex currency rates unavailable"), text: text,
                        snapshots: [], current: current)
                    return
                }
                guard missing.contains(where: { rates[$0.source + "-" + $0.target] == nil }) else {
                    self.commit(.init(error: "Rate unavailable"), text: text, snapshots: [], current: current)
                    return
                }
                if !self.hasContent {
                    self.hasRates = true
                    self.didChange?()
                }
                self.network = Task { @MainActor [weak self] in
                    guard let self else { return }
                    do {
                        var supplied = rates
                        var allSnapshots = snapshots
                        for pair in missing where supplied[pair.source + "-" + pair.target] == nil {
                            let snapshot = try await self.rateProvider(pair.source, pair.target, force)
                            try Task.checkCancellation()
                            supplied[pair.source + "-" + pair.target] =
                                NSDecimalNumber(decimal: snapshot.quote.rate).stringValue
                            allSnapshots.append(snapshot)
                        }
                        guard current == self.generation else { return }
                        self.calculate(
                            text, current: current, force: force, rates: supplied, snapshots: allSnapshots)
                    } catch {
                        guard !Task.isCancelled, current == self.generation else { return }
                        self.commit(
                            .init(error: (error as? LocalizedError)?.errorDescription ?? "Rates unavailable"),
                            text: text, snapshots: [], current: current)
                    }
                }
                return
            }
            self.commit(response, text: text, snapshots: snapshots, current: current)
        }
    }
    private func commit(
        _ response: CalculatorResponse, text: String, snapshots: [ExchangeRateSnapshot], current: Int
    ) {
        guard current == generation else { return }
        if response.incomplete == true {
            pending = false
            didChange?()
            return
        }
        answer = response.result
        error = response.error
        evaluatedQuery = text
        pending = false
        hasRates = !snapshots.isEmpty
        if let oldest = snapshots.min(by: { $0.quote.quotedAt < $1.quote.quotedAt }) {
            let format = DateFormatter()
            format.dateStyle = .medium
            format.timeStyle = .short
            attribution =
                (snapshots.contains(where: { $0.stale }) ? "Cached · " : "") + oldest.quote.provider + " · "
                + format.string(from: oldest.quote.quotedAt)
        } else {
            attribution = nil
        }
        didChange?()
    }
    func refresh() { update(query, force: true) }
    func copy(raw: Bool = false, includeQuery: Bool = false, questionOnly: Bool = false) {
        guard canCopy, let answer else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(
            questionOnly ? query : includeQuery ? query + " = " + answer.value : raw ? answer.raw : answer.value,
            forType: .string)
    }
}
