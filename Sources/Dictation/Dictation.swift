import AVFoundation
import AppKit
import SwiftUI

struct SpeechCatalog: Decodable {
    struct Model: Decodable, Identifiable {
        let id, name, description: String
        let installed, managed: Bool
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
        _ arguments: [String], progress: @escaping (String) -> Void = { _ in }
    ) throws -> Data {
        let process = Process()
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
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(
            deadline: .now() + (arguments.first == "--fetch" ? 1850 : 90), execute: deadline)
        defer {
            deadline.cancel()
            if process.isRunning { process.terminate() }
        }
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
    private lazy var engine = AVAudioEngine()
    let session: VoiceSession
    init(session: VoiceSession) { self.session = session }
    private var attached = false
    func start() throws {
        let node = engine.inputNode
        let source = node.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0,
            let target = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true),
            let converter = AVAudioConverter(from: source, to: target)
        else { throw WorkspaceError("Connect a microphone and try again.") }
        node.installTap(onBus: 0, bufferSize: 1024, format: source) { [weak self] buffer, _ in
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
            self.session.push(pointer, count: Int(output.frameLength))
        }
        attached = true
        if !session.isStopped { try engine.start() }
    }
    func stop() {
        guard attached else { return }
        engine.inputNode.removeTap(onBus: 0)
        attached = false
        engine.stop()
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
    var captureReady: Bool { phase == .recording && microphone?.session.captureReady == true }
    private let captureQueue = DispatchQueue(label: "switcharoo.microphone", qos: .userInitiated)
    private var finalMeter = SpeechEnvelope()
    private(set) var processingStarted: Date?
    var meter: SpeechEnvelope { microphone?.session.meter ?? finalMeter }
    private func resetMeter() {
        processingStarted = nil
        finalMeter = SpeechEnvelope()
    }
    @Published private(set) var liveText = ""
    @Published private(set) var showsLiveText = false
    @Published var compact = false {
        didSet {
            // A second press during the closing animation can reopen
            // the same panel before the previous dismissal finishes.
            resetMeter()
            showsLiveText = compact && Workspace.shared.config.liveDictation == true
            liveText = ""
            if oldValue && !compact { LauncherController.shared.resize() }
        }
    }
    func togglePreview() {
        guard compact && phase == .recording else { return }
        showsLiveText.toggle()
        liveText = ""
        microphone?.session.setPreview(showsLiveText ? previewHandler() : nil)
        LauncherController.shared.resize()
    }
    private func previewHandler() -> (String) -> Void {
        let token = revision
        return { [weak self] line in
            DispatchQueue.main.async {
                guard let self, self.revision == token, self.phase == .recording, self.showsLiveText else { return }
                self.liveText = line
            }
        }
    }
    @Published var started = Date()
    private func reveal() { compact = false }
    private let worker = DispatchQueue(label: "switcharoo.dictation", qos: .userInitiated)
    private var lastScan = Date.distantPast
    func scan(start: Bool = false) {
        guard download == nil, phase == .idle else { return }
        if start {
            VoiceHistory.shared.visible = false
            if model?.installed == true && Date().timeIntervalSince(lastScan) < 30 {
                begin()
                return
            }
        }
        let token = revision
        worker.async {
            let result = Result {
                try JSONDecoder().decode(SpeechCatalog.self, from: VoiceHelper.run(["--models"]))
            }
            DispatchQueue.main.async {
                guard token == self.revision, self.phase == .idle else { return }
                do {
                    self.catalog = try result.get()
                    self.lastScan = Date()
                    if start {
                        if self.model?.installed == true { self.begin() } else { self.reveal() }
                    }
                } catch { self.issue = error.localizedDescription; self.reveal() }
            }
        }
    }
    func fetch(keep: Bool = false) {
        guard let model, download == nil, phase == .idle, !model.managed, model.installed == keep else { return }
        issue = ""
        download = keep ? "Copying…" : "Starting download…"
        worker.async {
            let result = Result {
                try VoiceHelper.run([keep ? "--keep" : "--fetch", model.id]) { mb in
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
    func cancel(keepOverlay: Bool = false) {
        revision += 1
        if !keepOverlay { compact = false }
        if let mic = microphone {
            mic.session.cancel()
            captureQueue.async { mic.stop() }
            microphone = nil
        }
        phase = .idle
    }
    func begin() {
        guard phase == .idle, let model, model.installed else { return }
        issue = ""
        resetMeter()
        phase = .preparing
        let token = revision
        AVCaptureDevice.requestAccess(for: .audio) { allowed in
            DispatchQueue.main.async {
                guard token == self.revision else { return }
                guard allowed else {
                    self.phase = .idle
                    self.reveal()
                    self.issue = "Allow microphone access in System Settings → Privacy & Security."
                    return
                }
                do {
                    let vocabulary = try VoiceVocabulary.saved.packet()
                    let decoder = SpeechDecoder(model: model.id, vocabulary: vocabulary)
                    let session = VoiceSession(preview: self.showsLiveText ? self.previewHandler() : nil, decode: decoder.decode)
                    let mic = Microphone(session: session)
                    self.microphone = mic
                    self.captureQueue.async {
                        guard !session.isStopped else { return }
                        do {
                            try mic.start()
                            guard !session.isStopped else { mic.stop(); return }
                            DispatchQueue.main.async {
                                guard token == self.revision, self.microphone === mic else { return }
                                self.started = Date()
                                self.phase = .recording
                                if Workspace.shared.config.voiceFeedback == true { NSSound(named: "Tink")?.play() }
                            }
                        } catch {
                            mic.stop()
                            DispatchQueue.main.async {
                                guard token == self.revision, self.microphone === mic else { return }
                                self.microphone = nil
                                self.phase = .idle
                                self.reveal()
                                self.issue = error.localizedDescription
                            }
                        }
                    }
                } catch {
                    self.phase = .idle
                    self.reveal()
                    self.issue = error.localizedDescription
                }
            }
        }
    }
    func finish(insert: Bool = false) {
        guard let mic = microphone, phase == .recording else { return }
        finalMeter = mic.session.meter
        processingStarted = Date()
        microphone = nil
        phase = .decoding
        captureQueue.async { mic.stop() }
        if Workspace.shared.config.voiceFeedback == true { NSSound(named: "Pop")?.play() }
        let token = revision
        let archive = Workspace.shared.config.saveDictations == false ? nil : VoiceHistory.shared.archive
        // Finish persistence even if the panel closes while decoding. A closed
        // or superseded session must never deliver text into a different app.
        mic.session.finish(archive: archive) { output in
            DispatchQueue.main.async {
                if VoiceHistory.shared.visible { VoiceHistory.shared.reload() }
                guard token == self.revision else {
                    if output.saveFailed {
                        self.transcript += "\n" + output.text
                        self.issue = "History unavailable. Copy your text before closing."
                    }
                    return
                }
                self.phase = .idle
                if output.partial { self.issue = "Couldn’t transcribe part of this recording. Review before inserting." }
                else if output.saveFailed { self.issue = "Couldn’t save to history. Copy your text before closing." }
                else if output.text.isEmpty { self.issue = "No speech detected." }
                else if insert, LauncherController.shared.isVisible, LauncherController.shared.model.route == .dictation {
                    let config = Workspace.shared.config
                    let delivery = output.text + (config.voiceTrailingSpace == true ? " " : "")
                    let target = config.copyVoiceOnly == true ? nil : LauncherController.shared.voiceTarget
                    TextDelivery.insert(delivery, restore: config.restoreVoiceClipboard != false,
                                        destination: .recorded(target))
                    return
                }
                if !output.text.isEmpty {
                    self.transcript += (self.transcript.isEmpty ? "" : " ") + output.text
                }
                self.reveal()
            }
        }
    }
}

enum TextDelivery {
    static func copy(_ text: String, to board: NSPasteboard = .general) {
        board.clearContents()
        board.setString(text, forType: .string)
    }
    enum Destination {
        case application
        case reviewed
        case recorded(DictationTarget?)

        func accepts(_ current: @autoclosure () -> DictationTarget?) -> Bool {
            switch self {
            case .application: return true
            case .reviewed: return current() != nil
            case .recorded(let original): return original != nil && original == current()
            }
        }
    }

    static func insert(_ text: String, restore: Bool = false, destination: Destination = .application,
                       board: NSPasteboard = .general) {
        let launcher = LauncherController.shared
        let pid = launcher.previousFocus.applicationPID
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var restoreFocus = true
        if case .recorded(let target) = destination {
            // Do not reactivate an old window after the user switched focus.
            restoreFocus = front == ProcessInfo.processInfo.processIdentifier
            guard let target, target.pid == pid, restoreFocus || front == pid else {
                copy(text, to: board)
                launcher.dismiss(restoreFocus: restoreFocus)
                return
            }
        }
        let saved = restore ? ClipboardSnapshot(board: board) : nil
        copy(text, to: board)
        let change = board.changeCount
        launcher.dismiss(restoreFocus: restoreFocus)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            guard let pid, pid != ProcessInfo.processInfo.processIdentifier,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  board.changeCount == change, AXIsProcessTrusted() else {
                if case .application = destination { NSSound.beep() }
                return
            }
            // Check the live destination immediately before posting. Returning
            // here leaves the transcript in place, even with restoration enabled.
            guard destination.accepts(DictationTarget.capture()),
                  let down = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: false),
                  board.changeCount == change,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
            for event in [down, up] {
                event.flags = .maskCommand
                event.postToPid(pid)
            }
            if let saved {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    saved.restore(on: board, ifUnchanged: change)
                }
            }
        }
    }
}
