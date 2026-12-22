import Foundation
import SQLite3
import Darwin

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
    let path: String
    private var db: OpaquePointer?
    /// Second read-only connection used only for the slow fuzzy scan, so it
    /// never blocks the fast search queries.
    private var fuzzyDb: OpaquePointer?
    private let queue = DispatchQueue(label: "rayfind.database")
    private let fuzzyQueue = DispatchQueue(label: "rayfind.database.fuzzy", qos: .utility)
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) {
        self.path = path
        queue.sync { self.openMainLocked() }
        fuzzyQueue.sync { self.openFuzzyLocked() }
    }

    deinit {
        if let fuzzyDb { sqlite3_close(fuzzyDb) }
        if let db { sqlite3_close(db) }
    }

    private func openMainLocked() {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK {
            db = handle
        } else {
            NSLog("RayFind: unable to open database at \(path): \(String(cString: sqlite3_errmsg(handle)))")
            if let handle { sqlite3_close(handle) }
            db = nil
            return
        }
        execute("PRAGMA journal_mode=WAL;")
        execute("PRAGMA synchronous=NORMAL;")
        execute("PRAGMA temp_store=MEMORY;")
        execute("PRAGMA cache_size=-32000;")
        execute("PRAGMA mmap_size=268435456;")
        createSchema()
    }

    private func openFuzzyLocked() {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK {
            fuzzyDb = handle
        } else {
            if let handle { sqlite3_close(handle) }
            fuzzyDb = nil
        }
    }

    // MARK: - Shadow build & atomic swap
    //
    // A full reindex writes into a separate staging file, so the live index
    // stays complete and fast while hundreds of thousands of rows are scanned.
    // At the end the staging file replaces the live one in a single rename.

    /// Creates an empty staging database next to the live index.
    func makeBuildDatabase() -> Database {
        let buildPath = path + ".building"
        removeSidecars(for: buildPath)
        try? FileManager.default.removeItem(atPath: buildPath)
        return Database(path: buildPath)
    }

    /// Flushes the staging database WAL before its last connection is closed.
    func prepareForSwap() {
        queue.sync { execute("PRAGMA wal_checkpoint(TRUNCATE);") }
    }

    /// Replaces the live index file with the staging one and reopens both
    /// connections. Searches wait only for the rename, never for a full scan.
    @discardableResult
    func adoptBuildDatabase() -> Bool {
        let buildPath = path + ".building"
        removeSidecars(for: buildPath)

        var succeeded = false
        queue.sync {
            execute("PRAGMA wal_checkpoint(TRUNCATE);")
            if let db {
                sqlite3_close(db)
                self.db = nil
            }
            fuzzyQueue.sync {
                if let fuzzyDb {
                    sqlite3_close(fuzzyDb)
                    self.fuzzyDb = nil
                }
            }
            removeSidecars(for: path)
            if rename(buildPath, path) == 0 {
                succeeded = true
            } else {
                NSLog("RayFind: unable to replace the index: \(String(cString: strerror(errno)))")
            }
            openMainLocked()
            fuzzyQueue.sync { self.openFuzzyLocked() }
        }
        return succeeded
    }

    private func removeSidecars(for base: String) {
        for suffix in ["-wal", "-shm", "-journal"] {
            unlink(base + suffix)
        }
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

    func fileCount(volumeId: Int64) -> Int64 {
        queue.sync { intValue("SELECT COUNT(*) FROM files WHERE volume_id = ?", [volumeId]) ?? 0 }
    }

    // MARK: - Search

    /// Fast candidate retrieval for the immediate search pass.
    ///
    /// 1. Prefix matches are fetched through an index range scan on `name_lower`
    ///    (indexed, already lowercase) and ordered by name length.
    /// 2. General substring matches are fetched with `LIMIT` and no global sort,
    ///    so SQLite can stop early even for very broad queries like "a".
    ///
    /// Ranking happens afterwards in Swift (see `SearchEngine`).
    func searchCandidates(query: String, tokens: [String], prefixLimit: Int, generalLimit: Int) -> [IndexedFile] {
        guard !tokens.isEmpty else { return [] }
        return queue.sync {
            var results: [IndexedFile] = []
            var seen = Set<String>()

            // 1. Prefix matches (range scan on idx_files_name_lower).
            do {
                var binds: [Any] = [query, query + "\u{10FFFF}"]
                var clause = "name_lower >= ? AND name_lower < ?"
                for token in tokens {
                    binds.append("%" + Database.escapeLike(token) + "%")
                    clause += " AND name_lower LIKE ? ESCAPE '\\'"
                }
                binds.append(prefixLimit)
                let sql = "SELECT name, path, is_dir, ext, size, modified_at FROM files WHERE \(clause) ORDER BY length(name) ASC LIMIT ?"
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                    bind(stmt, binds)
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let file = readFile(stmt)
                        if seen.insert(file.path).inserted {
                            results.append(file)
                        }
                    }
                }
                sqlite3_finalize(stmt)
            }

            // 2. General substring matches, no sort: stops as soon as `generalLimit` rows are found.
            do {
                var binds: [Any] = []
                let clause = tokens.map { token -> String in
                    binds.append("%" + Database.escapeLike(token) + "%")
                    return "name_lower LIKE ? ESCAPE '\\'"
                }.joined(separator: " AND ")
                binds.append(generalLimit)
                let sql = "SELECT name, path, is_dir, ext, size, modified_at FROM files WHERE \(clause) LIMIT ?"
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                    bind(stmt, binds)
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let file = readFile(stmt)
                        if seen.insert(file.path).inserted {
                            results.append(file)
                        }
                    }
                }
                sqlite3_finalize(stmt)
            }

            return results
        }
    }

    /// Streams every row on the dedicated fuzzy connection looking for names
    /// that contain the query as a subsequence ("rnte" -> "RayNote.md").
    /// Uses a raw UTF-8 byte prefilter to avoid allocating a String per row.
    func fuzzyScan(_ compactQuery: String, limit: Int) -> [IndexedFile] {
        let queryChars = Array(compactQuery)
        let queryBytes = Array(compactQuery.utf8)
        guard !queryChars.isEmpty else { return [] }

        return fuzzyQueue.sync {
            var stmt: OpaquePointer?
            let sql = "SELECT name, path, is_dir, ext, size, modified_at, name_lower FROM files"
            guard sqlite3_prepare_v2(fuzzyDb, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }

            var out: [IndexedFile] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let bytes = sqlite3_column_text(stmt, 6) else { continue }
                let length = Int(sqlite3_column_bytes(stmt, 6))
                guard Database.isSubsequence(bytes: bytes, length: length, query: queryBytes) else { continue }
                // The byte prefilter is optimistic for non-ASCII queries: verify on characters.
                let nameLower = String(cString: bytes)
                guard Database.isSubsequence(of: nameLower, chars: queryChars) else { continue }
                out.append(readFile(stmt))
                if out.count >= limit { break }
            }
            return out
        }
    }

    private static func isSubsequence(bytes: UnsafePointer<UInt8>, length: Int, query: [UInt8]) -> Bool {
        guard !query.isEmpty, length >= query.count else { return false }
        var qi = 0
        var i = 0
        let last = query.count - 1
        while i < length {
            if bytes[i] == query[qi] {
                if qi == last { return true }
                qi += 1
            }
            i += 1
        }
        return false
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
