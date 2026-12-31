import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement
import os

private let trace = Logger(subsystem: "systems.wafer.switcharoo", category: "diagnostics")
private let tracing = ProcessInfo.processInfo.environment["SWITCHAROO_TRACE"] == "1"
func switcharooLog(_ message: @autoclosure () -> String) {
    guard tracing else { return }
    let line = message()
    trace.debug("\(line,privacy:.private)")
}

// MARK: - Bootstrap ------------------------------------------------------------
@main
struct SwitcharooMain {
    static func main() {
        if CommandLine.arguments.contains("--calculator-worker") {
            CalculatorWorker.run()
            return
        }
        if CommandLine.arguments.contains("--voice-check") {
            do {
                // Exercise the production chunker and history write with an
                // isolated, disposable archive and caller-supplied mono PCM.
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: folder) }
                let archive = VoiceArchive(directory: folder)
                let vocabulary = try VoiceVocabulary().packet()
                let decoder = SpeechDecoder(model: "auto", vocabulary: vocabulary)
                let live = CommandLine.arguments.contains("--live")
                let shown = DispatchSemaphore(value: 0)
                let preview: (String) -> Void = { line in
                    if !line.isEmpty { shown.signal() }
                }
                let session = VoiceSession(preview: live ? preview : nil, decode: decoder.decode)
                var remainder = Data()
                while let chunk = try FileHandle.standardInput.read(upToCount: 32_000), !chunk.isEmpty {
                    remainder.append(chunk)
                    let count = remainder.count / 2
                    if count == 0 { continue }
                    var samples = [Int16](repeating: 0, count: count)
                    _ = samples.withUnsafeMutableBytes { remainder.copyBytes(to: $0) }
                    samples.withUnsafeBufferPointer { session.push($0.baseAddress!, count: count) }
                    remainder.removeFirst(count * 2)
                }
                guard remainder.isEmpty else { throw WorkspaceError("Invalid PCM length") }
                if live {
                    precondition(shown.wait(timeout: .now() + 12) == .success, "No interim recognition")
                    let partialHistory = try archive.recent()
                    precondition(partialHistory.isEmpty)
                }
                let done = DispatchSemaphore(value: 0)
                session.finish(archive: archive) { output in
                    precondition(!output.partial && !output.saveFailed)
                    done.signal()
                }
                done.wait()
                let entries = try VoiceArchive(directory: folder).recent()
                guard entries.count == 1 else { throw WorkspaceError("Missing test dictation") }
                FileHandle.standardOutput.write(try JSONEncoder().encode(entries[0].text))
            } catch {
                print(error)
                exit(1)
            }
            return
        }
        if CommandLine.arguments.contains("--default-workspace") {
            if let data = try? Workspace.encode(WorkspaceConfiguration()) { FileHandle.standardOutput.write(data) }
            return
        }
        if let index = CommandLine.arguments.firstIndex(of: "--validate-workspace") {
            do {
                guard index + 1 < CommandLine.arguments.count,
                    let data = try Workspace.read(URL(fileURLWithPath: CommandLine.arguments[index + 1]))
                else { throw WorkspaceError("Missing configuration") }
                _ = try Workspace.decode(data)
                print("Valid workspace")
            } catch {
                print(error)
                exit(1)
            }
            return
        }
        if CommandLine.arguments.contains("--reload-workspace") {
            DistributedNotificationCenter.default().postNotificationName(
                .init("systems.wafer.switcharoo.reload"), object: nil, userInfo: nil, deliverImmediately: true)
            return
        }
        let nsApp = NSApplication.shared
        let delegate = App()
        nsApp.delegate = delegate
        nsApp.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { nsApp.run() }
    }
}
