import Foundation

@main struct CountdownTests {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 10000)
        var timer = CountdownState()
        timer.start(seconds: 60, now: now)
        assert(timer.remaining(at: now.addingTimeInterval(20)) == 40)
        timer.pause(now: now.addingTimeInterval(20))
        assert(timer.remaining(at: now.addingTimeInterval(200)) == 40)
        timer.resume(now: now.addingTimeInterval(200))
        assert(timer.remaining(at: now.addingTimeInterval(215)) == 25)
        let restored = try JSONDecoder().decode(CountdownState.self, from: JSONEncoder().encode(timer))
        assert(restored == timer && restored.remaining(at: now.addingTimeInterval(235)) == 5)
        assert(timer.tick(now: now.addingTimeInterval(250)))
        assert(!timer.tick(now: now.addingTimeInterval(251)))
        assert(timer.finished && timer.remaining(at: now.addingTimeInterval(250)) == 0)
        timer.reset()
        assert(!timer.finished && !timer.running && timer.remaining(at: now) == 60)
        timer.start(seconds: .nan, now: now)
        assert(!timer.running)
        timer.start(seconds: 0, now: now)
        assert(!timer.running)
        timer.start(seconds: 86401, now: now)
        assert(!timer.running)
        timer.start(seconds: 1, now: now)
        assert(timer.running)
        var collection = CountdownCollection()
        let tea = collection.add(name: "Tea", seconds: 120, now: now)!
        let focus = collection.add(name: "Focus", seconds: 1500, now: now)!
        assert(tea != focus && collection.timers.count == 2)
        collection.update(tea) { $0.state.pause(now: now.addingTimeInterval(30)) }
        assert(collection.timers[0].state.remaining(at: now.addingTimeInterval(60)) == 90)
        assert(collection.timers[1].state.remaining(at: now.addingTimeInterval(60)) == 1440)
        collection.update(focus) { $0.name = "Reading" }
        assert(collection.timers[0].name == "Tea" && collection.timers[1].name == "Reading")
        let savedCollection = try JSONDecoder().decode(
            CountdownCollection.self, from: JSONEncoder().encode(collection))
        assert(savedCollection == collection)
        collection.update(tea) { $0.state.resume(now: now.addingTimeInterval(60)) }
        assert(collection.tick(now: now.addingTimeInterval(151)) == [tea])
        assert(collection.timers[1].state.running)
        assert(collection.tick(now: now.addingTimeInterval(152)).isEmpty)
        collection.remove(tea)
        assert(collection.timers.count == 1 && collection.timers[0].id == focus)
        assert(collection.add(name: "Invalid", seconds: 0, now: now) == nil)
        let duplicateName = collection.add(name: "Reading", seconds: 20, now: now)!
        assert(duplicateName != focus)
        collection.update(duplicateName) { $0.name = "" }
        assert(collection.timers[1].displayName == "Timer")
        assert(TimerDuration.seconds("25") == 1500)
        assert(TimerDuration.seconds("1:02") == 62)
        assert(TimerDuration.seconds("1:30:10") == 5410)
        assert(TimerDuration.seconds("0:60") == nil)
        assert(TimerDuration.seconds("24:00:01") == nil)
        assert(TimerDuration.seconds("-1") == nil)
        assert(TimerDuration.seconds("1:") == nil)
        assert(TimerDuration.display(62.3) == "01:03")
        assert(TimerDuration.display(3600) == "1:00:00")
        assert(TimerDuration.seconds("25 min") == 1500)
        assert(TimerDuration.seconds("1h 15m 5s") == 4505)
        assert(TimerDuration.seconds("90s") == 90)
        assert(TimerDuration.seconds("24h 1m") == nil)
        assert(TimerDuration.seconds("1h3h") == nil)
        assert(TimerDuration.seconds("2min broken") == nil)
        assert(TimerDuration.seconds("0 s") == nil)
        assert(TimerDuration.seconds("3 minutes") == 180)
        assert(TimerDuration.seconds("3min20s") == 200)
        let base = ISO8601DateFormatter().date(from: "2026-12-30T17:40:00Z")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let examples: [(String, Double?)] = [
            ("two hours and 20 minutes", 8400), ("in two hours and twenty minutes", 8400),
            ("an hour and thirty-five minutes", 5700), ("twenty one seconds", 21),
            ("for 2h30m", 9000), ("at 6 pm", 1200), ("at 6:05 p.m.", 1500),
            ("at 18:30", 3000), ("until midnight", 22800), ("7:00 am", 48000),
            ("at noon", 66000), ("at seven pm", 4800), ("at 18:75", nil),
            ("at 15 pm", nil), ("1h and", nil), ("in", nil), ("two three hours", nil),
            ("at 5:40 pm", 86400), ("at 12 am", 22800), ("at 12 pm", 66000)
        ]
        for (input, expected) in examples {
            let value = TimerDuration.seconds(input, now: base, calendar: calendar)
            precondition(value == expected, "\(input) → \(String(describing: value))")
        }
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        precondition(TimerDuration.seconds("at 1 pm", now: base, calendar: calendar) == 1200)
        print(
            "Countdown: 63 checks passed (independent named timers, pause/resume, persistence, expiration, deletion, duration bounds)."
        )
    }
}
