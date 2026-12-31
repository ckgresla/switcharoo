import Foundation

struct CountdownState: Codable, Equatable {
    var duration: TimeInterval = 25 * 60
    var deadline: Date?
    var pausedRemaining: TimeInterval?
    var finished = false
    func remaining(at date: Date) -> TimeInterval {
        max(0, deadline.map { $0.timeIntervalSince(date) } ?? pausedRemaining ?? (finished ? 0 : duration))
    }
    var running: Bool { deadline != nil }
    mutating func start(seconds: TimeInterval, now: Date) {
        guard seconds.isFinite, seconds >= 1, seconds <= 86400 else { return }
        duration = seconds
        deadline = now.addingTimeInterval(seconds)
        pausedRemaining = nil
        finished = false
    }
    mutating func pause(now: Date) {
        guard running else { return }
        pausedRemaining = remaining(at: now)
        deadline = nil
        finished = pausedRemaining == 0
    }
    mutating func resume(now: Date) {
        guard let remaining = pausedRemaining, remaining > 0 else { return }
        deadline = now.addingTimeInterval(remaining)
        pausedRemaining = nil
    }
    mutating func reset() {
        deadline = nil
        pausedRemaining = nil
        finished = false
    }
    mutating func tick(now: Date) -> Bool {
        guard let deadline, deadline <= now else { return false }
        self.deadline = nil
        pausedRemaining = nil
        finished = true
        return true
    }
}

struct NamedCountdown: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var state = CountdownState()
    var displayName: String { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Timer" : name }
}
struct CountdownCollection: Codable, Equatable {
    var timers: [NamedCountdown] = []
    @discardableResult mutating func add(name: String, seconds: TimeInterval, now: Date) -> UUID? {
        guard timers.count < 64, seconds.isFinite, (1...86400).contains(seconds) else { return nil }
        var timer = NamedCountdown(name: String(name.prefix(80)))
        timer.state.start(seconds: seconds, now: now)
        timers.append(timer)
        return timer.id
    }
    mutating func update(_ id: UUID, _ change: (inout NamedCountdown) -> Void) {
        guard let index = timers.firstIndex(where: { $0.id == id }) else { return }
        change(&timers[index])
    }
    mutating func remove(_ id: UUID) { timers.removeAll { $0.id == id } }
    mutating func tick(now: Date) -> [UUID] {
        var finished: [UUID] = []
        for index in timers.indices { if timers[index].state.tick(now: now) { finished.append(timers[index].id) } }
        return finished
    }
}

enum TimerDuration {
    private static let words: [String: Int] = {
        let small = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split(separator: " ")
        var values = Dictionary(uniqueKeysWithValues: small.enumerated().map { (String($1), $0) })
        for (index, word) in "twenty thirty forty fifty sixty seventy eighty ninety".split(separator: " ").enumerated() {
            let base = (index + 2) * 10
            values[String(word)] = base
            for n in 1...9 {
                values["\(word) \(small[n])"] = base + n
                values["\(word)-\(small[n])"] = base + n
            }
        }
        values["a"] = 1
        values["an"] = 1
        return values
    }()

    // Bare m:ss stays a duration. "at" / "until" or a meridiem selects wall time.
    static func seconds(_ input: String, now: Date = Date(), calendar: Calendar = .autoupdatingCurrent) -> TimeInterval? {
        guard input.utf8.count <= 160 else { return nil }
        var trimmed = input.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .replacingOccurrences(of: "a.m.", with: "am").replacingOccurrences(of: "p.m.", with: "pm")
        if trimmed.hasPrefix("at ") || trimmed.hasPrefix("until ") || trimmed.hasSuffix("am")
            || trimmed.hasSuffix("pm") || trimmed == "noon" || trimmed == "midnight" {
            return wallTime(trimmed, now: now, calendar: calendar)
        }
        if trimmed.hasPrefix("in ") || trimmed.hasPrefix("for ") {
            trimmed = String(trimmed.drop(while: { $0 != " " }).dropFirst())
        }
        if trimmed.contains(where: \.isLetter) {
            let tokens = trimmed.replacingOccurrences(of: #"([0-9])([a-z])"#, with: "$1 $2", options: .regularExpression)
                .replacingOccurrences(of: #"([a-z])([0-9])"#, with: "$1 $2", options: .regularExpression)
                .split(separator: " ").map(String.init)
            var i = 0, last = 86401, total = 0
            while i < tokens.count {
                if i > 0 && tokens[i] == "and" { i += 1 }
                guard i + 1 < tokens.count else { return nil }
                let value: Int
                if let combined = words[tokens[i] + " " + tokens[i+1]] {
                    value = combined
                    i += 1
                } else if tokens[i].allSatisfy(\.isNumber), let n = Int(tokens[i]), n <= 86400 {
                    value = n
                } else if let n = words[tokens[i]] { value = n } else { return nil }
                i += 1
                guard i < tokens.count else { return nil }
                let scale: Int
                switch tokens[i] {
                case "h", "hr", "hrs", "hour", "hours": scale = 3600
                case "m", "min", "mins", "minute", "minutes": scale = 60
                case "s", "sec", "secs", "second", "seconds": scale = 1
                default: return nil
                }
                guard scale < last else { return nil }
                last = scale
                total += value * scale
                i += 1
            }
            return (1...86400).contains(total) ? Double(total) : nil
        }
        let parts = trimmed.split(
            separator: ":", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count),
            parts.allSatisfy({ !$0.isEmpty && $0.count <= 5 && $0.allSatisfy(\.isNumber) })
        else { return nil }
        let fields = parts.compactMap { Int($0) }
        guard fields.count == parts.count, fields.dropFirst().allSatisfy({ $0 < 60 }) else { return nil }
        let total = fields.count == 1 ? fields[0] * 60 : fields.reduce(0) { $0 * 60 + $1 }
        return (1...86400).contains(total) ? Double(total) : nil
    }
    private static func wallTime(_ input: String, now: Date, calendar: Calendar) -> TimeInterval? {
        var text = input
        if text.hasPrefix("until ") { text.removeFirst(6) }
        if text.hasPrefix("at ") { text.removeFirst(3) }
        if text == "noon" { text = "12pm" }
        if text == "midnight" { text = "12am" }
        let pm = text.hasSuffix("pm")
        let meridiem = pm || text.hasSuffix("am")
        if meridiem { text = String(text.dropLast(2)).trimmingCharacters(in: .whitespaces) }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let digits = parts.first else { return nil }
        let numeric = digits.count <= 2 && digits.allSatisfy(\.isNumber) ? Int(digits) : nil
        guard var hour = numeric ?? words[String(digits)], (0...23).contains(hour) else { return nil }
        var minute = 0
        if parts.count == 2 {
            guard parts[1].count == 2, parts[1].allSatisfy(\.isNumber),
                  let n = Int(parts[1]), n < 60 else { return nil }
            minute = n
        }
        if meridiem {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (pm ? 12 : 0)
        }
        // Strict matching skips nonexistent wall times. Consider both folds in autumn.
        let components = DateComponents(hour: hour, minute: minute, second: 0)
        return [Calendar.RepeatedTimePolicy.first, .last].compactMap { policy in
            calendar.nextDate(after: now, matching: components, matchingPolicy: .strict,
                              repeatedTimePolicy: policy)?.timeIntervalSince(now)
        }.filter { (1...86400).contains($0) }.min()
    }
    static func display(_ seconds: TimeInterval) -> String {
        let n = Int(ceil(max(0, seconds)))
        return n >= 3600
            ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
            : String(format: "%02d:%02d", n / 60, n % 60)
    }
}
