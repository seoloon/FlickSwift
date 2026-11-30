import Foundation
import SQLite3
import FlickCore

public struct Cached<T: Sendable>: Sendable {
    public var value: T
    /// Still within its TTL.
    public var fresh: Bool
    public var storedAt: Date

    public init(value: T, fresh: Bool, storedAt: Date) {
        self.value = value
        self.fresh = fresh
        self.storedAt = storedAt
    }
}

/// Metadata cache (SQLite). Servers remain the source of truth: entries have
/// a TTL, are served stale-while-revalidate by the catalogue layer, and are
/// invalidated on every mutation.
public actor MetadataCache {
    /// Used by this actor only, one statement at a time.
    private let db: SQLiteConnection

    /// `path == nil` keeps the cache in memory.
    public init(path: URL?) throws {
        do {
            let connection = try SQLiteConnection(path: path?.path ?? ":memory:")
            try connection.exec("""
                CREATE TABLE IF NOT EXISTS entries (
                    key TEXT PRIMARY KEY,
                    server TEXT NOT NULL,
                    value BLOB NOT NULL,
                    fetched_at INTEGER NOT NULL,
                    ttl INTEGER NOT NULL
                );
                CREATE INDEX IF NOT EXISTS entries_server ON entries(server);
                """)
            db = connection
        } catch {
            throw Self.fail(error)
        }
    }

    private static func fail(_ error: any Error) -> FlickError {
        .storage(FlickCode.stoCache.tag("The metadata cache failed (\(error)). Clear it in Settings › Network & Cache."))
    }

    private static func now() -> Int { Int(Date().timeIntervalSince1970) }

    public func get<T: Decodable & Sendable>(_ key: String) throws -> Cached<T>? {
        let row: (bytes: Data, fetchedAt: Int, ttl: Int)?
        do {
            row = try db.run("SELECT value, fetched_at, ttl FROM entries WHERE key = ?", [.text(key)]) { s in
                (bytes: SQLiteConnection.blob(s, 0), fetchedAt: SQLiteConnection.int(s, 1), ttl: SQLiteConnection.int(s, 2))
            }
        } catch { throw Self.fail(error) }
        guard let row else { return nil }
        // Schema changed between versions: treat as a miss.
        guard let value = try? JSONStore.decoder.decode(T.self, from: row.bytes) else { return nil }
        return Cached(value: value, fresh: Self.now() - row.fetchedAt < row.ttl, storedAt: Date(timeIntervalSince1970: TimeInterval(row.fetchedAt)))
    }

    public func put<T: Encodable>(server: String, key: String, value: T, ttlSecs: Int) throws {
        let bytes: Data
        do { bytes = try JSONStore.encoder.encode(value) } catch {
            throw FlickError.storage(FlickCode.stoCache.tag("The metadata cache could not store a result (\(error))."))
        }
        try run("""
            INSERT INTO entries (key, server, value, fetched_at, ttl) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET server = excluded.server, value = excluded.value,
                fetched_at = excluded.fetched_at, ttl = excluded.ttl
            """, [.text(key), .text(server), .blob(bytes), .int(Self.now()), .int(ttlSecs)])
    }

    /// Drops the entry stored under exactly `key` (a primary-key lookup).
    @discardableResult
    public func invalidate(_ key: String) throws -> Int {
        try run("DELETE FROM entries WHERE key = ?", [.text(key)])
    }

    @discardableResult
    public func invalidateServer(_ server: String) throws -> Int {
        try run("DELETE FROM entries WHERE server = ?", [.text(server)])
    }

    /// Removes entries older than `maxAgeSecs` regardless of TTL.
    @discardableResult
    public func purgeOlderThan(_ maxAgeSecs: Int) throws -> Int {
        try run("DELETE FROM entries WHERE fetched_at < ?", [.int(Self.now() - maxAgeSecs)])
    }

    public func clear() throws {
        try run("DELETE FROM entries", [])
    }

    /// Runs a write; returns the number of rows it changed.
    @discardableResult
    private func run(_ sql: String, _ args: [SQLiteConnection.Value]) throws -> Int {
        do {
            _ = try db.run(sql, args) { _ in () }
            return db.changes
        } catch { throw Self.fail(error) }
    }
}

/// `SQLITE_TRANSIENT`, which C macros do not bring to Swift: SQLite copies the bound bytes.
private var SQLITE_TRANSIENT: sqlite3_destructor_type { unsafeBitCast(-1, to: sqlite3_destructor_type.self) }

struct SQLiteError: Error, CustomStringConvertible {
    var code: Int32
    var message: String
    var description: String { "SQLite error \(code): \(message)" }
}

/// One connection on the system SQLite. Not thread-safe by itself: its owner
/// (`MetadataCache`, an actor) serialises the calls. Closed when released.
final class SQLiteConnection: @unchecked Sendable {
    enum Value {
        case text(String)
        case int(Int)
        case blob(Data)
    }

    private let handle: OpaquePointer

    init(path: String) throws(SQLiteError) {
        var handle: OpaquePointer?
        let code = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard code == SQLITE_OK, let handle else {
            let error = SQLiteError(code: code, message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open \(path)")
            sqlite3_close_v2(handle)
            throw error
        }
        self.handle = handle
    }

    deinit { sqlite3_close_v2(handle) }

    private var lastError: SQLiteError {
        SQLiteError(code: sqlite3_errcode(handle), message: String(cString: sqlite3_errmsg(handle)))
    }

    /// Rows changed by the last write.
    var changes: Int { Int(sqlite3_changes(handle)) }

    /// Runs statements without arguments (the schema).
    func exec(_ sql: String) throws(SQLiteError) {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw lastError }
    }

    /// Runs one statement with `args` bound in order; `row` reads its first
    /// result row, `nil` when there is none.
    func run<Row>(_ sql: String, _ args: [Value], row: (OpaquePointer) -> Row) throws(SQLiteError) -> Row? {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared else { throw lastError }
        defer { sqlite3_finalize(statement) }
        for (i, arg) in args.enumerated() {
            let index = Int32(i + 1)
            let code = switch arg {
            case .text(let text): sqlite3_bind_text(statement, index, text, -1, SQLITE_TRANSIENT)
            case .int(let number): sqlite3_bind_int64(statement, index, Int64(number))
            case .blob(let data): data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32($0.count), SQLITE_TRANSIENT) }
            }
            guard code == SQLITE_OK else { throw lastError }
        }
        switch sqlite3_step(statement) {
        case SQLITE_ROW: return row(statement)
        case SQLITE_DONE: return nil
        default: throw lastError
        }
    }

    static func int(_ statement: OpaquePointer, _ column: Int32) -> Int {
        Int(sqlite3_column_int64(statement, column))
    }

    static func blob(_ statement: OpaquePointer, _ column: Int32) -> Data {
        guard let bytes = sqlite3_column_blob(statement, column) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
    }
}
