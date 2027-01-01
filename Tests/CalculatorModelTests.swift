import Foundation

@main struct CalculatorModelTests {
    @MainActor static func main() async throws {
        let center = NotificationCenter()
        let instant = Date().addingTimeInterval(86400)
        var zone = TimeZone(identifier: "Pacific/Honolulu")!
        let local = SystemTime(center: center, now: { instant }, readZone: { zone })
        let live = CalculatorModel(clock: local, evaluate: { _,_ in fatalError("clock must be local") })
        live.update("now")
        let original = live.answer?.value
        let old = zone
        zone = TimeZone(identifier: "Europe/Paris")!
        center.post(name: .NSSystemTimeZoneDidChange, object: nil)
        try await Task.sleep(nanoseconds: 100_000_000)
        precondition(live.answer?.value != original && live.canCopy)
        let east = TimeZone(identifier: "Pacific/Kiritimati")!
        let moved = SystemTime.rebase(day: instant, previous: instant, now: instant, from: old, to: east)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = east
        precondition(cal.startOfDay(for: instant) == moved)
        live.update("")
        print("System time zone refresh and travel across midnight passed")
        var calls: [(String,(CalculatorResponse)->Void)] = []
        let clock = CalculatorModel(evaluate:{ _,_ in fatalError("now must not wait for IPC") })
        clock.update("NOW")
        precondition(clock.canCopy && clock.answer?.kind == "Date & time")
        for fragment in ["now mi", "now minus", "now minus tom", "now minus tomorrow in mi"] {
            clock.update(fragment)
            try await Task.sleep(for: .milliseconds(130))
            precondition(!clock.pending && !clock.canCopy && clock.answer?.kind == "Date & time")
        }
        for complete in ["now in Tokyo", "now minus tomorrow", "now + 2h", "today plus 2 days",
                         "now minus tomorrow in min", "now minus tomorrow in minutes", "8 km in mi"] {
            precondition(!TemporalInput.unfinished(complete), complete)
        }
        clock.update("")
        precondition(!clock.canCopy && clock.answer == nil)
        let model = CalculatorModel(liveClock:false,evaluate:{ request,completion in
            calls.append((request["query"] as! String,completion)); return DispatchWorkItem {}
        })
        func pause(_ ms: UInt64) async { try? await Task.sleep(nanoseconds:ms*1_000_000) }
        let four = CalculatorAnswer(value:"4",raw:"4",kind:"Calculation")
        model.update("2"); await pause(40); model.update("2+"); await pause(40); model.update("2+2")
        await pause(70); precondition(calls.isEmpty,"no evaluation during continuous typing")
        await pause(80); precondition(calls.count == 1 && calls[0].0 == "2+2")
        calls[0].1(.init(result:four)); precondition(model.canCopy && model.answer == four)
        model.update("2+3"); precondition(model.answer == four && !model.canCopy,"keep old result but never copy it")
        await pause(150); precondition(calls.count == 2)
        model.update("2+4"); calls[1].1(.init(result:.init(value:"5",raw:"5",kind:"Calculation")))
        precondition(model.answer == four,"ignore stale completion")
        await pause(150); calls[2].1(.init(result:.init(value:"6",raw:"6",kind:"Calculation")))
        precondition(model.canCopy && model.answer?.value == "6")
        model.update("2+"); await pause(150); calls[3].1(.init(incomplete:true))
        precondition(model.answer?.value == "6" && !model.canCopy,"incomplete input retains stable result")
        model.update(""); precondition(!model.hasContent && !model.canCopy)
        model.update("3+3"); model.update(""); await pause(150)
        precondition(calls.count == 4,"clear cancels scheduled evaluation")

        precondition(CalculatorModel.inputDelay(for:"now") == 0.02)
        precondition(CalculatorModel.inputDelay(for:" TODAY ") == 0.02)
        precondition(CalculatorModel.inputDelay(for:"2+2") == 0.1)
        precondition(CalculatorModel.inputDelay(for:"now +") == 0.1)
        model.update("now"); await pause(60)
        precondition(calls.count == 5 && calls[4].0 == "now","clock keyword uses the fast path")
        model.update("now + 2h"); calls[4].1(.init(result:four))
        precondition(model.answer == nil && !model.canCopy,"fast keywords still reject stale replies")
        model.update("")

        for q in ["today", "now", "xcode", "6 x 7", "5x4", "2x+3=11", "x^2 - 5x + 6 = 0", "8 km in mi"] {
            precondition(PlotInput(q) == nil, q)
        }
        for q in ["sin(x)", "x²", "y = sin(x)", "f(x)=2x + 1", "a*x+b", "plot 4", "x^2+y^2=4"] {
            precondition(PlotInput(q) != nil, q)
        }
        precondition(PlotInput("a*x+b; sin(x)")?.variables == ["a","b"])
        var requests = [([String:Any], (CalculatorResponse) -> Void)]()
        let plot = CalculatorModel(liveClock:false, evaluate:{ input, callback in
            requests.append((input,callback)); return DispatchWorkItem {}
        })
        plot.update("today"); await pause(90)
        requests[0].1(.init(result: four))
        plot.update("sin(x)")
        precondition(plot.plotting && plot.answer == nil && !plot.canCopy)
        await pause(180)
        precondition(requests[1].0["expressions"] as? [String] == ["sin(x)"])
        let samples = CalculatorCurve(points: [[-1,-1], [0,0], [1,1]])
        requests[1].1(.init(curves: [samples]))
        precondition(plot.graph.span.height < 3 && plot.graph.curves.count == 1)
        plot.update("cos(x)"); await pause(180)
        plot.update("today")
        requests[2].1(.init(curves: [samples]))
        precondition(!plot.plotting && plot.graph.curves.isEmpty)
        await pause(100)
        requests[3].1(.init(result:four))
        precondition(plot.canCopy && plot.graph.input == nil)
        print("Graph routing, auto-fit, equation solver precedence and stale graph cancellation passed")

        var rateCalls = 0
        let currency = CalculatorModel(evaluate:{ request,completion in
            DispatchQueue.main.async {
                if let rates = request["rates"] as? [String:String],rates["USD-EUR"] == "0.9" {
                    completion(.init(result:.init(value:"€90.00",raw:"90 EUR",kind:"Unit conversion")))
                } else { completion(.init(currencyRequests:[.init(source:"USD",target:"EUR",historical:false)])) }
            }
            return DispatchWorkItem {}
        },rateProvider:{ source,target,_ in
            rateCalls += 1
            return .init(quote:.init(source:source,target:target,rate:Decimal(string:"0.9")!,quotedAt:Date(),fetchedAt:Date(),provider:"Test provider"),stale:false)
        })
        currency.update("100 USD in EUR"); await pause(350)
        precondition(currency.canCopy && currency.answer?.raw == "90 EUR" && rateCalls == 1)
        precondition(currency.attribution?.contains("Test provider") == true)
        currency.refresh(); await pause(350); precondition(rateCalls == 2)

        print("Calculator interaction checks passed (debounce, cancellation, stale completion and rates)")
    }
}
