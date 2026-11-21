import Testing
import Foundation
import FlickCore
import FlickCatalog
@testable import FlickUI

private let server = ServerID()

private func item(_ id: String, _ kind: ItemKind) -> MediaItem {
    MediaItem(id: ItemRef(server: server, key: id), kind: kind, title: id)
}

private func entry(connected: Bool = true, disabled: Bool = false) -> ServerEntry {
    ServerEntry(server: ServerDescriptor(id: ServerID(), kind: .jellyfin, name: "S", remoteID: "r",
                                         baseURL: URL(string: "https://example.invalid")!,
                                         user: UserProfile(id: "u", name: "U"), disabled: disabled),
                connected: connected)
}

/// Port of `lib/favorites.test.ts`.
@Suite struct FavoritesTests {
    @Test func groupsByKindInAFixedOrderAndSkipsEmptyShelves() {
        let shelves = favoriteShelves([item("e1", .episode), item("m1", .movie), item("m2", .movie), item("v1", .musicVideo)])
        #expect(shelves.map(\.title) == ["Movies", "Episodes", "Other"])
        #expect(shelves.map { $0.items.map(\.id.key) } == [["m1", "m2"], ["e1"], ["v1"]])
        #expect(shelves.first { $0.title == "Episodes" }?.shape == .thumb)
    }

    @Test func isEmptyWithoutFavourites() {
        #expect(favoriteShelves([]).isEmpty)
    }

    @Test func seriesAndCollectionsHaveTheirOwnShelves() {
        let shelves = favoriteShelves([item("c", .collection), item("s", .series)])
        #expect(shelves.map(\.title) == ["TV Shows", "Collections"])
    }

    /// `navItems.ts`: Favourites shows with a connected server that is not turned off.
    @Test func favouritesEntryShowsWithAConnectedServer() {
        func ids(_ servers: [ServerEntry]) -> [String] { NavItems.items(libraries: [], servers: servers).map(\.id) }
        #expect(ids([entry()]).contains("favorites"))
        #expect(!ids([]).contains("favorites"))
        #expect(!ids([entry(connected: false)]).contains("favorites"))
        #expect(!ids([entry(disabled: true)]).contains("favorites"))
        let found = NavItems.items(libraries: [], servers: [entry()]).first { $0.id == "favorites" }
        #expect(found?.route == .favorites)
        #expect(found?.label == "Favourites")
        #expect(NavItems.section(for: .favorites) == "favorites")
    }

    /// A heart toggled elsewhere: the list follows the local override.
    @Test func anUnfavouritedTitleLeavesTheList() {
        var kept = item("k", .movie), gone = item("g", .movie)
        kept.user.favorite = true
        gone.user.favorite = true
        let overridden: (MediaItem) -> MediaItem = { listed in
            var copy = listed
            if listed.id == gone.id { copy.user.favorite = false }
            return copy
        }
        #expect(visibleFavorites([kept, gone], overridden: overridden).map(\.id) == [kept.id])
    }
}
