import Foundation
import CryptoKit
import FlickCore

private func hex(_ digest: SHA256.Digest) -> String {
    digest.map { String(format: "%02x", $0) }.joined()
}

/// Cache key of an image at a size bucket: SHA-256, so paths never leak
/// server URLs or tokens.
public func cacheKey(_ image: ImageRef, size: ImageSize) -> String {
    var h = SHA256()
    h.update(data: Data(image.item.description.utf8))
    h.update(data: Data([0]))
    h.update(data: Data(image.tag.utf8))
    h.update(data: Data([0]))
    // The desktop hashes the variant's name (`Card`).
    h.update(data: Data((size.rawValue.prefix(1).uppercased() + size.rawValue.dropFirst()).utf8))
    return hex(h.finalize())
}

/// Cache key for a profile picture fetched from a public URL.
public func avatarCacheKey(_ url: URL) -> String { urlKey("avatar\0", url) }

/// Cache key for a TMDB photo or poster.
public func tmdbCacheKey(_ url: URL) -> String { urlKey("tmdb\0", url) }

private func urlKey(_ prefix: String, _ url: URL) -> String {
    var h = SHA256()
    h.update(data: Data(prefix.utf8))
    h.update(data: Data(url.absoluteString.utf8))
    return hex(h.finalize())
}

/// Artwork cache on disk. Eviction is LRU by modification time (touched on
/// read), capped in bytes.
public actor ImageCache {
    /// How recent a file's LRU mark may be before a read refreshes it.
    private static let touchInterval: TimeInterval = 3600
    /// Writes between two trims: the budget holds without a walk of the folder per picture.
    static let trimEvery = 50

    private let directory: URL
    public var maxBytes: Int
    private var counter = 0

    public init(directory: URL, maxBytes: Int) throws {
        self.directory = directory
        self.maxBytes = maxBytes
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch { throw Self.fail(error) }
    }

    public func setMaxBytes(_ value: Int) { maxBytes = value }

    private static func fail(_ error: any Error) -> FlickError {
        .storage(FlickCode.stoImageCache.tag("The picture cache could not be updated (\(error)). Check the disk space."))
    }

    private nonisolated func path(_ key: String) -> URL {
        // Two-level fan-out keeps directories small.
        directory.appendingPathComponent(String(key.prefix(2)), isDirectory: true).appendingPathComponent(key)
    }

    /// Off the actor: reads never queue behind each other or behind a write
    /// (a write replaces the file atomically).
    public nonisolated func get(_ key: String) -> Data? {
        let url = path(key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        // Touch for LRU, at most once per interval: eviction only needs a rough order.
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let now = Date()
        if modified.map({ now.timeIntervalSince($0) > Self.touchInterval }) ?? true {
            try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
        }
        return data
    }

    public func put(_ key: String, data: Data) throws {
        let url = path(key)
        // A temp name of its own, so two writers of one key never share a file.
        counter += 1
        let tmp = url.deletingLastPathComponent().appendingPathComponent("\(key).\(ProcessInfo.processInfo.processIdentifier)-\(counter).tmp")
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: tmp)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw Self.fail(error)
        }
        if counter % Self.trimEvery == 0 { _ = try? enforceLimit() }
    }

    private func files() -> [(url: URL, size: Int, modified: Date)] {
        guard let walker = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]) else { return [] }
        var out: [(URL, Int, Date)] = []
        for case let url as URL in walker {
            guard let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]), v.isRegularFile == true else { continue }
            out.append((url, v.fileSize ?? 0, v.contentModificationDate ?? .distantPast))
        }
        return out
    }

    /// Evicts least-recently-used files until the cache fits 90% of its
    /// budget. Returns the number of bytes freed.
    @discardableResult
    public func enforceLimit() throws -> Int {
        let all = files()
        var total = all.reduce(0) { $0 + $1.size }
        guard total > maxBytes else { return 0 }
        var freed = 0
        for file in all.sorted(by: { $0.modified < $1.modified }) {
            if total <= maxBytes / 10 * 9 { break }
            if (try? FileManager.default.removeItem(at: file.url)) != nil {
                total -= file.size
                freed += file.size
            }
        }
        return freed
    }

    public func clear() throws {
        do {
            try FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch { throw Self.fail(error) }
    }

    public func sizeBytes() -> Int {
        files().reduce(0) { $0 + $1.size }
    }
}
