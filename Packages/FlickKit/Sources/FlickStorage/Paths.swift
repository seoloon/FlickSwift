import Foundation
import FlickCore

/// Where Flick keeps its data: the small documents (settings, servers,
/// identity) and, apart, the regenerable caches (metadata database,
/// artwork). Tests and demo runs put everything in one folder
/// (`Paths(root: tmp)`).
public struct Paths: Sendable, Hashable {
    /// Where the small documents live.
    public enum Documents: Sendable, Hashable {
        /// One JSON file per document in this folder (macOS, iOS, tests).
        case folder(URL)
        /// One `UserDefaults` value per document, in this suite (`nil`: the
        /// app's own). tvOS keeps no app file for sure: only Caches and tmp,
        /// both purgeable.
        case userDefaults(suite: String?)
    }

    public let documents: Documents
    /// Regenerable data the system may purge (and never backs up).
    public let caches: URL

    public init(documents: Documents, caches: URL) {
        self.documents = documents
        self.caches = caches
    }

    /// Everything in one folder (tests, demo runs).
    public init(root: URL) {
        self.init(documents: .folder(root), caches: root)
    }

    /// The running app's: the documents in Application Support (in
    /// `UserDefaults` on tvOS), the caches in Caches. Throws rather than fall
    /// back to a temporary folder, which would lose the servers silently.
    public static func standard() throws(FlickError) -> Paths {
        let caches = try directory(.cachesDirectory).appendingPathComponent("Flick", isDirectory: true)
        #if os(tvOS)
        return Paths(documents: .userDefaults(suite: nil), caches: caches)
        #else
        let support = try directory(.applicationSupportDirectory).appendingPathComponent("Flick", isDirectory: true)
        return Paths(documents: .folder(support), caches: caches)
        #endif
    }

    private static func directory(_ which: FileManager.SearchPathDirectory) throws(FlickError) -> URL {
        do {
            return try FileManager.default.url(for: which, in: .userDomainMask, appropriateFor: nil, create: true)
        } catch {
            throw .storage(FlickCode.stoFile.tag("Flick cannot open its folder on this device (\(error))."))
        }
    }

    public var cacheDatabase: URL { caches.appendingPathComponent("cache.sqlite") }
    public var images: URL { caches.appendingPathComponent("images", isDirectory: true) }

    /// The downloads folder, with the documents and never in Caches (D-C5-4).
    /// Nil without a documents folder: tvOS keeps no download (D-C5-2).
    public var downloads: URL? {
        guard case .folder(let root) = documents else { return nil }
        return root.appendingPathComponent("Downloads", isDirectory: true)
    }

    /// Where the documents are, as Settings › About shows it.
    public var documentsLocation: String {
        switch documents {
        case .folder(let url): url.path
        case .userDefaults: "UserDefaults"
        }
    }

    /// Caches kept with the documents before they moved to Caches (chantier 1):
    /// regenerable, so removed rather than moved. Nothing happens when the
    /// caches already share the documents' folder (tests, demo runs).
    public func removeLegacyCaches() {
        guard case .folder(let root) = documents, root.standardizedFileURL != caches.standardizedFileURL else { return }
        for name in ["cache.sqlite", "cache.sqlite-wal", "cache.sqlite-shm", "images"] {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
        }
    }
}
