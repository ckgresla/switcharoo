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
                var input = Data()
                while input.count <= 5_760_000,
                    let chunk = try FileHandle.standardInput.read(upToCount: 64_000), !chunk.isEmpty
                {
                    input.append(chunk)
                }
                guard input.count <= 5_760_000 && input.count.isMultiple(of: 2) else {
                    throw WorkspaceError("Invalid PCM length")
                }
                let output = try VoiceHelper.run(["--transcribe"], audio: input)
                FileHandle.standardOutput.write(output)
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
