import Foundation

/// One local model per recording. VoiceSession serializes calls so an interim
/// prediction and a final chunk never compete for the model or the reply pipe.
final class SpeechDecoder {
    private let model: String
    private let vocabulary: Data
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?

    init(model: String, vocabulary: Data) {
        self.model = model
        self.vocabulary = vocabulary
    }
    deinit { close() }
    private func close() {
        try? input?.close()
        try? output?.close()
        if let process, process.isRunning { process.terminate() }
        input = nil
        output = nil
        process = nil
    }
    private func start() throws {
        let child = Process()
        let request = Pipe()
        let reply = Pipe()
        child.executableURL = Bundle.main.executableURL?.deletingLastPathComponent()
            .appendingPathComponent("switcharoo-voice")
        child.arguments = ["--dictate", model]
        child.standardInput = request
        child.standardOutput = reply
        child.standardError = FileHandle.nullDevice
        _ = fcntl(request.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try child.run()
        process = child
        input = request.fileHandleForWriting
        output = reply.fileHandleForReading
        try input?.write(contentsOf: vocabulary)
    }
    func decode(_ audio: Data) throws -> String {
        do {
            if process?.isRunning != true { close(); try start() }
            guard let process, let input, let output else { throw Failure.unavailable }
            let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 90, execute: deadline)
            defer { deadline.cancel() }
            var count = UInt32(audio.count / 2).littleEndian
            try input.write(contentsOf: Data(bytes: &count, count: 4))
            try input.write(contentsOf: audio)
            var line = Data()
            while line.count < 2_000_000 {
                let bytes = output.availableData
                guard !bytes.isEmpty else { throw Failure.unavailable }
                line.append(bytes)
                if line.last == 10 { return try JSONDecoder().decode(String.self, from: line) }
            }
            throw Failure.unavailable
        } catch {
            close()
            throw error
        }
    }
    private enum Failure: Error { case unavailable }
}
