import Foundation

@main struct VoiceArchiveTests {
    static func main() throws {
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
