import Foundation
import SQLite3

/// A single file or folder stored in the search index.
struct IndexedFile {
    let path: String
    let name: String
    let isDirectory: Bool
    let ext: String
    let size: Int64
    let modifiedAt: Double
}

/// SQLite-backed index of file names. Thread-safe: every public method
/// serializes on a private queue, and SQLite itself runs in serialized mode.
final class Database {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "rayfind.database")
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) {
        queue.sync {
            var handle: OpaquePointer?
            let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
            if sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK {
                db = handle
            } else {
                NSLog("RayFind: unable to open database at \(path): \(String(cString: sqlite3_errmsg(handle)))")
                if let handle { sqlite3_close(handle) }
                return
            }
            execute("PRAGMA journal_mode=WAL;")
            execute("PRAGMA synchronous=NORMAL;")
            execute("PRAGMA temp_store=MEMORY;")
            execute("PRAGMA cache_size=-32000;")
            execute("PRAGMA mmap_size=268435456;")
            createSchema()
        }
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    // MARK: - Setup

    private func createSchema() {
        execute("""
        CREATE TABLE IF NOT EXISTS volumes (
            id INTEGER PRIMARY KEY,
            path TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL,
            is_removable INTEGER NOT NULL DEFAULT 0,
            indexed_at REAL NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS files (
            id INTEGER PRIMARY KEY,
            name TEXT NOT NULL,
            name_lower TEXT NOT NULL,
            path TEXT NOT NULL UNIQUE,
            volume_id INTEGER NOT NULL,
            is_dir INTEGER NOT NULL DEFAULT 0,
            ext TEXT NOT NULL DEFAULT '',
            size INTEGER NOT NULL DEFAULT 0,
            modified_at REAL NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_files_name_lower ON files(name_lower);
        CREATE INDEX IF NOT EXISTS idx_files_volume ON files(volume_id);
        DROP INDEX IF EXISTS idx_files_ext;
        """)
    }

    // MARK: - Bulk mode
    //
    // During a full scan the lookup indexes are dropped and rebuilt once at the
    // end: inserting hundreds of thousands of rows without maintaining the
    // name index is noticeably faster.

    func beginBulk() {
        queue.sync {
            execute("DROP INDEX IF EXISTS idx_files_name_lower;")
            execute("DROP INDEX IF EXISTS idx_files_volume;")
        }
    }

    func endBulk() {
        queue.sync {
            execute("CREATE INDEX IF NOT EXISTS idx_files_name_lower ON files(name_lower);")
            execute("CREATE INDEX IF NOT EXISTS idx_files_volume ON files(volume_id);")
        }
    }

    // MARK: - Low level helpers (must be called on `queue`)

    private func execute(_ sql: String) {
        var error: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &error) != SQLITE_OK {
            if let error {
                NSLog("RayFind: SQL error: \(String(cString: error))")
                sqlite3_free(error)
            }
        }
    }

    private func run(_ sql: String, _ binds: [Any] = []) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            NSLog("RayFind: prepare failed: \(String(cString: sqlite3_errmsg(db)))")
            return
        }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, binds)
        if sqlite3_step(stmt) != SQLITE_DONE {
            NSLog("RayFind: step failed: \(String(cString: sqlite3_errmsg(db)))")
        }
    }

    private func bind(_ stmt: OpaquePointer?, _ binds: [Any]) {
        for (index, value) in binds.enumerated() {
            let position = Int32(index + 1)
            switch value {
            case let string as String:
                sqlite3_bind_text(stmt, position, string, -1, Database.transient)
            case let int as Int:
                sqlite3_bind_int64(stmt, position, Int64(int))
            case let int as Int64:
                sqlite3_bind_int64(stmt, position, int)
            case let double as Double:
                sqlite3_bind_double(stmt, position, double)
            case let bool as Bool:
                sqlite3_bind_int(stmt, position, bool ? 1 : 0)
            default:
                sqlite3_bind_null(stmt, position)
            }
        }
    }

    private func intValue(_ sql: String, _ binds: [Any] = []) -> Int64? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bind(stmt, binds)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(stmt, 0)
    }

    private func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        guard let cString = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cString)
    }

    private func readFile(_ stmt: OpaquePointer?) -> IndexedFile {
        IndexedFile(
            path: columnText(stmt, 1),
            name: columnText(stmt, 0),
            isDirectory: sqlite3_column_int(stmt, 2) != 0,
            ext: columnText(stmt, 3),
            size: sqlite3_column_int64(stmt, 4),
            modifiedAt: sqlite3_column_double(stmt, 5)
        )
    }

    static func escapeLike(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    // MARK: - Volumes

    @discardableResult
    func upsertVolume(path: String, name: String, isRemovable: Bool) -> Int64 {
        queue.sync {
            run(
                """
                INSERT INTO volumes(path, name, is_removable, indexed_at) VALUES(?,?,?,?)
                ON CONFLICT(path) DO UPDATE SET
                    name = excluded.name,
                    is_removable = excluded.is_removable,
                    indexed_at = excluded.indexed_at;
                """,
                [path, name, isRemovable ? 1 : 0, Date().timeIntervalSince1970]
            )
            return intValue("SELECT id FROM volumes WHERE path = ?", [path]) ?? 0
        }
    }

    func removeVolume(path: String) {
        queue.sync {
            if let id = intValue("SELECT id FROM volumes WHERE path = ?", [path]) {
                run("DELETE FROM files WHERE volume_id = ?", [id])
                run("DELETE FROM volumes WHERE id = ?", [id])
            }
        }
    }

    func allVolumePaths() -> [String] {
        queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT path FROM volumes", -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var out: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                out.append(columnText(stmt, 0))
            }
            return out
        }
    }

    func volumeId(forPath path: String) -> Int64? {
        queue.sync {
            intValue(
                "SELECT id FROM volumes WHERE ? = path OR ? LIKE path || '/%' ORDER BY length(path) DESC LIMIT 1",
                [path, path]
            )
        }
    }

    // MARK: - Files

    func deletePrefix(path: String) {
        queue.sync {
            let pattern = Database.escapeLike(path) + "/%"
            run("DELETE FROM files WHERE path = ? OR path LIKE ? ESCAPE '\\'", [path, pattern])
        }
    }

    func insertBatch(_ files: [IndexedFile], volumeId: Int64) {
        guard !files.isEmpty else { return }
        queue.sync {
            execute("BEGIN IMMEDIATE TRANSACTION;")
            var stmt: OpaquePointer?
            let sql = "INSERT OR REPLACE INTO files(name,name_lower,path,volume_id,is_dir,ext,size,modified_at) VALUES(?,?,?,?,?,?,?,?);"
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                for file in files {
                    sqlite3_reset(stmt)
                    sqlite3_clear_bindings(stmt)
                    sqlite3_bind_text(stmt, 1, file.name, -1, Database.transient)
                    sqlite3_bind_text(stmt, 2, file.name.lowercased(), -1, Database.transient)
                    sqlite3_bind_text(stmt, 3, file.path, -1, Database.transient)
                    sqlite3_bind_int64(stmt, 4, volumeId)
                    sqlite3_bind_int(stmt, 5, file.isDirectory ? 1 : 0)
                    sqlite3_bind_text(stmt, 6, file.ext, -1, Database.transient)
                    sqlite3_bind_int64(stmt, 7, file.size)
                    sqlite3_bind_double(stmt, 8, file.modifiedAt)
                    sqlite3_step(stmt)
                }
                sqlite3_finalize(stmt)
            } else {
                NSLog("RayFind: insert prepare failed: \(String(cString: sqlite3_errmsg(db)))")
            }
            execute("COMMIT;")
        }
    }

    func totalCount() -> Int64 {
        queue.sync { intValue("SELECT COUNT(*) FROM files") ?? 0 }
    }

    // MARK: - Search

    /// Returns rows whose name contains all tokens (case-insensitive substring match).
    /// Exact and prefix matches are selected first, so they can never be cut off by the limit.
    func searchCandidates(query: String, tokens: [String], limit: Int) -> [IndexedFile] {
        guard !tokens.isEmpty else { return [] }
        return queue.sync {
            var binds: [Any] = []
            let whereClause = tokens.map { token -> String in
                binds.append("%" + Database.escapeLike(token) + "%")
                return "name_lower LIKE ? ESCAPE '\\'"
            }.joined(separator: " AND ")
            binds.append(query)
            binds.append(Database.escapeLike(query) + "%")
            binds.append(limit)

            let sql = """
            SELECT name, path, is_dir, ext, size, modified_at FROM files
            WHERE \(whereClause)
            ORDER BY (name_lower = ?) DESC, (name_lower LIKE ? ESCAPE '\\') DESC, length(name) ASC
            LIMIT ?
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            bind(stmt, binds)
            var out: [IndexedFile] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                out.append(readFile(stmt))
            }
            return out
        }
    }

    /// Streams every row looking for names that contain the query as a
    /// subsequence ("rfnd" -> "rayfind.txt"). Only used as a fallback.
    func fuzzyScan(_ compactQuery: String, limit: Int) -> [IndexedFile] {
        return queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT name, path, is_dir, ext, size, modified_at FROM files", -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }
            var out: [IndexedFile] = []
            let chars = Array(compactQuery)
            while sqlite3_step(stmt) == SQLITE_ROW {
                let name = columnText(stmt, 0).lowercased()
                if Database.isSubsequence(of: name, chars: chars) {
                    out.append(readFile(stmt))
                    if out.count >= limit { break }
                }
            }
            return out
        }
    }

    static func isSubsequence(of text: String, chars: [Character]) -> Bool {
        guard !chars.isEmpty else { return false }
        var index = 0
        for character in text {
            if character == chars[index] {
                index += 1
                if index == chars.count { return true }
            }
        }
        return false
    }
}
