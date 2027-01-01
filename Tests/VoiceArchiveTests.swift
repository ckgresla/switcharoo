import Foundation

@main struct VoiceArchiveTests {
    static func checkEnvelope() {
        let start = Date(timeIntervalSince1970: 500)
        var envelope = SpeechEnvelope()
        let noise = Array(repeating: Int16(48), count: 32000)
        let accent = Array(repeating: Int16(5200), count: 1600)
        envelope.append(noise, count: noise.count, now: start)
        precondition(envelope.bars(count: 31, at: start).allSatisfy { $0 == 0 })
        envelope.append(accent, count: accent.count, now: start)
        var fragmented = SpeechEnvelope()
        for _ in 0..<16 { fragmented.append(accent, count: 100, now: start) }
        for count in [31, 86] {
            let latest = envelope.bars(count: count, at: start.addingTimeInterval(0.08))
            precondition(latest == fragmented.bars(count: count, at: start.addingTimeInterval(0.08)))
            precondition(latest.last! > 0.5 && latest.first == 0)
            let trail = envelope.bars(count: count, at: start.addingTimeInterval(1.1))
            precondition(trail[(count / 2 - 4)...(count / 2)].contains { $0 > 0.5 } && trail.last == 0)
            precondition(trail.allSatisfy { (0...1).contains($0) })
            precondition(envelope.bars(count: count, at: start.addingTimeInterval(2.1)).allSatisfy { $0 == 0 })
        }
        let quiet = Array(repeating: Int16(1700), count: 1600)
        envelope.append(quiet, count: quiet.count, now: start.addingTimeInterval(0.1))
        precondition(envelope.bars(count: 31, at: start.addingTimeInterval(0.18)).last! < 0.15)
        envelope.append(noise, count: noise.count, now: start.addingTimeInterval(2))
        precondition(envelope.bars(count: 31, at: start.addingTimeInterval(2)).allSatisfy { $0 == 0 })
        print("Speech meter passed (noise floor, buffer boundaries, two-second trail and expiry)")
    }
    static func main() throws {
        checkEnvelope()
        var key = VoiceShortcutState()
        precondition(key.event(pressed: true, hold: true) == .begin)
        precondition(key.event(pressed: true, hold: true) == .ignore)
        precondition(key.event(pressed: false, hold: true) == .finish)
        precondition(key.event(pressed: false, hold: true) == .ignore)
        precondition(key.event(pressed: true, hold: false) == .toggle)
        precondition(key.event(pressed: false, hold: false) == .ignore)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = VoiceArchive(directory: dir)
        let date = Date(timeIntervalSince1970: 123456)
        let a = try store.record("Tom’s café\n会議 100% _ ?", at: date)
        var b = try store.record("Same second", at: date)
        let again = VoiceArchive(directory: dir)
        let contents = try again.recent()
        precondition(contents == [b, a])
        let result = try again.recent(matching: "cafe")
        precondition(result == [a])
        let page = try again.recent(before: b.id, limit: 1)
        precondition(page == [a])
        b.text = "An edit with 'quotes' and emoji 🌿"
        try again.update(b)
        let edited = try store.recent(matching: "edit")
        precondition(edited == [b])
        try store.delete(a.id)
        do { try store.update(a); fatalError("Resurrected a deleted entry") } catch VoiceArchive.Failure.missing {}
        do { try store.record("  \n"); fatalError("Saved empty speech") } catch VoiceArchive.Failure.invalidText {}
        let remaining = try again.recent()
        precondition(remaining == [b])
        let silent = VoiceSession { _ in "" }
        var sample: Int16 = 0
        silent.push(&sample, count: 0)
        precondition(!silent.captureReady)
        silent.push(&sample, count: 1)
        precondition(silent.captureReady && silent.meter.bars(count: 31, at: .now).allSatisfy { $0 == 0 })
        silent.cancel()
        precondition(!silent.captureReady)
        let speech = VoiceSession { audio in
            precondition(audio.count <= 50 * 32000)
            return String(audio.count / 32000)
        }
        let second = [Int16](repeating: 2400, count: 16_000)
        for _ in 0..<209 {
            second.withUnsafeBufferPointer { speech.push($0.baseAddress!, count: $0.count) }
        }
        let done = DispatchSemaphore(value: 0)
        speech.finish(archive: store) { output in
            precondition(!output.saveFailed && !output.partial && output.text == "50 50 50 50 9")
            let onDisk = try! again.recent()
            precondition(onDisk.first?.text == output.text && onDisk.count == 2)
            done.signal()
        }
        precondition(done.wait(timeout: .now()+3) == .success)
        // A preview can change. History and delivery receive the original
        // complete utterance only, even if interim text was very different.
        let previewed = DispatchSemaphore(value: 0)
        let final = DispatchSemaphore(value: 0)
        var calls = 0
        let live = VoiceSession(preview: { text in
            precondition(text == "Draft")
            previewed.signal()
        }, decode: { data in
            calls += 1
            if calls <= 7 {
                precondition(data.count == 32_000 * min(calls, 6))
                return "Draft"
            }
            precondition(data.count == 32_000 * 7)
            return "Final"
        })
        for _ in 0..<7 {
            second.withUnsafeBufferPointer { live.push($0.baseAddress!, count: $0.count) }
            precondition(previewed.wait(timeout: .now()+2) == .success)
        }
        let before = try store.recent()
        precondition(before.count == 2)
        live.finish(archive: store) { output in
            precondition(!output.partial && output.text == "Final")
            final.signal()
        }
        precondition(final.wait(timeout: .now()+2) == .success)
        let after = try store.recent()
        precondition(after.count == 3 && after[0].text == "Final")
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let draining = DispatchSemaphore(value: 0)
        let stopped = VoiceSession(preview: { _ in fatalError("Late preview after cancellation") }, decode: { _ in
            started.signal()
            release.wait()
            draining.signal()
            return "Late preview"
        })
        second.withUnsafeBufferPointer { stopped.push($0.baseAddress!, count: $0.count) }
        precondition(started.wait(timeout: .now()+2) == .success)
        stopped.cancel()
        release.signal()
        precondition(draining.wait(timeout: .now()+2) == .success)
        let switched = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        let changing = VoiceSession { data in "\(data.count)" }
        second.withUnsafeBufferPointer { changing.push($0.baseAddress!, count: $0.count) }
        changing.setPreview { text in
            precondition(text == "64000")
            switched.signal()
        }
        second.withUnsafeBufferPointer { changing.push($0.baseAddress!, count: $0.count) }
        precondition(switched.wait(timeout: .now()+2) == .success)
        changing.setPreview(nil)
        second.withUnsafeBufferPointer { changing.push($0.baseAddress!, count: $0.count) }
        changing.finish(archive: nil) { output in
            precondition(output.text == "96000")
            finished.signal()
        }
        precondition(finished.wait(timeout: .now()+2) == .success)
        print("Live voice checks passed (waveform to text and back, rolling preview, cancellation, final-only history)")
        let cancelled = VoiceSession { _ in fatalError("Decoded cancelled audio") }
        second.withUnsafeBufferPointer { cancelled.push($0.baseAddress!, count: $0.count) }
        cancelled.cancel()
        cancelled.finish(archive: store) { _ in fatalError("Delivered cancelled speech") }
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        precondition(files.count == 1)
        let attrs = try FileManager.default.attributesOfItem(atPath: files[0].path)
        precondition(attrs[.posixPermissions] as? Int == 0o600)
        let bad = Data("invalid".utf8)
        try bad.write(to: files[0])
        do { _ = try store.record("test"); fatalError("Corrupt storage was replaced") } catch {}
        let preserved = try Data(contentsOf: files[0])
        precondition(preserved == bad)
        print("Voice history passed (reopen, search, pagination, edit, deletion, permissions, corruption)")
    }
}
