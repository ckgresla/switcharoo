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

/// The decoder receives 16 kHz mono PCM. A fixed ring of 20 ms RMS readings
/// keeps the visible two seconds independent of UI frame rate and tap size.
struct SpeechEnvelope {
    private static let window = 320
    private static let count = 100
    private var samples = Array(repeating: 0.0, count: count)
    private var cursor = 0
    private var energy = 0.0
    private var reference = 1400.0
    private var frames = 0
    private var lastUpdate = Date.distantPast

    mutating func append(_ pcm: UnsafePointer<Int16>, count: Int, now: Date = .now) {
        for i in 0..<count {
            let input = Double(pcm[i])
            energy += input * input
            frames += 1
            if frames == Self.window {
                let rms = sqrt(energy / Double(Self.window))
                // Adapt to mic gain. A loud syllable raises the reference
                // immediately, then it falls by about 4 dB per second.
                reference = max(1400, rms, reference * 0.991)
                let level = max(0, rms - 96) / (reference - 96)
                samples[cursor] = pow(level, 2.4)
                cursor = (cursor + 1) % Self.count
                energy = 0
                frames = 0
            }
        }
        lastUpdate = now.addingTimeInterval(-Double(frames) / 16000)
    }

    func bars(count: Int, at time: Date) -> [Double] {
        // A small delay lets adjacent buffers interpolate instead of jumping
        // several columns with each microphone callback.
        let shift = min(Double(Self.count + 2), max(0, time.timeIntervalSince(lastUpdate) * 50))
        func sample(_ i: Int) -> Double {
            guard (0..<Self.count).contains(i) else { return 0 }
            return samples[(cursor + i) % Self.count]
        }
        return (0..<count).map { i in
            let x = Double(i) * Double(Self.count - 6) / Double(max(count - 1, 1)) + shift
            let left = Int(x)
            let fraction = x - Double(left)
            func filtered(_ j: Int) -> Double {
                let smoothed = 0.24 * sample(j - 1) + 0.52 * sample(j) + 0.24 * sample(j + 1)
                // The compact meter spans about three audio windows per bar.
                guard count < Self.count / 2 else { return smoothed }
                return max(smoothed, 0.50 * max(sample(j - 1), sample(j + 1)))
            }
            return filtered(left) * (1 - fraction) + filtered(left + 1) * fraction
        }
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
    private var envelope = SpeechEnvelope()
    var meter: SpeechEnvelope {
        lock.lock()
        defer { lock.unlock() }
        return envelope
    }
    var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }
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
    func push(_ bytes: UnsafePointer<Int16>, count: Int) {
        guard count > 0 else { return }
        var peak = 0
        for i in stride(from: 0, to: count, by: 4) { peak = max(peak, abs(Int(bytes[i]))) }
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        receivedSamples = true
        envelope.append(bytes, count: count)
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
