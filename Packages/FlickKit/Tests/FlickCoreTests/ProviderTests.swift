import Foundation
import Synchronization
import Testing
@testable import FlickCore

/// A provider that only answers `items`, to exercise the protocol's defaults.
private final class ItemsOnlyProvider: MediaProvider {
    let kind = ProviderKind.jellyfin
    let descriptor = ServerDescriptor(
        id: ServerID(),
        kind: .jellyfin,
        name: "Den",
        remoteID: "abc",
        baseURL: URL(string: "https://den.example/")!,
        alternateURLs: [],
        version: nil,
        user: UserProfile(id: "u", name: "Me", avatar: nil, isAdmin: false)
    )
    let lastQuery = Mutex<ItemQuery?>(nil)

    func status() async -> ServerStatus { .unauthorized }
    func libraries() async throws -> [Library] { [] }
    func home() async throws -> [HomeRow] { [] }
    func items(_ query: ItemQuery) async throws -> Page<MediaItem> {
        lastQuery.withLock { $0 = query }
        return Page(items: [MediaItem(id: ItemRef(server: descriptor.id, key: "1"), kind: .movie, title: "Heat")], start: 0, total: 1)
    }
    func item(_ id: ItemRef) async throws -> MediaItem { throw FlickError.notFound(id.description) }
    func children(_ id: ItemRef, kind: ItemKind) async throws -> [MediaItem] { [] }
    func search(_ term: String, limit: Int) async throws -> [MediaItem] { [] }
    func similar(_ id: ItemRef, limit: Int) async throws -> [MediaItem] { [] }
    func adjacentEpisodes(_ id: ItemRef) async throws -> Adjacent { Adjacent() }
    func setPlayed(_ id: ItemRef, _ played: Bool) async throws {}
    func setFavorite(_ id: ItemRef, _ favorite: Bool) async throws {}
    func imageURL(_ image: ImageRef, size: ImageSize) throws -> URL { descriptor.baseURL }
    func authHeaders() -> [String: String] { [:] }
}

@Test func favoritesDefaultToTheFavoritesFilterOfItems() async throws {
    let provider = ItemsOnlyProvider()
    let favorites = try await provider.favorites(limit: 12)
    #expect(favorites.map(\.title) == ["Heat"])
    let query = try #require(provider.lastQuery.withLock { $0 })
    #expect(query.parent == nil)
    #expect(query.kinds == [.movie, .series, .episode, .collection])
    #expect(query.filter == ItemFilter(favoritesOnly: true))
    #expect(query.sort == .dateAdded && query.order == .descending)
    #expect(query.start == 0 && query.limit == 12)
}

@Test func unbackedFeaturesReportUnsupported() async {
    let provider = ItemsOnlyProvider()
    await #expect(throws: FlickError.unsupported("genres")) { try await provider.genres(.movie) }
    await #expect(throws: FlickError.unsupported("browsing by genre")) {
        try await provider.byGenre(GenreQuery(kind: .movie, genre: "Drama", limit: 10))
    }
    await #expect(throws: FlickError.unsupported("person search")) { try await provider.personItems("Al Pacino", hint: nil) }
}
