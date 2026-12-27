import AforesaidCore
import Foundation
import SQLite3

/// Finds sentences. The file can be deleted at any time: everything in it comes from the recordings and is made again.
actor SearchIndex {
    struct Found: Equatable {
        var recording: String
        var revision: Int?
        var line: Int
        var start: Double
        var speaker: String?
        var text: String
        /// The found words: first and one past the last character, counted in UTF-16.
        var marks: [[Int]]
    }
    /// Another number once macOS knows Russian, so that everything is indexed again with its forms.
    private static let layout: Int32 = Words.hasRussian ? 2 : 1
    private static let mostWords = 30

    private nonisolated let queue = DispatchSerialQueue(label: "aforesaid.search", qos: .utility)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
    private let store: Store
    private var db: OpaquePointer?
    private var words = Words()
    private var isDamaged = false
    private var generation = 0
    /// Which file is open. Somebody can delete it or put another one there.
    private var opened: FileID?
    private struct FileID: Equatable {
        var device: dev_t, inode: ino_t
        init?(_ url: URL) {
            var s = stat()
            guard stat(url.path, &s) == 0 else { return nil }
            (device, inode) = (s.st_dev, s.st_ino)
        }
    }

    init(store: Store) { self.store = store }
    isolated deinit { sqlite3_close_v2(db) }

    // MARK: Keeping it up to date

    /// Recordings whose text here is missing or old. Forgets those that are gone.
    /// `generation` is the index that this is true for.
    func outdated() throws -> (ids: [String], generation: Int) {
        try open()
        var there: [String: String] = [:]
        try rows("SELECT id, stamp FROM recordings") { there[text($0, 0)] = text($0, 1) }
        let all = try store.list().filter { $0.state != .recording }
        for id in Set(there.keys).subtracting(all.map(\.id)) { try forget(id) }
        return (all.filter { there[$0.id] != store.searchable($0).stamp }.map(\.id), generation)
    }

    func add(_ id: String) throws {
        try open()
        guard let m = try? store.find(id), m.state != .recording else { return }
        let (revision, stamp) = store.searchable(m), lines = try store.searchableLines(id, revision)
        try inOneStep {
            try remove(id)
            try run(
                "INSERT INTO recordings (id, stamp, revision, at) VALUES (?, ?, ?, ?)",
                [id, stamp, revision, m.startedAt.timeIntervalSince1970])
            for l in lines {
                try run(
                    "INSERT INTO lines (recording, line, start, speaker, text) VALUES (?, ?, ?, ?, ?)",
                    [id, l.id, l.start, l.speaker, l.text])
                let row = Int(sqlite3_last_insert_rowid(db))
                try run("INSERT INTO forms (rowid, text) VALUES (?, ?)", [row, words.forms(l.text)])
                try run("INSERT INTO parts (rowid, text) VALUES (?, ?)", [row, Words.plain(l.text)])
            }
        }
    }

    func forget(_ id: String) throws {
        try open()
        try inOneStep { try remove(id) }
    }

    private func remove(_ id: String) throws {
        for table in ["forms", "parts"] { try run("DELETE FROM \(table) WHERE rowid IN (SELECT id FROM lines WHERE recording = ?)", [id]) }
        try run("DELETE FROM lines WHERE recording = ?", [id])
        try run("DELETE FROM recordings WHERE id = ?", [id])
    }

    // MARK: Searching

    /// Sentences that have all the words. Those with exactly this text come first, then the newest. `speakers` limits it to these voices.
    func find(_ r: SearchRequest, speakers: [(recording: String, speaker: String)]?, limit: Int) throws -> [Found] {
        try open()
        let ranges = Words.split(r.text)
        guard ranges.count <= Self.mostWords else { throw StorageError("Search for \(Self.mostWords) words at most.") }
        guard !ranges.isEmpty, speakers?.isEmpty != true else { return [] }
        var conditions: [String] = [], values: [Any?] = []
        for range in ranges {
            let wanted = Wanted(String(r.text[range]), &words)
            var either = "l.id IN (SELECT rowid FROM forms WHERE forms MATCH ?)"
            values.append(wanted.forms.sorted().map(Self.quoted).joined(separator: " OR "))
            if let part = wanted.part {
                either += " OR l.id IN (SELECT rowid FROM parts WHERE parts MATCH ?)"
                values.append(Self.quoted(part))
            }
            conditions.append("(\(either))")
        }
        if let id = r.recording {
            conditions.append("l.recording = ?")
            values.append(id)
        }
        if let from = r.from {
            conditions.append("r.at >= ?")
            values.append(from.timeIntervalSince1970)
        }
        if let to = r.to {
            conditions.append("r.at < ?")
            values.append(to.timeIntervalSince1970)
        }
        if let speakers {
            conditions.append("(l.recording, l.speaker) IN (VALUES \(speakers.map { _ in "(?, ?)" }.joined(separator: ", ")))")
            for s in speakers { values += [s.recording, s.speaker] }
        }
        var order = "r.at DESC, l.start"
        let phrase = Words.plain(r.text.trimmingCharacters(in: .whitespaces))
        if phrase.count >= 3 {
            order = "l.id IN (SELECT rowid FROM parts WHERE parts MATCH ?) DESC, " + order
            values.append(Self.quoted(phrase))
        }
        var out: [Found] = []
        try rows(
            """
            SELECT l.recording, r.revision, l.line, l.start, l.speaker, l.text FROM lines l JOIN recordings r ON r.id = l.recording
            WHERE \(conditions.joined(separator: " AND ")) ORDER BY \(order) LIMIT ?
            """, values + [limit]
        ) {
            out.append(
                Found(
                    recording: text($0, 0), revision: sqlite3_column_type($0, 1) == SQLITE_NULL ? nil : Int(sqlite3_column_int64($0, 1)),
                    line: Int(sqlite3_column_int64($0, 2)), start: sqlite3_column_double($0, 3),
                    speaker: sqlite3_column_type($0, 4) == SQLITE_NULL ? nil : text($0, 4), text: text($0, 5), marks: []))
        }
        let wanted = ranges.map { Wanted(String(r.text[$0]), &words) }
        for i in out.indices { out[i].marks = marks(wanted, in: out[i].text) }
        return out
    }

    private func marks(_ wanted: [Wanted], in text: String) -> [[Int]] {
        Words.split(text).filter { range in wanted.contains { $0.fits(String(text[range]), &words) } }
            .map { [$0.lowerBound.utf16Offset(in: text), $0.upperBound.utf16Offset(in: text)] }
    }

    private static func quoted(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }

    // MARK: SQLite

    /// Another number means that everything has to be read in again.
    func current() -> Int? { isIntact() ? generation : nil }
    private func isIntact() -> Bool { db != nil && !isDamaged && opened == FileID(store.indexFile) }

    private func open() throws {
        if db != nil, !isIntact() { return try reset() }
        guard db == nil else { return }
        do { try connect() } catch {
            // Damaged. Nothing in it is worth saving.
            Log.server.error("The search index is made again")
            try reset()
        }
    }

    func reset() throws {
        sqlite3_close_v2(db)
        db = nil
        isDamaged = false
        generation += 1
        for suffix in ["", "-journal", "-wal", "-shm"] {
            let file = URL(fileURLWithPath: store.indexFile.path + suffix)
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
        try connect()
    }

    private func connect() throws {
        if !FileManager.default.fileExists(atPath: store.indexFile.path) {
            _ = FileManager.default.createFile(atPath: store.indexFile.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        do {
            guard sqlite3_open_v2(store.indexFile.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw failure() }
            opened = FileID(store.indexFile)
            var layout: Int32 = 0
            try rows("PRAGMA user_version") { layout = sqlite3_column_int($0, 0) }
            guard layout == 0 || layout == Self.layout else { throw StorageError("An index of another version") }
            // Deleted text must be gone from the file too.
            try run("PRAGMA secure_delete = ON")
            guard layout == 0 else { return try run("SELECT count(*) FROM recordings") }
            try inOneStep {
                try run("CREATE TABLE recordings (id TEXT PRIMARY KEY, stamp TEXT NOT NULL, revision INTEGER, at REAL NOT NULL)")
                try run(
                    "CREATE TABLE lines (id INTEGER PRIMARY KEY, recording TEXT NOT NULL, line INTEGER NOT NULL, start REAL NOT NULL, speaker TEXT, text TEXT NOT NULL)"
                )
                try run("CREATE INDEX lines_of ON lines (recording)")
                try run("CREATE VIRTUAL TABLE forms USING fts5(text, tokenize = 'unicode61')")
                try run("CREATE VIRTUAL TABLE parts USING fts5(text, tokenize = 'trigram')")
                for table in ["forms", "parts"] { try run("INSERT INTO \(table) (\(table), rank) VALUES ('secure-delete', 1)") }
                try run("PRAGMA user_version = \(Self.layout)")
            }
        } catch {
            sqlite3_close_v2(db)
            db = nil
            throw error
        }
    }

    private func failure() -> StorageError {
        if [SQLITE_CORRUPT, SQLITE_NOTADB].contains(sqlite3_errcode(db)) { isDamaged = true }
        return StorageError("The search index failed: \(String(cString: sqlite3_errmsg(db)))")
    }

    private func inOneStep(_ work: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try work()
            try run("COMMIT")
        } catch {
            sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
            throw error
        }
    }

    private func run(_ sql: String, _ values: [Any?] = []) throws { try rows(sql, values) { _ in } }

    private func rows(_ sql: String, _ values: [Any?] = [], _ row: (OpaquePointer) -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        defer { sqlite3_finalize(statement) }
        for (i, value) in values.enumerated() {
            let at = Int32(i + 1), result: Int32
            switch value {
            case let v as String: result = sqlite3_bind_text(statement, at, v, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case let v as Int: result = sqlite3_bind_int64(statement, at, Int64(v))
            case let v as Double: result = sqlite3_bind_double(statement, at, v)
            default: result = sqlite3_bind_null(statement, at)
            }
            guard result == SQLITE_OK else { throw failure() }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(statement)
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }

    private func text(_ statement: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
    }
}
