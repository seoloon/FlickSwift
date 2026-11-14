import Foundation
import FlickCore
import GRDB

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
    private let db: DatabaseQueue

    /// `path == nil` keeps the cache in memory.
    public init(path: URL?) throws {
        do {
            db = if let path { try DatabaseQueue(path: path.path) } else { try DatabaseQueue() }
            try db.write { db in
                try db.execute(sql: """
                    CREATE TABLE IF NOT EXISTS entries (
                        key TEXT PRIMARY KEY,
                        server TEXT NOT NULL,
                        value BLOB NOT NULL,
                        fetched_at INTEGER NOT NULL,
                        ttl INTEGER NOT NULL
                    );
                    CREATE INDEX IF NOT EXISTS entries_server ON entries(server);
                    """)
            }
        } catch {
            throw Self.fail(error)
        }
    }

    private static func fail(_ error: any Error) -> FlickError {
        .storage(FlickCode.stoCache.tag("The metadata cache failed (\(error)). Clear it in Settings › Network & Cache."))
    }

    private static func now() -> Int { Int(Date().timeIntervalSince1970) }

    public func get<T: Decodable & Sendable>(_ key: String) throws -> Cached<T>? {
        let row: Row?
        do {
            row = try db.read { try Row.fetchOne($0, sql: "SELECT value, fetched_at, ttl FROM entries WHERE key = ?", arguments: [key]) }
        } catch { throw Self.fail(error) }
        guard let row else { return nil }
        let bytes: Data = row["value"]
        let fetchedAt: Int = row["fetched_at"]
        let ttl: Int = row["ttl"]
        // Schema changed between versions: treat as a miss.
        guard let value = try? JSONStore.decoder.decode(T.self, from: bytes) else { return nil }
        return Cached(value: value, fresh: Self.now() - fetchedAt < ttl, storedAt: Date(timeIntervalSince1970: TimeInterval(fetchedAt)))
    }

    public func put<T: Encodable>(server: String, key: String, value: T, ttlSecs: Int) throws {
        let bytes: Data
        do { bytes = try JSONStore.encoder.encode(value) } catch {
            throw FlickError.storage(FlickCode.stoCache.tag("The metadata cache could not store a result (\(error))."))
        }
        let now = Self.now()
        do {
            try db.write {
                try $0.execute(sql: """
                    INSERT INTO entries (key, server, value, fetched_at, ttl) VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT(key) DO UPDATE SET server = excluded.server, value = excluded.value,
                        fetched_at = excluded.fetched_at, ttl = excluded.ttl
                    """, arguments: [key, server, bytes, now, ttlSecs])
            }
        } catch { throw Self.fail(error) }
    }

    /// Drops every entry whose key starts with `prefix`.
    @discardableResult
    public func invalidatePrefix(_ prefix: String) throws -> Int {
        let escaped = prefix.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        return try run("DELETE FROM entries WHERE key LIKE ? ESCAPE '\\'", [escaped + "%"])
    }

    @discardableResult
    public func invalidateServer(_ server: String) throws -> Int {
        try run("DELETE FROM entries WHERE server = ?", [server])
    }

    /// Removes entries older than `maxAgeSecs` regardless of TTL.
    @discardableResult
    public func purgeOlderThan(_ maxAgeSecs: Int) throws -> Int {
        try run("DELETE FROM entries WHERE fetched_at < ?", [Self.now() - maxAgeSecs])
    }

    public func clear() throws {
        try run("DELETE FROM entries", [])
    }

    @discardableResult
    private func run(_ sql: String, _ args: StatementArguments) throws -> Int {
        do {
            return try db.write { db in
                try db.execute(sql: sql, arguments: args)
                return db.changesCount
            }
        } catch { throw Self.fail(error) }
    }
}
