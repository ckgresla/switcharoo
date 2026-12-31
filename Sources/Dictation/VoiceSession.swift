import Foundation

struct VoiceShortcutState {
    enum Action { case begin, finish, toggle, ignore }
    private var held: Bool?
    mutating func event(pressed: Bool, hold: Bool) -> Action {
        if pressed {
            guard held == nil else { return .ignore }
            held = hold
            return hold ? .begin : .toggle
        }
        defer { held = nil }
        return held == true ? .finish : .ignore
    }
}

/// Split near pauses. The PCM buffer is reused, and decoded chunks are released
/// throughout a long recording. The serial decoder preserves speech order.
final class VoiceSession {
    struct Output {
        let text: String
        let partial: Bool
        let saveFailed: Bool
    }
    private let lock = NSLock()
    private var pending = Data()
    private var stopped = false
    private var cancelled = false
    private var level = 0.0
    private var receivedSamples = false
    var captureReady: Bool {
        lock.lock()
        defer { lock.unlock() }
        return receivedSamples && !stopped
    }
    private let queue = DispatchQueue(label: "switcharoo.speech.chunks", qos: .userInitiated)
    private let decode: (Data) throws -> String
    private var words = [String]()
    private var failed = false
    private var quietSamples = 0
    private var preview: ((String) -> Void)?
    private var previewGeneration = 0
    func setPreview(_ handler: ((String) -> Void)?) {
        lock.lock()
        defer { lock.unlock() }
        previewGeneration &+= 1
        preview = handler
        // Switching on during a pause can still recognize the recent speech.
        previewSamples = pending.count / 2
        speechSincePreview = !pending.isEmpty
    }
    private var previewBusy = false
    private var previewSamples = 0
    private var speechSincePreview = false
    init(preview: ((String) -> Void)? = nil, decode: @escaping (Data) throws -> String) {
        self.preview = preview
        self.decode = decode
    }
    var amplitude: Double {
        lock.lock()
        defer { lock.unlock() }
        return level
    }
    func push(_ bytes: UnsafePointer<Int16>, count: Int) {
        guard count > 0 else { return }
        var peak = 0
        for i in stride(from: 0, to: count, by: 4) { peak = max(peak, abs(Int(bytes[i]))) }
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        receivedSamples = true
        level = min(1, Double(peak) / 8500)
        quietSamples = peak < 550 ? quietSamples + count : 0
        pending.append(UnsafeRawPointer(bytes).assumingMemoryBound(to: UInt8.self), count: count * 2)
        if pending.count >= 32_000 * 50 || (pending.count >= 32_000 * 25 && quietSamples >= 4000) {
            flush()
        } else if let preview {
            previewSamples += count
            speechSincePreview = speechSincePreview || peak >= 550
            guard !previewBusy, speechSincePreview, previewSamples >= 16_000 else { return }
            // A slow inference skips intermediate frames instead of queuing audio.
            // Keep all the original samples for the independent final transcript.
            previewBusy = true
            previewSamples = 0
            speechSincePreview = false
            let generation = previewGeneration
            let sample = Data(pending.suffix(6 * 32_000))
            queue.async {
                self.lock.lock()
                let skip = self.stopped || self.previewGeneration != generation
                self.lock.unlock()
                let interim = skip ? nil : try? self.decode(sample)
                self.lock.lock()
                self.previewBusy = false
                let active = !self.stopped && self.previewGeneration == generation
                self.lock.unlock()
                if active, let interim, !interim.isEmpty { preview(interim) }
            }
        }
    }
    private func flush() {
        previewSamples = 0
        speechSincePreview = false
        guard !pending.isEmpty else { return }
        var bytes = pending
        pending = Data()
        quietSamples = 0
        if bytes.count < 3200 { bytes.append(Data(count: 3200 - bytes.count)) }
        let chunk = bytes
        queue.async {
            self.lock.lock()
            let skip = self.cancelled
            self.lock.unlock()
            guard !skip else { return }
            do {
                let text = try self.decode(chunk).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { self.words.append(text) }
            } catch { self.failed = true }
        }
    }
    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
        stopped = true
        pending = Data()
    }
    func finish(archive: VoiceArchive?, completion: @escaping (Output) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        stopped = true
        flush()
        queue.async {
            let text = self.words.joined(separator: " ")
            var saveFailed = false
            if !text.isEmpty, let archive {
                do { try archive.record(text) } catch { saveFailed = true }
            }
            completion(Output(text: text, partial: self.failed, saveFailed: saveFailed))
        }
    }
}
