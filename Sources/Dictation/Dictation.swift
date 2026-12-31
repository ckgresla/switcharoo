import AVFoundation
import AppKit
import SwiftUI

struct SpeechCatalog: Decodable {
    struct Model: Decodable, Identifiable {
        let id, name, description: String
        let installed: Bool
        let size_mb: Int
    }
    let selected: String?
    let models: [Model]
}

private final class ErrorSink: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = Data()
    func append(_ part: Data) {
        lock.lock()
        defer { lock.unlock() }
        if bytes.count < 1024 { bytes.append(part.prefix(1024)) }
    }
    var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return bytes
    }
}
/// The helper owns resolution, model storage, downloads and inference. Swift
/// only passes catalog IDs and mono PCM. A separate process bounds model memory.
enum VoiceHelper {
    static func run(
        _ arguments: [String], audio: Data? = nil,
        progress: @escaping (String) -> Void = { _ in }
    ) throws -> Data {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        let errorSink = ErrorSink()
        errors.fileHandleForReading.readabilityHandler = { file in
            let part = file.availableData
            if part.isEmpty { file.readabilityHandler = nil } else { errorSink.append(part) }
        }
        defer { errors.fileHandleForReading.readabilityHandler = nil }
        process.executableURL = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(
            "switcharoo-voice")
        process.arguments = arguments
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        // A failed model load can close stdin during a long audio write.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(
            deadline: .now() + (arguments.first == "--fetch" ? 1850 : 90), execute: deadline)
        defer {
            deadline.cancel()
            if process.isRunning { process.terminate() }
        }
        if let audio {
            var count = UInt32(audio.count / 2).littleEndian
            try input.fileHandleForWriting.write(contentsOf: Data(bytes: &count, count: 4))
            try input.fileHandleForWriting.write(contentsOf: audio)
        }
        try input.fileHandleForWriting.close()
        var data = Data()
        while true {
            let part = output.fileHandleForReading.availableData
            if part.isEmpty { break }
            data.append(part)
            if let last = String(decoding: part, as: UTF8.self).split(separator: "\n").last {
                progress(String(last))
            }
        }
        process.waitUntilExit()
        let error = errorSink.data
        guard process.terminationStatus == 0 else {
            throw WorkspaceError(
                String(decoding: error.prefix(280), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty ?? "Voice worker stopped. Try again.")
        }
        return data
    }
}

extension String { fileprivate var nilIfEmpty: String? { isEmpty ? nil : self } }

/// No recording is written to disk. The tap is the only writer.
private final class Microphone {
    let engine = AVAudioEngine()
    private var samples = Data()
    private let lock = NSLock()
    private var attached = false
    func start() throws {
        let node = engine.inputNode
        let source = node.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0,
            let target = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true),
            let converter = AVAudioConverter(from: source, to: target)
        else { throw WorkspaceError("Connect a microphone and try again.") }
        node.installTap(onBus: 0, bufferSize: 4096, format: source) { [weak self] buffer, _ in
            let frames = AVAudioFrameCount(ceil(Double(buffer.frameLength) * 16000 / source.sampleRate)) + 32
            guard let self, let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: frames) else { return }
            var sent = false
            var error: NSError?
            converter.convert(to: output, error: &error) { _, status in
                if sent {
                    status.pointee = .noDataNow
                    return nil
                }
                sent = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil, let pointer = output.int16ChannelData?[0] else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            let remaining = 180 * 32000 - self.samples.count
            self.samples.append(
                UnsafeRawPointer(pointer).assumingMemoryBound(to: UInt8.self),
                count: min(remaining, Int(output.frameLength) * 2))
        }
        attached = true
        try engine.start()
    }
    @discardableResult func stop() -> Data {
        if attached {
            engine.inputNode.removeTap(onBus: 0)
            attached = false
        }
        engine.stop()
        lock.lock()
        defer { lock.unlock() }
        return samples
    }
    deinit { stop() }
}

final class Dictation: ObservableObject {
    static let shared = Dictation()
    enum Phase { case idle, preparing, recording, decoding }
    @Published private(set) var phase = Phase.idle
    @Published var transcript = ""
    @Published var catalog: SpeechCatalog?
    @Published var issue = ""
    @Published var download: String?
    @Published var choice = UserDefaults.standard.string(forKey: "voice.model") ?? "auto" {
        didSet { UserDefaults.standard.set(choice, forKey: "voice.model") }
    }
    var model: SpeechCatalog.Model? {
        catalog?.models.first { $0.id == (choice == "auto" ? catalog?.selected : choice) }
    }
    private var microphone: Microphone?
    private var revision = 0
    private var deadline: Timer?
    private let worker = DispatchQueue(label: "switcharoo.dictation", qos: .userInitiated)
    func scan(start: Bool = false) {
        guard download == nil, phase == .idle else { return }
        let token = revision
        worker.async {
            let result = Result {
                try JSONDecoder().decode(SpeechCatalog.self, from: VoiceHelper.run(["--models"]))
            }
            DispatchQueue.main.async {
                do {
                    self.catalog = try result.get()
                    if start && token == self.revision && self.model?.installed == true { self.begin() }
                } catch { self.issue = error.localizedDescription }
            }
        }
    }
    func fetch() {
        guard let model, !model.installed, download == nil else { return }
        issue = ""
        download = "Starting download…"
        worker.async {
            let result = Result {
                try VoiceHelper.run(["--fetch", model.id]) { mb in
                    DispatchQueue.main.async { self.download = "\(mb) MB of about \(model.size_mb) MB" }
                }
            }
            DispatchQueue.main.async {
                self.download = nil
                if case .failure(let error) = result { self.issue = error.localizedDescription }
                self.scan()
            }
        }
    }
    func cancel() {
        revision += 1
        deadline?.invalidate()
        microphone?.stop()
        microphone = nil
        phase = .idle
    }
    func begin() {
        guard phase == .idle, model?.installed == true else { return }
        issue = ""
        phase = .preparing
        let token = revision
        AVCaptureDevice.requestAccess(for: .audio) { allowed in
            DispatchQueue.main.async {
                guard token == self.revision else { return }
                guard allowed else {
                    self.phase = .idle
                    self.issue = "Allow microphone access in System Settings → Privacy & Security."
                    return
                }
                do {
                    let mic = Microphone()
                    try mic.start()
                    self.microphone = mic
                    self.phase = .recording
                    self.deadline = Timer.scheduledTimer(withTimeInterval: 180, repeats: false) {
                        [weak owner = self] _ in owner?.finish()
                    }
                } catch {
                    self.phase = .idle
                    self.issue = error.localizedDescription
                }
            }
        }
    }
    func finish(insert: Bool = false) {
        guard let mic = microphone, let id = model?.id, phase == .recording else { return }
        let audio = mic.stop()
        deadline?.invalidate()
        microphone = nil
        guard audio.count >= 3200 else {
            issue = "Recording too short. Try again."
            phase = .idle
            return
        }
        phase = .decoding
        let token = revision
        worker.async {
            let result = Result {
                try JSONDecoder().decode(String.self, from: VoiceHelper.run(["--transcribe", id], audio: audio))
            }
            DispatchQueue.main.async {
                guard token == self.revision else { return }
                self.phase = .idle
                do {
                    let text = try result.get()
                    if text.isEmpty {
                        self.issue = "No speech detected."
                    } else if insert, LauncherController.shared.isVisible,
                        LauncherController.shared.model.route == .dictation
                    {
                        TextDelivery.insert(text)
                    } else {
                        self.transcript += (self.transcript.isEmpty ? "" : " ") + text
                    }
                } catch { self.issue = error.localizedDescription }
            }
        }
    }
}

struct DictationPage: View {
    @ObservedObject private var voice = Dictation.shared
    @ObservedObject var launcher: LauncherModel
    @ObservedObject private var shortcuts = AppShortcuts.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "waveform").font(.title2)
                Text("On-device dictation").font(.headline)
                Spacer()
                if let catalog = voice.catalog {
                    Picker("Model", selection: $voice.choice) {
                        Text("Automatic").tag("auto")
                        ForEach(catalog.models) { model in Text(model.name).tag(model.id) }
                    }.labelsHidden().fixedSize().disabled(voice.phase != .idle || voice.download != nil)
                }
            }
            if let model = voice.model {
                Text(model.name + "  ·  " + model.description).foregroundStyle(.secondary)
                if model.installed {
                    TextEditor(text: $voice.transcript).font(.system(size: 17)).lineSpacing(5)
                        .scrollContentBackground(.hidden).padding(12)
                        .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
                        .overlay {
                            if voice.transcript.isEmpty {
                                VStack(spacing: 12) {
                                    Image(systemName: voice.phase == .recording ? "waveform" : "mic")
                                        .font(.system(size: 30, weight: .light))
                                    Text(
                                        voice.phase == .recording
                                            ? "Listening…"
                                            : voice.phase == .decoding ? "Transcribing…" : "Ready to record"
                                    )
                                    .font(.system(size: 17, weight: .medium))
                                    HStack {
                                        LauncherKeycap(
                                            text: WMRecorderButton.label(shortcuts.configuration[.dictation]))
                                        Text(
                                            voice.phase == .recording
                                                ? "Stop and insert into the previous app"
                                                : "Start or stop and insert")
                                    }.font(.system(size: 12)).foregroundStyle(.secondary)
                                }.allowsHitTesting(false)
                            }
                        }
                    HStack {
                        switch voice.phase {
                        case .recording:
                            Button("Stop & review") { voice.finish() }.keyboardShortcut(.return, modifiers: [])
                            Button("Cancel", action: voice.cancel)
                            Text("Listening…").foregroundStyle(.secondary)
                        case .decoding:
                            ProgressView().controlSize(.small)
                            Text("Transcribing…")
                        case .preparing: Text("Preparing microphone…")
                        case .idle:
                            Button("Record", action: voice.begin).buttonStyle(ToolButton(prominent: true))
                                .keyboardShortcut("d", modifiers: [.command, .shift])
                            Spacer()
                            if !voice.transcript.isEmpty {
                                Button("Clear") { voice.transcript = "" }
                                Button("Save snippet") { launcher.editSnippet(voice.transcript) }
                                Button("Copy") { TextDelivery.copy(voice.transcript) }
                                Button("Insert") { TextDelivery.insert(voice.transcript) }.keyboardShortcut(
                                    .return, modifiers: .command)
                            }
                        }
                    }.buttonStyle(ToolButton())
                } else if let progress = voice.download {
                    ProgressView().controlSize(.small)
                    Text(progress)
                } else {
                    Button("Download \(model.name) · \(model.size_mb) MB", action: voice.fetch).buttonStyle(
                        ToolButton(prominent: true))
                }
            }
            if !voice.issue.isEmpty { Text(voice.issue).foregroundStyle(.secondary).textSelection(.enabled) }
            Text("Audio stays in memory. Record up to three minutes at a time.").font(.caption).foregroundStyle(
                .secondary)
            Spacer(minLength: 0)
        }.padding(.horizontal, 26).padding(.vertical, 14)

    }
}

enum TextDelivery {
    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    /// Insert only into the previous app when it actually regains focus.
    static func insert(_ text: String) {
        let launcher = LauncherController.shared
        let pid = launcher.previousFocus.applicationPID
        copy(text)
        let change = NSPasteboard.general.changeCount
        launcher.dismiss(restoreFocus: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            guard let pid, pid != ProcessInfo.processInfo.processIdentifier,
                NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                NSPasteboard.general.changeCount == change, AXIsProcessTrusted()
            else {
                NSSound.beep()
                return
            }
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: down)
                event?.flags = .maskCommand
                event?.postToPid(pid)
            }
        }
    }
}
