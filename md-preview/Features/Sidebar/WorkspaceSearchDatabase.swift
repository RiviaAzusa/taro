import Foundation
import SQLite3

/// A failed query falls back to the in-memory snapshot.
actor WorkspaceSearchDatabase {
    typealias Entry = WorkspaceContentIndex.Entry
    private enum Failure: Error { case sqlite }
    private nonisolated(unsafe) let db: OpaquePointer
    private var version: Int64 = 0

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw Failure.sqlite
        }
        db = handle
    }

    deinit { sqlite3_close(db) }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.sqlite }
    }

    private func statement<T>(_ sql: String, _ run: (OpaquePointer) throws -> T) throws -> T {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw Failure.sqlite }
        defer { sqlite3_finalize(stmt) }
        return try run(stmt)
    }

    private func bind(_ value: String, to stmt: OpaquePointer) throws {
        guard sqlite3_bind_text(stmt, 1, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
        else { throw Failure.sqlite }
    }

    private func next(_ stmt: OpaquePointer) throws -> Bool {
        switch sqlite3_step(stmt) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw Failure.sqlite
        }
    }

    private func dataVersion() throws -> Int64 {
        try statement("PRAGMA data_version") { stmt in
            guard try next(stmt) else { throw Failure.sqlite }
            return sqlite3_column_int64(stmt, 0)
        }
    }

    func load() throws -> [String: Entry] {
        try execute("""
            CREATE TABLE IF NOT EXISTS documents(id INTEGER PRIMARY KEY, path TEXT UNIQUE, entry BLOB);
            CREATE VIRTUAL TABLE IF NOT EXISTS terms USING fts5(
                text, tokenize='trigram case_sensitive 1', content='', contentless_delete=1, detail=none
            );
            CREATE TRIGGER IF NOT EXISTS remove_terms AFTER DELETE ON documents BEGIN
                DELETE FROM terms WHERE rowid = old.id;
            END;
            """)
        version = try dataVersion()
        return try statement("SELECT entry FROM documents") { stmt in
            let decoder = PropertyListDecoder()
            var entries: [String: Entry] = [:]
            while try next(stmt) {
                guard let bytes = sqlite3_column_blob(stmt, 0) else { throw Failure.sqlite }
                let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
                let entry = try decoder.decode(Entry.self, from: data)
                entries[entry.path] = entry
            }
            return entries
        }
    }

    // A separator after each Han character makes two-character words searchable
    // as trigrams. The original matcher checks every candidate against the source.
    private static func indexed(_ text: String) -> String {
        let folded = text.folding(options: .caseInsensitive, locale: nil)
        var result = ""
        result.reserveCapacity(folded.utf8.count)
        for scalar in folded.unicodeScalars {
            result.unicodeScalars.append(scalar)
            if (0x3400...0x9fff).contains(scalar.value) { result.append(" ") }
        }
        return result
    }

    func update(paths: Set<String>, entries: [String: Entry]) throws {
        guard !paths.isEmpty else { return }
        try execute("BEGIN IMMEDIATE")
        do {
            guard try dataVersion() == version else { throw Failure.sqlite }
            let encoder = PropertyListEncoder()
            try statement("DELETE FROM documents WHERE path=?") { delete in
                try statement("INSERT INTO documents(path,entry) VALUES(?,?)") { insert in
                    try statement("INSERT INTO terms(rowid,text) VALUES(last_insert_rowid(),?)") { index in
                        for path in paths {
                            sqlite3_reset(delete)
                            try bind(path, to: delete)
                            _ = try next(delete)
                            guard let entry = entries[path] else { continue }
                            sqlite3_reset(insert)
                            try bind(path, to: insert)
                            let data = try encoder.encode(entry)
                            try data.withUnsafeBytes { bytes in
                                guard sqlite3_bind_blob(insert, 2, bytes.baseAddress, Int32(bytes.count),
                                                        unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
                                else { throw Failure.sqlite }
                            }
                            _ = try next(insert)
                            let fields = [path, entry.body] + entry.headings.map(\.title) + entry.tags.map(\.name)
                            let text = fields.joined(separator: "\n").replacingOccurrences(of: "\0", with: "\n")
                            sqlite3_reset(index)
                            try bind(Self.indexed(text), to: index)
                            _ = try next(index)
                        }
                    }
                }
            }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func candidates(for literals: [String]) throws -> [String]? {
        // With detail=none each MATCH operand must be one trigram.
        var clauses = Set<String>()
        for literal in literals {
            let text = Self.indexed(literal)
            let scalars = text.unicodeScalars
            guard scalars.count >= 3, !text.contains("\0") else { continue }
            for gram in [String(scalars.prefix(3)), String(scalars.suffix(3))] {
                clauses.insert("\"" + gram.replacingOccurrences(of: "\"", with: "\"\"") + "\"")
            }
        }
        guard !clauses.isEmpty else { return nil }
        return try statement("SELECT path FROM terms JOIN documents ON id=terms.rowid WHERE terms MATCH ?") { stmt in
            try bind(clauses.joined(separator: " AND "), to: stmt)
            var paths: [String] = []
            while try next(stmt) {
                guard let path = sqlite3_column_text(stmt, 0) else { throw Failure.sqlite }
                paths.append(String(cString: path))
            }
            guard try dataVersion() == version else { throw Failure.sqlite }
            return paths
        }
    }
}
