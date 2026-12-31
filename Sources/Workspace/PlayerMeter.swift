import CoreAudio
import Foundation
import Accelerate

/// Store only a few peaks for the pill and a bounded set of bins for this track.
/// A seek never invents samples for the skipped region.
struct WaveformHistory {
    private(set) var bins = Array(repeating: 0.0, count: 100)
    private(set) var recent = Array(repeating: 0.0, count: 7)
    mutating func add(_ peak: Double, fraction: Double?) {
        guard peak.isFinite else { return }
        let value = min(1, max(0, peak))
        recent.removeFirst()
        recent.append(value)
        guard let fraction, fraction.isFinite else { return }
        let index = min(bins.count - 1, Int(min(1, max(0, fraction)) * Double(bins.count)))
        bins[index] = max(bins[index], value)
    }
}

final class PlayerMeter {
    private let queue = DispatchQueue(label: "switcharoo.meter", qos: .userInitiated)
    private var target: pid_t?
    private var tap: AudioObjectID = 0
    private var device: AudioObjectID = 0
    private var callback: AudioDeviceIOProcID?
    private var timer: DispatchSourceTimer?
    private var peak: Float = 0
    private var generation = 0

    func start(track: PlayingTrack, receive: @escaping (Double?) -> Void) {
        guard #available(macOS 14.2, *), let pid = track.pid, pid > 0 else { receive(nil); return }
        guard pid != target else { return }
        stop()
        target = pid
        let token = generation
        queue.async { [self] in
            let report: (Double?) -> Void = { [weak self] value in
                DispatchQueue.main.async { if self?.generation == token { receive(value) } }
            }
            guard self.open(pid: pid) else { self.close(); report(nil); return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + 0.09, repeating: 0.09, leeway: .milliseconds(8))
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                report(sqrt(Double(self.peak)))
                self.peak = 0
            }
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
    private func open(pid: pid_t) -> Bool {
        var pid = pid
        var process: AudioObjectID = 0
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
            UInt32(MemoryLayout<pid_t>.size), &pid, &size, &process) == noErr, process != 0 else { return false }
        // Restrict the tap to the media process. Never fall back to system output.
        let description = CATapDescription(stereoMixdownOfProcesses: [process])
        description.isPrivate = true
        description.muteBehavior = .unmuted
        description.name = "Switcharoo Now Playing"
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr else { return false }
        var format = AudioStreamBasicDescription()
        size = UInt32(MemoryLayout.size(ofValue: format))
        address.mSelector = kAudioTapPropertyFormat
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
        let result = AudioDeviceCreateIOProcIDWithBlock(&callback, device, queue) { [weak self] _, input, _, _, _ in
            guard let self else { return }
            for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                guard let bytes = buffer.mData, buffer.mDataByteSize >= 4 else { continue }
                var level: Float = 0
                vDSP_maxmgv(bytes.assumingMemoryBound(to: Float.self), 1, &level, vDSP_Length(buffer.mDataByteSize / 4))
                self.peak = max(self.peak, level)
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
        peak = 0
    }
}
