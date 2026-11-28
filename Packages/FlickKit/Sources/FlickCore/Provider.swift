import Foundation

// The contract every media server backend implements. Playback operations
// arrive with `PlaybackProvider` (chantier 2), administration with
// `AdminProvider` (chantier 5) and person details in chantier 3.

/// Previous/next items around an episode, for autoplay and player buttons.
public struct Adjacent: Hashable, Codable, Sendable {
    public var previous: MediaItem?
    public var next: MediaItem?

    public init(previous: MediaItem? = nil, next: MediaItem? = nil) {
        self.previous = previous
        self.next = next
    }
}

/// Catalogue operations of one server connection.
///
/// Implementations must map *their* semantics onto the common model and must
/// not fake features: throw `FlickError.unsupported` instead. They must also
/// honour cooperative cancellation (check `Task.isCancelled`, use cancellable
/// awaits): `Catalog`'s per-server deadline only cancels the call, it cannot
/// stop one that ignores it.
public protocol MediaProvider: Sendable {
    var kind: ProviderKind { get }
    var descriptor: ServerDescriptor { get }

    func status() async -> ServerStatus
    func libraries() async throws -> [Library]
    func home() async throws -> [HomeRow]
    func items(_ query: ItemQuery) async throws -> Page<MediaItem>
    /// Full detail, including technical sources.
    func item(_ id: ItemRef) async throws -> MediaItem
    /// Seasons of a series, episodes of a season, items of a collection or
    /// playlist. `kind` is the parent's kind (ordering rules differ).
    func children(_ id: ItemRef, kind: ItemKind) async throws -> [MediaItem]
    func search(_ term: String, limit: Int) async throws -> [MediaItem]
    func similar(_ id: ItemRef, limit: Int) async throws -> [MediaItem]
    func adjacentEpisodes(_ id: ItemRef) async throws -> Adjacent
    func setPlayed(_ id: ItemRef, _ played: Bool) async throws
    func setFavorite(_ id: ItemRef, _ favorite: Bool) async throws
    /// The signed-in user's favourites across the whole server, newest first.
    func favorites(limit: Int) async throws -> [MediaItem]
    /// Genres of the movies (or series) of the whole server, as it spells them.
    func genres(_ kind: ItemKind) async throws -> [String]
    /// Titles of one kind in one genre, across every library of the server.
    /// `query.genre` is matched ignoring case and accents; an unknown genre is
    /// an empty list, not an error.
    func byGenre(_ query: GenreQuery) async throws -> [MediaItem]
    /// What the server knows about a person (an id from a credit).
    func person(_ id: ItemRef) async throws -> PersonInfo
    /// Movies and series featuring a person, found by `hint` when it is a
    /// person of this server, else by name.
    func personItems(_ name: String, hint: ItemRef?) async throws -> [MediaItem]
    /// Authenticated URL for an image. Internal: never shown to the person.
    func imageURL(_ image: ImageRef, size: ImageSize) throws -> URL
    /// Headers to attach when fetching `imageURL` (auth).
    func authHeaders() -> [String: String]
}

extension MediaProvider {
    /// Default: the favourites filter of `items`, so a server whose `items`
    /// refuses that filter reports `unsupported`.
    public func favorites(limit: Int) async throws -> [MediaItem] {
        let query = ItemQuery(
            parent: nil,
            kinds: [.movie, .series, .episode, .collection],
            filter: ItemFilter(favoritesOnly: true),
            sort: .dateAdded,
            order: .descending,
            start: 0,
            limit: limit
        )
        return try await items(query).items
    }

    public func genres(_ kind: ItemKind) async throws -> [String] {
        throw FlickError.unsupported("genres")
    }

    public func byGenre(_ query: GenreQuery) async throws -> [MediaItem] {
        throw FlickError.unsupported("browsing by genre")
    }

    public func person(_ id: ItemRef) async throws -> PersonInfo {
        throw FlickError.unsupported("person details")
    }

    public func personItems(_ name: String, hint: ItemRef?) async throws -> [MediaItem] {
        throw FlickError.unsupported("person search")
    }
}

// MARK: Administration

/// A client connected to the server (`AdminSession` of the desktop).
public struct AdminSession: Hashable, Codable, Sendable {
    public var id: String
    public var user: String
    public var client: String
    public var device: String
    public var title: String?
    public var state: String?
    public var transcoding: Bool?

    public init(id: String, user: String, client: String, device: String, title: String? = nil, state: String? = nil, transcoding: Bool? = nil) {
        self.id = id
        self.user = user
        self.client = client
        self.device = device
        self.title = title
        self.state = state
        self.transcoding = transcoding
    }
}

/// A scheduled task (Jellyfin) or butler task (Plex).
public struct AdminTask: Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var category: String?
    public var state: String
    /// Percent, 0…100.
    public var progress: Double?
    public var lastResult: String?

    public init(id: String, name: String, category: String? = nil, state: String, progress: Double? = nil, lastResult: String? = nil) {
        self.id = id
        self.name = name
        self.category = category
        self.state = state
        self.progress = progress
        self.lastResult = lastResult
    }
}

public struct AdminUser: Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var isAdmin: Bool
    public var isDisabled: Bool
    public var lastActivity: String?

    public init(id: String, name: String, isAdmin: Bool, isDisabled: Bool, lastActivity: String? = nil) {
        self.id = id
        self.name = name
        self.isAdmin = isAdmin
        self.isDisabled = isDisabled
        self.lastActivity = lastActivity
    }
}

public struct AdminServerInfo: Hashable, Codable, Sendable {
    public var name: String
    public var version: String
    public var os: String?
    public var updateAvailable: Bool?
    public var transcodeHwAccel: String?
    /// Provider-specific facts shown as a label / value list.
    public var extra: [AdminFact]

    public init(name: String, version: String, os: String? = nil, updateAvailable: Bool? = nil,
                transcodeHwAccel: String? = nil, extra: [AdminFact] = []) {
        self.name = name
        self.version = version
        self.os = os
        self.updateAvailable = updateAvailable
        self.transcodeHwAccel = transcodeHwAccel
        self.extra = extra
    }
}

public struct AdminFact: Hashable, Codable, Sendable {
    public var label: String
    public var value: String

    public init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }
}

/// Server management. Every call is authorised by the server: a 401 or 403
/// is `FlickError.forbidden`, never worked around. Port of `AdminProvider`.
public protocol AdminProvider: MediaProvider {
    func serverInfo() async throws -> AdminServerInfo
    func sessions() async throws -> [AdminSession]
    func users() async throws -> [AdminUser]
    func tasks() async throws -> [AdminTask]
    func runTask(_ id: String) async throws
    func scanLibrary(_ library: ItemRef) async throws
    func logs() async throws -> [String]
}
