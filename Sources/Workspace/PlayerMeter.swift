import CoreAudio
import Foundation
import Accelerate

/// Reduce each 40 ms of float PCM to one level on the audio queue. Never
/// keep a reference to a sample buffer or pass PCM to the UI.
final class PlaybackEnergy {
    private var energy = 0.0
    private var samples = 0

    func append(_ bytes: UnsafePointer<Float>, count: Int) {
        guard count > 0 else { return }
        var sum: Float = 0
        vDSP_svesq(bytes, 1, &sum, vDSP_Length(count))
        if sum.isFinite {
            energy += Double(sum)
            samples += count
        }
    }

    func take() -> Double {
        defer { samples = 0; energy = 0 }
        guard samples > 0 else { return 0 }
        let rms = sqrt(energy / Double(samples))
        // Lift quiet passages gently while keeping digital silence flat.
        return min(1, sqrt(max(0, rms - 0.0003) * 2.3))
    }
}

/// Store only a few peaks for the pill and a bounded set of bins for this track.
/// A seek never invents samples for the skipped region.
struct WaveformHistory {
    private(set) var bins = Array(repeating: 0.0, count: 100)
    private(set) var recent = SIMD16<Double>.zero
    private(set) var gain = 0.0

    mutating func silence() {
        gain = 0
        recent = .zero
    }
    mutating func add(_ peak: Double, fraction: Double?) {
        guard peak.isFinite else { return }
        let value = min(1, max(0, peak))
        // Keep a short trail, with a fast attack and 160 ms release.
        gain = max(value, gain - 0.25)
        for i in 0..<15 { recent[i] = recent[i + 1] }
        recent[15] = value
        if gain == 0 { recent = .zero }
        guard let fraction, fraction.isFinite else { return }
        let index = min(bins.count - 1, Int(min(1, max(0, fraction)) * Double(bins.count)))
        bins[index] = max(bins[index], value)
    }
}

protocol PlaybackMeter {
    func start(track: PlayingTrack, receive: @escaping (Double?) -> Void)
    func stop()
}

final class PlayerMeter: PlaybackMeter {
    private let queue = DispatchQueue(label: "switcharoo.meter", qos: .userInitiated)
    private var target: pid_t?
    private var tap: AudioObjectID = 0
    private var device: AudioObjectID = 0
    private var callback: AudioDeviceIOProcID?
    private var timer: DispatchSourceTimer?
    // Never stop a device on the queue servicing its IO callbacks.
    private let audio = DispatchQueue(label: "switcharoo.meter.audio", qos: .userInteractive)
    private var generation = 0

    func start(track: PlayingTrack, receive: @escaping (Double?) -> Void) {
        guard #available(macOS 14.2, *), let pid = track.pid, pid > 0 else {
            stop()
            receive(nil)
            return
        }
        guard pid != target else { return }
        stop()
        target = pid
        let token = generation
        attach(pid: pid, token: token, retries: 3, receive: receive)
    }

    @available(macOS 14.2, *)
    private func attach(pid: pid_t, token: Int, retries: Int, receive: @escaping (Double?) -> Void) {
        queue.async { [self] in
            let report: (Double?) -> Void = { [weak self] value in
                DispatchQueue.main.async { if self?.generation == token { receive(value) } }
            }
            // MediaRemote can announce playback before the player opens its output.
            guard let process = Self.output(for: pid) else {
                guard retries > 0 else { report(nil); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    guard self.generation == token else { return }
                    self.attach(pid: pid, token: token, retries: retries - 1, receive: receive)
                }
                return
            }
            let energy = PlaybackEnergy()
            guard open(process: process, energy: energy) else { close(); report(nil); return }
            let timer = DispatchSource.makeTimerSource(queue: audio)
            timer.schedule(deadline: .now() + 0.04, repeating: 0.04, leeway: .milliseconds(3))
            timer.setEventHandler { report(energy.take()) }
            self.timer = timer
            timer.resume()
        }
    }
    func stop() {
        guard target != nil else { return }
        target = nil
        generation += 1
        queue.async { self.close() }
    }
    @available(macOS 14.2, *)
    private static func output(for pid: pid_t) -> AudioObjectID? {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return nil }
        var ids = Array(repeating: AudioObjectID(0), count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return nil }
        func read(_ id: AudioObjectID, _ key: AudioObjectPropertySelector) -> UInt32 {
            var value: UInt32 = 0
            var bytes = UInt32(MemoryLayout<UInt32>.size)
            address.mSelector = key
            return AudioObjectGetPropertyData(id, &address, 0, nil, &bytes, &value) == noErr ? value : 0
        }
        var helper: AudioObjectID?
        for id in ids where id != 0 && read(id, kAudioProcessPropertyIsRunningOutput) != 0 {
            let owner = pid_t(bitPattern: read(id, kAudioProcessPropertyPID))
            if owner == pid { return id }
            // Chromium players can delegate output to a child inside the
            // same app bundle. Never pick another app just because it is loud.
            if owner > 0, isBundledChild(owner, of: pid) { helper = id }
        }
        return helper
    }

    private static func isBundledChild(_ child: pid_t, of pid: pid_t) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(child, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_ppid == UInt32(pid) else {
            return false
        }
        func executable(_ process: pid_t) -> String {
            var path = [CChar](repeating: 0, count: 4096)
            guard proc_pidpath(process, &path, UInt32(path.count)) > 0 else { return "" }
            return String(cString: path)
        }
        let parent = executable(pid)
        guard let end = parent.range(of: ".app/Contents/", options: .backwards) else { return false }
        return executable(child).hasPrefix(String(parent[..<end.upperBound]))
    }

    @available(macOS 14.2, *)
    private func open(process: AudioObjectID, energy: PlaybackEnergy) -> Bool {
        // Restrict the tap to the media process. Never fall back to system output.
        let description = CATapDescription(stereoMixdownOfProcesses: [process])
        description.isPrivate = true
        description.muteBehavior = .unmuted
        description.name = "Switcharoo Now Playing"
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { return false }
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout.size(ofValue: format))
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format) == noErr,
              format.mBitsPerChannel == 32, format.mFormatFlags & kAudioFormatFlagIsFloat != 0 else { return false }
        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Switcharoo Levels",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]]
        ]
        guard AudioHardwareCreateAggregateDevice(config as CFDictionary, &device) == noErr else { return false }
        let result = AudioDeviceCreateIOProcIDWithBlock(&callback, device, audio) { _, input, _, _, _ in
            for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                guard let bytes = buffer.mData, buffer.mDataByteSize >= 4 else { continue }
                energy.append(bytes.assumingMemoryBound(to: Float.self), count: Int(buffer.mDataByteSize) / 4)
            }
        }
        return result == noErr && AudioDeviceStart(device, callback) == noErr
    }
    private func close() {
        timer?.cancel()
        timer = nil
        if let callback {
            AudioDeviceStop(device, callback)
            AudioDeviceDestroyIOProcID(device, callback)
            self.callback = nil
        }
        if device != 0 { AudioHardwareDestroyAggregateDevice(device); device = 0 }
        if #available(macOS 14.2, *), tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }
}
