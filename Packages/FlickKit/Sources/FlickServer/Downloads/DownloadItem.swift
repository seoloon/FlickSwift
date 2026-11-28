#if !os(tvOS)
import Foundation

// One download, as it is persisted (`downloads.json`) and shown. Port of
// `DESK/crates/flickdd/src/item.rs`. No `sealed` field: files are not
// encrypted (D-C5-5). File names are relative to the downloads folder,
// whose absolute path changes with each iOS update (D-C5-4).

public enum DownloadBackend: String, Codable, Sendable {
    case jellyfin, plex
}

public enum DownloadKind: String, Codable, Sendable {
    case movie, episode
}

public enum DownloadState: String, Codable, Sendable {
    /// Waiting for a local slot.
    case queued
    /// A worker is on it (it may be waiting to retry: see `note`).
    case active
    /// Stopped: by the user, or after repeated failures (see `error`).
    case paused
    case done
    /// Cannot be downloaded at all (see `error`).
    case failed
}

/// What a caller gives to start a download.
public struct NewDownload: Equatable, Sendable {
    public var backend: DownloadBackend
    /// The backend's own id of the movie or episode.
    public var itemID: String
    /// The app's reference to the same item, to link a download back to the library.
    public var itemRef: String
    public var title: String
    public var subtitle: String?
    public var kind: DownloadKind?

    public init(backend: DownloadBackend, itemID: String, itemRef: String, title: String, subtitle: String? = nil, kind: DownloadKind? = nil) {
        self.backend = backend
        self.itemID = itemID
        self.itemRef = itemRef
        self.title = title
        self.subtitle = subtitle
        self.kind = kind
    }
}

public struct DownloadItem: Codable, Identifiable, Equatable, Sendable {
    /// A v4 UUID as 32 lower-case hex digits.
    public var id: String
    public var backend: DownloadBackend
    public var itemID: String
    public var itemRef: String
    public var title: String
    public var subtitle: String?
    public var kind: DownloadKind?
    public var state: DownloadState
    /// Bytes safely written to the partial file (never more than are on disk).
    public var offset: UInt64
    /// Identity of the last grant: a new grant with another size or ETag means the file changed.
    public var size: UInt64?
    public var etag: String?
    public var filename: String?
    public var mime: String?
    /// The partial file's name in the downloads folder.
    public var tempName: String
    /// The finished file's name in the downloads folder.
    public var finalName: String?
    /// Why it is paused or failed, in a sentence for the user.
    public var error: String?
    /// What it is doing when that is not "downloading" (waiting, retrying).
    public var note: String?
    /// Bytes per second, while downloading.
    public var speed: UInt64?
    /// A finished download whose file is gone. Worked out at load, never read from disk.
    public var missing = false
    public var createdMs: Int64

    enum CodingKeys: String, CodingKey {
        case id, backend, itemID = "itemId", itemRef, title, subtitle, kind, state, offset, size, etag, filename, mime
        case tempName, finalName, error, note, speed, createdMs
    }

    public init(_ request: NewDownload, nowMs: Int64) {
        id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        backend = request.backend
        itemID = request.itemID
        itemRef = request.itemRef
        title = request.title
        subtitle = request.subtitle
        kind = request.kind
        state = .queued
        offset = 0
        tempName = "\(id).part"
        createdMs = nowMs
    }
}
#endif
