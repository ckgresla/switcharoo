import Foundation
import SQLite3

struct VoiceEntry: Equatable, Identifiable {
    let id: Int64
    let date: Date
    var text: String
}

/// A private, local text store. A connection belongs to a single operation.
/// Audio, launcher usage and the agent-editable workspace never enter this database.
struct VoiceArchive {
    let directory: URL
    enum Failure: Error { case storage, invalidText, missing }
    private func run<T>(_ sql: String, _ body: (OpaquePointer, OpaquePointer) throws -> T) throws -> T {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // NOFOLLOW also checks ancestors. macOS exposes the temp folder through /var.
        guard let root = realpath(directory.path, nil) else { throw Failure.storage }
        defer { free(root) }
        let file = URL(fileURLWithPath: String(cString: root)).appendingPathComponent("history.sqlite3")
        var connection: OpaquePointer?
        let status = sqlite3_open_v2(file.path, &connection, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOFOLLOW, nil)
        defer { sqlite3_close(connection) }
        guard status == SQLITE_OK, let db = connection else { throw Failure.storage }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        sqlite3_busy_timeout(db, 1500)
        let schema = """
            PRAGMA secure_delete=ON;
            CREATE TABLE IF NOT EXISTS utterances (
                id INTEGER PRIMARY KEY AUTOINCREMENT, recorded REAL NOT NULL, body TEXT NOT NULL
            );
            """
        guard sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK else { throw Failure.storage }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let stmt = statement
        else { throw Failure.storage }
        defer { sqlite3_finalize(stmt) }
        return try body(db, stmt)
    }
    private func bind(_ text: String, to statement: OpaquePointer) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            text.utf8.count <= 2_000_000, !text.utf8.contains(0) else { throw Failure.invalidText }
        guard sqlite3_bind_text(statement, 1, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
        else { throw Failure.storage }
    }
    @discardableResult func record(_ text: String, at date: Date = Date()) throws -> VoiceEntry {
        try run("INSERT INTO utterances(body, recorded) VALUES (?, ?)") { db, stmt in
            try bind(text, to: stmt)
            sqlite3_bind_double(stmt, 2, date.timeIntervalSince1970)
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw Failure.storage }
            return VoiceEntry(id: sqlite3_last_insert_rowid(db), date: date, text: text)
        }
    }
    func update(_ entry: VoiceEntry) throws {
        try run("UPDATE utterances SET body=? WHERE id=?") { db, stmt in
            try bind(entry.text, to: stmt)
            sqlite3_bind_int64(stmt, 2, entry.id)
            guard sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw Failure.missing }
        }
    }
    func delete(_ id: Int64) throws {
        try run("DELETE FROM utterances WHERE id=?") { _, stmt in
            sqlite3_bind_int64(stmt, 1, id)
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw Failure.storage }
        }
    }
    /// Seek by insertion ID so equal timestamps and new arrivals cannot shift a page.
    func recent(matching query: String = "", before: Int64 = .max, limit: Int = 40) throws -> [VoiceEntry] {
        try run("SELECT id, recorded, body FROM utterances WHERE id < ? ORDER BY id DESC") { _, stmt in
            sqlite3_bind_int64(stmt, 1, before)
            var items = [VoiceEntry]()
            while items.count < limit {
                let status = sqlite3_step(stmt)
                if status == SQLITE_DONE { break }
                guard status == SQLITE_ROW, let body = sqlite3_column_text(stmt, 2) else { throw Failure.storage }
                let text = String(cString: body)
                if query.isEmpty || text.localizedStandardContains(query) {
                    items.append(VoiceEntry(id: sqlite3_column_int64(stmt, 0),
                        date: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)), text: text))
                }
            }
            return items
        }
    }
}
