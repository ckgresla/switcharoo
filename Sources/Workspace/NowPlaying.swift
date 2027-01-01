import AppKit
import Combine
import ImageIO

/// A single system session. Its last snapshot stays in memory through stops.
struct PlayingTrack {
    var bundle: String
    var pid: pid_t?
    var title: String
    var artist: String
    var duration: Double
    var position: Double
    var playing: Bool
    var stamp = Date()
    var rate = 1.0
    var commands: Set<Int>?
    var seekable = true
    var connected = true
    var artwork: NSImage?
    var identity: [String] { [bundle, title, artist, String(duration)] }

    func current(_ date: Date) -> Double {
        let seconds = position + (playing ? date.timeIntervalSince(stamp) * rate : 0)
        return min(duration, max(0, seconds))
    }
    mutating func disconnect(at date: Date) {
        position = current(date)
        playing = false
        connected = false
    }
    func supports(_ id: Int) -> Bool { connected && (commands?.contains(id) ?? true) }
    var toggle: Int { supports(2) ? 2 : playing ? 1 : 0 }
    func seek(_ fraction: Double) -> [String]? {
        guard duration > 0, connected, seekable, fraction.isFinite else { return nil }
        return ["seek", String(Int64((min(1, max(0, fraction)) * duration * 1e6).rounded()))]
    }

    static func parse(_ payload: [String: Any], now: Date = Date()) -> PlayingTrack? {
        guard let title = payload["title"] as? String, !title.isEmpty else { return nil }
        let pid = (payload["processIdentifier"] as? NSNumber)?.int32Value
        guard let bundle = payload["bundleIdentifier"] as? String ?? pid.map({ "process-\($0)" }) else { return nil }
        func number(_ key: String) -> Double? { (payload[key] as? NSNumber)?.doubleValue }
        let seconds = (number("durationMicros") ?? 0) / 1e6
        let position = number("elapsedTimeMicros").map { $0 / 1e6 }
        let timestamp = number("timestampEpochMicros").map { Date(timeIntervalSince1970: $0 / 1e6) }
        let rate = number("playbackRate") ?? 1
        let entries = payload["supportedCommands"] as? [[String: Any]]
        let enabled = entries?.compactMap { ($0["enabled"] as? Bool) == false ? nil : $0["id"] as? Int }
        var item = PlayingTrack(
            bundle: payload["parentApplicationBundleIdentifier"] as? String ?? bundle,
            pid: pid, title: title,
            artist: payload["artist"] as? String ?? payload["album"] as? String ?? "",
            duration: (0...31_536_000).contains(seconds) ? seconds : 0, position: position ?? 0,
            playing: payload["playing"] as? Bool ?? false, stamp: timestamp ?? now,
            rate: rate > 0 ? rate : 1, commands: enabled.map(Set.init),
            seekable: position != nil && payload["isAdvertisement"] as? Bool != true
                && (enabled?.contains(24) ?? true))
        if let encoded = payload["artworkData"] as? String,
           let bytes = Data(base64Encoded: encoded),
           let image = CGImageSourceCreateWithData(bytes as CFData, nil),
           let cover = CGImageSourceCreateThumbnailAtIndex(image, 0, [
             kCGImageSourceThumbnailMaxPixelSize: 144,
             kCGImageSourceCreateThumbnailFromImageAlways: true,
             kCGImageSourceCreateThumbnailWithTransform: true
           ] as CFDictionary) {
            item.artwork = NSImage(cgImage: cover, size: .zero)
        }
        return item
    }
}

/// The helper pushes changes. Reading, JSON and artwork decompression stay off the main thread.
final class MediaEvents {
    private var stream: Process?
    private let commands = DispatchQueue(label: "switcharoo.playback.controls", qos: .userInitiated)
    private static func process(_ args: [String]) -> Process {
        let job = Process()
        job.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        job.arguments = [Bundle.main.resourceURL!.appendingPathComponent("mediaremote-adapter.pl").path,
                         Bundle.main.privateFrameworksURL!.appendingPathComponent("MediaRemoteAdapter.framework").path] + args
        job.standardInput = FileHandle.nullDevice
        job.standardError = FileHandle.nullDevice
        job.standardOutput = FileHandle.nullDevice
        return job
    }
    func observe(change: @escaping (PlayingTrack?) -> Void, unavailable: @escaping () -> Void) {
        guard stream == nil else { return }
        let job = Self.process(["stream", "--no-diff", "--micros", "--debounce=80"])
        let pipe = Pipe()
        job.standardOutput = pipe
        do { try job.run() } catch { unavailable(); return }
        stream = job
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var pending = Data()
            while true {
                let bytes = pipe.fileHandleForReading.availableData
                if bytes.isEmpty { break }
                var start = bytes.startIndex
                while let end = bytes[start...].firstIndex(of: 10) {
                    pending.append(bytes[start..<end])
                    let line = pending
                    pending = Data()
                    start = bytes.index(after: end)
                    autoreleasepool {
                        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                              let payload = json["payload"] as? [String: Any] else { return }
                        let snapshot = PlayingTrack.parse(payload)
                        DispatchQueue.main.async { [weak self] in
                            if self?.stream === job { change(snapshot) }
                        }
                    }
                }
                pending.append(bytes[start...])
            }
            DispatchQueue.main.async { [weak self] in
                guard self?.stream === job else { return }
                self?.stream = nil
                unavailable()
            }
        }
    }
    func stop() {
        if let stream, stream.isRunning { stream.terminate() }
        stream = nil
    }
    func send(_ args: [String], failed: @escaping () -> Void) {
        commands.async {
            let job = Self.process(args)
            do {
                try job.run()
                job.waitUntilExit()
                if job.terminationStatus == 0 { return }
            } catch {}
            DispatchQueue.main.async { failed() }
        }
    }
}

final class NowPlaying: ObservableObject {
    static let shared = NowPlaying()
    static let example: NowPlaying = {
        let art = NSImage(size: NSSize(width: 144, height: 144), flipped: false) { rect in
            NSGradient(starting: NSColor(srgbRed: 0.09, green: 0.13, blue: 0.21, alpha: 1),
                       ending: NSColor(srgbRed: 0.247, green: 0.471, blue: 0.71, alpha: 1))?
                .draw(in: rect, angle: 70)
            NSColor(srgbRed: 0.98, green: 0.89, blue: 0.69, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: 72, y: 79, width: 32, height: 32)).fill()
            for i in 0..<4 {
                NSColor(white: 0.09, alpha: 0.32).setFill()
                NSBezierPath(ovalIn: NSRect(x: i % 2 == 0 ? -100 : -12, y: -84 - i * 10,
                                            width: 250, height: 150)).fill()
            }
            return true
        }
        return NowPlaying(sample: PlayingTrack(bundle: "", title: "Night Walk", artist: "Studio Moon",
            duration: 242, position: 144, playing: true, rate: 0, artwork: art))
    }()
    private let events = MediaEvents()
    @Published private(set) var track: PlayingTrack?
    @Published private(set) var issue = ""
    @Published private(set) var levels = WaveformHistory()
    private static let levelsKey = "music.audioLevels"
    @Published private(set) var visualizing: Bool
    @Published private(set) var meterUnavailable = false
    @Published private(set) var visible = false
    private let meter: PlaybackMeter
    private let defaults: UserDefaults
    private var configured = false
    private var quit: AnyCancellable?
    init(sample: PlayingTrack? = nil, meter: PlaybackMeter = PlayerMeter(), defaults: UserDefaults = .standard) {
        self.meter = meter
        self.defaults = defaults
        visualizing = sample != nil || (defaults.object(forKey: Self.levelsKey) as? Bool ?? true)
        track = sample
        if sample != nil {
            for i in 0..<60 {
                levels.add(0.22 + 0.65 * abs(sin(Double(i) * 0.23) * cos(Double(i) * 0.65)),
                           fraction: Double(i) / 100)
            }
            return
        }
        quit = NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification).sink { [weak self] _ in
            self?.events.stop()
            self?.meter.stop()
        }
    }
    func configure(_ widgets: [ClockWidget], launcher: Bool) {
        let music = widgets.filter { $0.kind == .music }
        let showing = music.contains { $0.visible(launcher: launcher) }
        if music.isEmpty {
            setVisible(false)
            if configured {
                configured = false
                events.stop()
                track = nil
                levels = WaveformHistory()
                issue = ""
            }
            return
        }
        configured = true
        events.observe(change: { [weak self] in self?.receive($0) }, unavailable: { [weak self] in
            self?.receive(nil)
            self?.issue = "Now Playing unavailable"
        })
        setVisible(showing)
    }
    func setVisible(_ showing: Bool) {
        guard visible != showing else { return }
        visible = showing
        syncMeter()
    }
    func receive(_ next: PlayingTrack?) {
        issue = ""
        if var next {
            let changed = track?.identity != next.identity
            if changed || track?.pid != next.pid {
                meter.stop()
                meterUnavailable = false
                levels = WaveformHistory()
            }
            if !changed && next.artwork == nil { next.artwork = track?.artwork }
            track = next
        } else { track?.disconnect(at: .now) }
        syncMeter()
    }
    func command(_ id: Int) {
        guard track?.supports(id) == true else { return }
        send(["send", String(id)])
    }
    private func send(_ args: [String]) {
        let key = track?.identity
        events.send(args) { [weak self] in
            if self?.track?.identity == key { self?.issue = "Player declined this control" }
        }
    }
    func seek(_ fraction: Double) {
        guard let args = track?.seek(fraction) else { return }
        send(args)
    }
    func toggleMeter() {
        issue = ""
        visualizing.toggle()
        defaults.set(visualizing, forKey: Self.levelsKey)
        syncMeter()
    }
    private func syncMeter() {
        guard visible, visualizing, let track, track.connected, track.playing else {
            meter.stop()
            if meterUnavailable { meterUnavailable = false }
            if levels.gain != 0 { levels.silence() }
            return
        }
        meter.start(track: track) { [weak self] value in
            guard let self, let active = self.track, active.playing else { return }
            guard let value else {
                self.meterUnavailable = true
                self.levels.silence()
                return
            }
            if value == 0 && self.levels.gain == 0 { return }
            self.levels.add(value, fraction: active.duration > 0 ? active.current(.now) / active.duration : nil)
        }
    }
}
