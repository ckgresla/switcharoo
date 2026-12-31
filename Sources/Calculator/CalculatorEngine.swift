import Darwin
import Foundation
import JavaScriptCore

struct CalculatorColorFormat: Codable, Equatable {
    var name: String
    var value: String
}
struct CalculatorAnswer: Codable, Equatable {
    var value: String
    var raw: String
    var kind: String
    var error: Bool?
    var unavailable: Bool?
    var swap: String?
    var rgba: [Double]?
    var formats: [CalculatorColorFormat]?
    var canCopy: Bool { error != true && unavailable != true }
}
struct CalculatorCurve: Codable {
    var points: [[Double?]]
    var error: String?
}
struct CalculatorResponse: Codable {
    var result: CalculatorAnswer?
    var curves: [CalculatorCurve]?
    var error: String?
    var currencyRequests: [CalculatorCurrencyRequest]?
    var incomplete: Bool?
}

// The worker has no AppKit lifecycle or native objects exposed to JavaScript.
// Parent requests have a deadline; an expensive expression only loses this worker.
enum CalculatorWorker {
    static func run() {
        // Frameworks sometimes print diagnostics to stdout. Keep these out
        // of the line-delimited reply stream so they cannot desync requests.
        let fd = dup(STDOUT_FILENO)
        guard fd >= 0, dup2(STDERR_FILENO, STDOUT_FILENO) >= 0 else { return }
        let channel = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        func respond(_ json: String) { channel.write(Data((json + "\n").utf8)) }
        let soulver = SoulverCalculator()
        guard let context = JSContext() else { return }
        for file in ["math-14.8.1", "calculator-core", "calculator-native", "calculator-phrases", "culori-4.0.2", "calculator-color"] {
            guard let url = Bundle.main.url(forResource: file, withExtension: "js"),
                let source = try? String(contentsOf: url, encoding: .utf8)
            else { return }
            context.evaluateScript(source)
            guard context.exception == nil else { return }
        }
        guard let handler = context.objectForKeyedSubscript("switcharooNativeCalculate"), !handler.isUndefined
        else { return }
        respond("{\"ready\":true}")

        while let line = readLine() {
            guard line.utf8.count <= 8192 else {
                respond("{\"error\":\"Expression is too long\"}")

                continue
            }
            if let data = line.data(using: .utf8),
                var request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                request["mode"] as? String != "graph"
            {
                if let query = request["query"] as? String, query.count <= 400,
                    let color = context.objectForKeyedSubscript("switcharooColor")?.call(withArguments: [query]),
                    !color.isNull, !color.isUndefined, let json = color.toString()
                {
                    respond(json)

                    continue
                }
                context.exception = nil
                if let query = request["query"] as? String, query.count <= 400,
                    let bridge = context.objectForKeyedSubscript("switcharooPhrase"),
                    let data = bridge.call(withArguments: [query, request["locale"] as? String ?? Locale.current.identifier]),
                    !data.isNull, !data.isUndefined, let message = data.toString(),
                    let payload = try? JSONSerialization.jsonObject(with: Data(message.utf8)) as? [String: Any]
                {
                    if let rewritten = payload["query"] as? String { request["query"] = rewritten }
                    else { respond(message); continue }
                }
                context.exception = nil
                let reply = soulver.evaluate(request)
                if let encoded = try? JSONEncoder().encode(reply),
                    let json = String(data: encoded, encoding: .utf8)
                {
                    respond(json)
                } else {
                    respond("{}")
                }

                continue
            }
            context.exception = nil
            let response = handler.call(withArguments: [line])?.toString()
            respond(context.exception == nil ? response ?? "{}" : "{\"error\":\"Check expression\"}")

        }
    }
}

final class CalculatorEngine {
    static let shared = CalculatorEngine()
    private let queue = DispatchQueue(label: "switcharoo.calculator", qos: .userInitiated)
    private var process: Process?
    private var workerZone = ""
    var systemZone: () -> String = { TimeZone.autoupdatingCurrent.identifier }
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()
    private let executable: URL
    init(executable: URL = Bundle.main.executableURL!) { self.executable = executable }
    func prewarm() {
        // Initializing Soulver is costlier than a warm evaluation. Do it before typing.
        evaluate([
            "query": "now", "locale": Locale.current.identifier,
            "rem": UserDefaults.standard.object(forKey: "calculator.rem") as? Double ?? 16,
            "automaticUnits": UserDefaults.standard.object(forKey: "calculator.automaticUnits") as? Bool ?? true,
        ]) { _ in }
    }
    func stop() { queue.async { self.reset() } }
    @discardableResult func evaluate(_ request: [String: Any], completion: @escaping (CalculatorResponse) -> Void)
        -> DispatchWorkItem
    {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let reply: CalculatorResponse
            do {
                guard self.start(), let process = self.process else { throw WorkerError.unavailable }
                let deadline = self.deadline(for: process, seconds: 2)
                defer { deadline.cancel() }
                var data = try JSONSerialization.data(withJSONObject: request)
                data.append(10)
                try self.input?.write(contentsOf: data)
                guard let line = self.readLine() else { throw WorkerError.unavailable }
                reply = try JSONDecoder().decode(CalculatorResponse.self, from: line)
            } catch {
                self.reset()
                reply = CalculatorResponse(error: "Calculation unavailable or too complex")
            }
            DispatchQueue.main.async { completion(reply) }
        }
        queue.async(execute: work)
        return work
    }
    private enum WorkerError: Error { case unavailable }
    private func start() -> Bool {
        let zone = systemZone()
        if process?.isRunning == true && zone == workerZone { return true }
        reset()
        let process = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        process.executableURL = executable
        // JavaScriptCore and Soulver both cache local calendar data at startup.
        process.environment = ProcessInfo.processInfo.environment.merging(["TZ": zone]) { _, new in new }
        workerZone = zone
        process.arguments = ["--calculator-worker"]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        self.process = process
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let deadline = deadline(for: process, seconds: 5)
        defer { deadline.cancel() }
        guard let line = readLine(), String(data: line, encoding: .utf8)?.contains("\"ready\":true") == true else {
            reset()
            return false
        }
        return true
    }
    private func deadline(for process: Process, seconds: Double) -> DispatchWorkItem {
        let work = DispatchWorkItem {
            guard process.isRunning else { return }
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: work)
        return work
    }
    private func readLine() -> Data? {
        while buffer.count < 2_000_000 {
            if let end = buffer.firstIndex(of: 10) {
                let line = buffer.prefix(upTo: end)
                buffer.removeSubrange(...end)
                return Data(line)
            }
            guard let output else { return nil }
            let data = output.availableData
            guard !data.isEmpty else { return nil }
            buffer.append(data)
        }
        return nil
    }
    private func reset() {
        try? input?.close()
        try? output?.close()
        if process?.isRunning == true { process?.terminate() }
        process = nil
        input = nil
        output = nil
        buffer.removeAll(keepingCapacity: true)
    }
}
