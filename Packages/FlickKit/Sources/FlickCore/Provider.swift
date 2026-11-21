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
