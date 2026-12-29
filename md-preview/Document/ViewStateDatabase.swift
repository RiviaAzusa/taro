import Foundation
import SQLite3

/// Each connection stays on its caller's thread. A batch includes both sides of a rename.
nonisolated final class ViewStateDatabase {
    enum Kind: Int, Sendable { case document = 1, mode, workspace }

    struct Key: Hashable, Sendable {
        let kind: Kind
        let path: String

        init(_ kind: Kind, _ path: String) {
            self.kind = kind
            self.path = path.precomposedStringWithCanonicalMapping
        }
    }

    enum Value: Equatable, Sendable {
        case document(DocumentViewState)
        case mode(String)
        case workspace(WorkspaceViewState)
        case deleted

        func encoded() throws -> Data? {
            let encoder = JSONEncoder()
            switch self {
            case .document(let document): return try encoder.encode(document)
            case .mode(let mode): return try encoder.encode(mode)
            case .workspace(let workspace): return try encoder.encode(workspace)
            case .deleted: return nil
            }
        }
    }

    private enum Failure: Error { case sqlite, unsupportedVersion, verification }
    private let db: OpaquePointer

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw Failure.sqlite
        }
        db = handle
        sqlite3_busy_timeout(db, 1000)
    }

    deinit { sqlite3_close(db) }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.sqlite }
    }

    private func statement<T>(_ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw Failure.sqlite }
        defer { sqlite3_finalize(stmt) }
        return try body(stmt)
    }

    private func bind(_ key: Key, to stmt: OpaquePointer) throws {
        sqlite3_reset(stmt)
        guard sqlite3_bind_int(stmt, 1, Int32(key.kind.rawValue)) == SQLITE_OK,
              sqlite3_bind_text(stmt, 2, key.path, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
        else { throw Failure.sqlite }
    }

    private func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func version() throws -> Int32 {
        try statement("PRAGMA user_version") { stmt in
            guard sqlite3_step(stmt) == SQLITE_ROW else { throw Failure.sqlite }
            return sqlite3_column_int(stmt, 0)
        }
    }

    func prepare(legacyURL: URL) throws {
        if try version() == 1 { return }
        var imported: Data?
        try transaction {
            switch try version() {
            case 1: return
            case 0: break
            default: throw Failure.unsupportedVersion
            }
            try execute("""
                CREATE TABLE view_state(
                    kind INTEGER NOT NULL, path TEXT NOT NULL, value BLOB NOT NULL,
                    PRIMARY KEY(kind, path)
                ) WITHOUT ROWID
                """)
            if FileManager.default.fileExists(atPath: legacyURL.path) {
                let data = try Data(contentsOf: legacyURL)
                if let saved = try? JSONDecoder().decode(PersistedViewState.self, from: data) {
                    guard saved.version == 1 else { throw Failure.unsupportedVersion }
                    var rows: [Key: Value] = [:]
                    for (path, var document) in saved.documents {
                        if !document.compact() { rows[Key(.document, path)] = .document(document) }
                    }
                    for (path, mode) in saved.openingModes ?? [:] { rows[Key(.mode, path)] = .mode(mode) }
                    for (path, workspace) in saved.workspaces where !workspace.expandedFolders.isEmpty {
                        rows[Key(.workspace, path)] = .workspace(workspace)
                    }
                    try apply(rows)
                    for (key, value) in rows {
                        guard try read(key) == value else { throw Failure.verification }
                    }
                    imported = data
                } else if (try? JSONSerialization.jsonObject(with: data)) != nil {
                    throw Failure.unsupportedVersion
                }
            }
            try execute("PRAGMA user_version = 1")
        }

        // Another running build may have written fresh state during the import.
        guard let imported, (try? Data(contentsOf: legacyURL)) == imported else { return }
        do {
            try FileManager.default.removeItem(at: legacyURL)
        } catch {
            NSLog("Taro: could not remove imported view state (%@)", error.localizedDescription)
        }
    }

    func read(_ key: Key) throws -> Value {
        try statement("SELECT value FROM view_state WHERE kind=? AND path=?") { stmt in
            try bind(key, to: stmt)
            let result = sqlite3_step(stmt)
            if result == SQLITE_DONE { return .deleted }
            guard result == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 0) else { throw Failure.sqlite }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
            let decoder = JSONDecoder()
            switch key.kind {
            case .document: return .document(try decoder.decode(DocumentViewState.self, from: data))
            case .mode: return .mode(try decoder.decode(String.self, from: data))
            case .workspace: return .workspace(try decoder.decode(WorkspaceViewState.self, from: data))
            }
        }
    }

    func save(_ rows: [Key: Value]) throws {
        try transaction {
            guard try version() == 1 else { throw Failure.unsupportedVersion }
            try apply(rows)
        }
    }

    private func apply(_ rows: [Key: Value]) throws {
        try statement("DELETE FROM view_state WHERE kind=? AND path=?") { delete in
            try statement("INSERT OR REPLACE INTO view_state(kind,path,value) VALUES(?,?,?)") { insert in
                for (key, value) in rows {
                    guard let data = try value.encoded() else {
                        try bind(key, to: delete)
                        guard sqlite3_step(delete) == SQLITE_DONE else { throw Failure.sqlite }
                        continue
                    }
                    try bind(key, to: insert)
                    try data.withUnsafeBytes { bytes in
                        guard sqlite3_bind_blob(insert, 3, bytes.baseAddress, Int32(bytes.count),
                                                unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK,
                              sqlite3_step(insert) == SQLITE_DONE else { throw Failure.sqlite }
                    }
                }
            }
        }
    }
}
