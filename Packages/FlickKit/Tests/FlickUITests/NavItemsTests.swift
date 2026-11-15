import Testing
import Foundation
import FlickCore
import FlickCatalog
@testable import FlickUI

private let serverA = ServerID()
private let serverB = ServerID()

private func descriptor(_ id: ServerID, admin: Bool = false, disabled: Bool = false) -> ServerDescriptor {
    ServerDescriptor(id: id, kind: .jellyfin, name: "Server \(id.description.prefix(4))", remoteID: "r",
                     baseURL: URL(string: "https://example.invalid")!,
                     user: UserProfile(id: "u", name: "U", isAdmin: admin), disabled: disabled)
}

private func libraries(_ kinds: [LibraryKind], on id: ServerID = serverA) -> [ServerLibraries] {
    [ServerLibraries(server: descriptor(id), libraries: kinds.enumerated().map { i, kind in
        Library(id: ItemRef(server: id, key: "lib\(i)"), name: "Lib \(i)", kind: kind)
    })]
}

@Suite struct NavItemsTests {
    @Test func navItemsHideMoviesWithoutAMovieLibrary() {
        let servers = [ServerEntry(server: descriptor(serverA), connected: true)]
        let onlyShows = NavItems.items(libraries: libraries([.shows]), servers: servers)
        #expect(onlyShows.map(\.id) == ["home", "shows", "libraries", "search", "settings"])
        let both = NavItems.items(libraries: libraries([.movies, .shows, .music]), servers: servers)
        #expect(both.map(\.id) == ["home", "movies", "shows", "libraries", "search", "settings"])
        let none = NavItems.items(libraries: [], servers: [])
        #expect(none.map(\.id) == ["home", "libraries", "search", "settings"])
    }

    /// Favourites, Watch Together and Admin have no screen in chantier 1.
    @Test func chantierOneHidesFavouritesWatchAndAdmin() {
        let servers = [ServerEntry(server: descriptor(serverA, admin: true), connected: true)]
        let ids = NavItems.items(libraries: libraries([.movies]), servers: servers).map(\.id)
        #expect(!ids.contains("favorites"))
        #expect(!ids.contains("watch"))
        #expect(!ids.contains("admin"))
    }

    @Test func itemsCarryTheDesktopLabelsAndRoutes() {
        let items = NavItems.items(libraries: libraries([.movies, .shows]), servers: [])
        #expect(items.map(\.label) == ["Home", "Movies", "TV Shows", "Libraries", "Search", "Settings"])
        #expect(items.map(\.route) == [.home, .libraries(kind: .movies), .libraries(kind: .shows), .libraries(kind: nil),
                                       .search, .settings(section: nil)])
    }

    /// Port of `navSection` for the routes that own a section.
    @Test func sectionsFollowTheRoute() {
        let ref = ItemRef(server: serverA, key: "1")
        #expect(NavItems.section(for: .home) == "home")
        #expect(NavItems.section(for: .libraries(kind: .movies)) == "movies")
        #expect(NavItems.section(for: .libraries(kind: .shows)) == "shows")
        #expect(NavItems.section(for: .libraries(kind: .music)) == "libraries")
        #expect(NavItems.section(for: .libraries(kind: nil)) == "libraries")
        #expect(NavItems.section(for: .library(ref)) == "libraries")
        #expect(NavItems.section(for: .search) == "search")
        #expect(NavItems.section(for: .genre(.movie, "Drama")) == "search")
        #expect(NavItems.section(for: .settings(section: nil)) == "settings")
        #expect(NavItems.section(for: .settings(section: "servers")) == "settings")
    }

    @Test func detailKeepsTheSectionItWasOpenedFrom() {
        let ref = ItemRef(server: serverA, key: "1")
        #expect(NavItems.section(for: .item(ref, section: "movies")) == "movies")
        #expect(NavItems.section(for: .item(ref, section: "search")) == "search")
        // Opened directly (no section of origin): Home.
        #expect(NavItems.section(for: .item(ref, section: "")) == "home")
    }

    /// Port of `useSources` (lib/servers.ts): only worth showing with a choice of servers.
    @Test func sourcesNeedTwoConnectedServers() {
        let a = ServerEntry(server: descriptor(serverA), connected: true)
        let b = ServerEntry(server: descriptor(serverB), connected: true)
        let refA = ItemRef(server: serverA, key: "1"), refB = ItemRef(server: serverB, key: "2")
        #expect(ServerSources.resolve([refA], entries: [a]).isEmpty)
        #expect(ServerSources.resolve([refA, refB, refA], entries: [a, b]).map(\.id) == [serverA, serverB])
        let bOff = ServerEntry(server: descriptor(serverB, disabled: true), connected: true)
        #expect(ServerSources.resolve([refA], entries: [a, bOff]).isEmpty)
        let bDown = ServerEntry(server: descriptor(serverB), connected: false)
        #expect(ServerSources.resolve([refA], entries: [a, bDown]).isEmpty)
    }
}
