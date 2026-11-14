import Foundation
import FlickCore

/// A configurable `MediaProvider` for tests of the layers above providers.
///
/// Every read answers from its configured value after `delay`, or throws
/// `error` when one is set. A read left unconfigured (`nil`) throws
/// `FlickError.unsupported`, like a server without the feature. Configure it
/// before sharing it: the properties are plain vars.
public final class FakeProvider: MediaProvider, @unchecked Sendable {
    public let kind: ProviderKind
    public let descriptor: ServerDescriptor

    public var delay: Duration
    public var error: FlickError?
    public var homeRows: [HomeRow]?
    public var librariesResult: [Library]?
    public var searchResults: [MediaItem]?
    public var similarResults: [MediaItem]?
    public var favoritesResult: [MediaItem]?
    public var personResult: [MediaItem]?
    public var genresResult: [String]?
    public var byGenreResult: [MediaItem]?
    public var itemResult: MediaItem?
    public var childrenResult: [MediaItem]?
    public var adjacentResult: Adjacent?
    /// Pages served by `items(_:)`, by the first requested kind.
    public var itemsByKind: [ItemKind: [MediaItem]]?

    private let calls = CallLog()

    public init(
        descriptor: ServerDescriptor = FakeProvider.makeDescriptor(),
        delay: Duration = .zero,
        error: FlickError? = nil,
        homeRows: [HomeRow]? = nil,
        libraries: [Library]? = nil,
        search: [MediaItem]? = nil,
        similar: [MediaItem]? = nil,
        favorites: [MediaItem]? = nil,
        personItems: [MediaItem]? = nil,
        genres: [String]? = nil,
        byGenre: [MediaItem]? = nil,
        item: MediaItem? = nil,
        children: [MediaItem]? = nil,
        adjacent: Adjacent? = nil,
        itemsByKind: [ItemKind: [MediaItem]]? = nil
    ) {
        self.kind = descriptor.kind
        self.descriptor = descriptor
        self.delay = delay
        self.error = error
        self.homeRows = homeRows
        self.librariesResult = libraries
        self.searchResults = search
        self.similarResults = similar
        self.favoritesResult = favorites
        self.personResult = personItems
        self.genresResult = genres
        self.byGenreResult = byGenre
        self.itemResult = item
        self.childrenResult = children
        self.adjacentResult = adjacent
        self.itemsByKind = itemsByKind
    }

    /// A fresh Jellyfin-looking descriptor with its own id.
    public static func makeDescriptor(name: String = "fake", kind: ProviderKind = .jellyfin) -> ServerDescriptor {
        ServerDescriptor(
            id: ServerID(),
            kind: kind,
            name: name,
            remoteID: name,
            baseURL: URL(string: "http://\(name).local/")!,
            user: UserProfile(id: "u", name: "Kid")
        )
    }

    /// How many times a method (`"item"`, `"home"`, …) was called.
    public func callCount(_ method: String) -> Int {
        calls.count(method)
    }

    private func answer<T>(_ method: String, _ value: T?) async throws -> T {
        calls.record(method)
        if delay > .zero { try await Task.sleep(for: delay) }
        if let error { throw error }
        guard let value else { throw FlickError.unsupported("test") }
        return value
    }

    public func status() async -> ServerStatus { .unauthorized }
    public func libraries() async throws -> [Library] { try await answer("libraries", librariesResult) }
    public func home() async throws -> [HomeRow] { try await answer("home", homeRows) }

    public func items(_ query: ItemQuery) async throws -> Page<MediaItem> {
        let found = try await answer("items", itemsByKind)
        let all = query.kinds.first.flatMap { found[$0] } ?? []
        return Page(items: Array(all.prefix(query.limit)), start: query.start, total: all.count)
    }

    public func item(_ id: ItemRef) async throws -> MediaItem { try await answer("item", itemResult) }
    public func children(_ id: ItemRef, kind: ItemKind) async throws -> [MediaItem] { try await answer("children", childrenResult) }
    public func search(_ term: String, limit: Int) async throws -> [MediaItem] { try await answer("search", searchResults) }
    public func similar(_ id: ItemRef, limit: Int) async throws -> [MediaItem] { try await answer("similar", similarResults) }
    public func adjacentEpisodes(_ id: ItemRef) async throws -> Adjacent { try await answer("adjacent", adjacentResult) }
    public func setPlayed(_ id: ItemRef, _ played: Bool) async throws { _ = try await answer("setPlayed", ()) }
    public func setFavorite(_ id: ItemRef, _ favorite: Bool) async throws { _ = try await answer("setFavorite", ()) }
    public func favorites(limit: Int) async throws -> [MediaItem] { try await answer("favorites", favoritesResult) }
    public func genres(_ kind: ItemKind) async throws -> [String] { try await answer("genres", genresResult) }
    public func byGenre(_ query: GenreQuery) async throws -> [MediaItem] { try await answer("byGenre", byGenreResult) }
    public func personItems(_ name: String, hint: ItemRef?) async throws -> [MediaItem] { try await answer("personItems", personResult) }

    public func imageURL(_ image: ImageRef, size: ImageSize) throws -> URL {
        throw FlickError.unsupported("test")
    }

    public func authHeaders() -> [String: String] { [:] }
}

private final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]

    func record(_ method: String) {
        lock.lock(); defer { lock.unlock() }
        counts[method, default: 0] += 1
    }

    func count(_ method: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return counts[method, default: 0]
    }
}
