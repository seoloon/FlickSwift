import Testing
import Foundation
import FlickCore
import FlickCatalog
import FlickStorage
import FlickTestSupport
@testable import FlickUI

@MainActor @Suite struct DetailModelTests {
    private struct Fixture {
        var model: DetailModel
        var provider: FakeProvider
        var committed: Box
    }

    /// What the model reported as saved, for the app to show everywhere.
    @MainActor final class Box { var states: [UserState] = [] }

    private func fixture(item: (ItemRef) -> MediaItem, servers: [ServerDescriptor] = [], children: [MediaItem]? = nil,
                         similar: [MediaItem]? = nil, descriptor: ServerDescriptor = FakeProvider.makeDescriptor(name: "home")) async throws -> Fixture {
        let id = ItemRef(server: descriptor.id, key: "42")
        let provider = FakeProvider(descriptor: descriptor, similar: similar, item: item(id), children: children)
        let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        await catalog.add(provider)
        let box = Box()
        let model = DetailModel(id: id, catalog: catalog, servers: { servers.isEmpty ? [descriptor] : servers },
                                commit: { _, user in box.states.append(user) })
        return Fixture(model: model, provider: provider, committed: box)
    }

    private static func movie(_ id: ItemRef, position: Int = 0, alternates: [ItemRef] = []) -> MediaItem {
        MediaItem(id: id, kind: .movie, title: "Arrival", runtimeMs: 2 * 3_600_000, user: UserState(positionMs: position), alternates: alternates)
    }

    @Test func alsoOnListsTheOtherServersOfAMergedTitle() async throws {
        let home = FakeProvider.makeDescriptor(name: "Seoflix")
        let living = FakeProvider.makeDescriptor(name: "Livingroom", kind: .plex)
        let off = FakeProvider.makeDescriptor(name: "Elsewhere")
        let f = try await fixture(item: { Self.movie($0, alternates: [ItemRef(server: living.id, key: "9"), ItemRef(server: living.id, key: "10"),
                                                                     ItemRef(server: off.id, key: "3"), ItemRef(server: home.id, key: "42")]) },
                                  servers: [home, living], descriptor: home)
        await f.model.load()
        #expect(f.model.alsoOn.map(\.name) == ["Livingroom"], "the own server, a repeat and a server that is not connected are left out")
        #expect(f.model.sources.map(\.name) == ["Seoflix", "Livingroom"], "the item's own server comes first")
    }

    @Test func aSingleServerShowsNoSource() async throws {
        let f = try await fixture { Self.movie($0) }
        await f.model.load()
        #expect(f.model.sources.isEmpty)
        #expect(f.model.alsoOn.isEmpty)
    }

    @Test func favoriteToggleRollsBackOnError() async throws {
        let f = try await fixture { Self.movie($0) }
        await f.model.load()
        #expect(f.model.item?.user.favorite == false)

        f.provider.error = .network("down")
        await f.model.toggleFavorite()
        #expect(f.model.item?.user.favorite == false, "the optimistic change is undone")
        #expect(f.model.notice != nil)
        #expect(f.committed.states.isEmpty)
    }

    @Test func playedToggleRollsBackOnErrorAndKeepsThePosition() async throws {
        let f = try await fixture { Self.movie($0, position: 600_000) }
        await f.model.load()
        f.provider.error = .network("down")
        await f.model.togglePlayed()
        #expect(f.model.item?.user.played == false)
        #expect(f.model.item?.user.positionMs == 600_000)
        #expect(f.model.notice != nil)
    }

    @Test func togglesApplyAtOnceAndAreCommitted() async throws {
        let f = try await fixture { Self.movie($0, position: 600_000) }
        await f.model.load()
        await f.model.toggleFavorite()
        await f.model.togglePlayed()
        #expect(f.model.item?.user.favorite == true)
        #expect(f.model.item?.user.played == true)
        #expect(f.model.item?.user.positionMs == 0, "watched clears the resume point")
        #expect(f.model.notice == nil)
        #expect(f.provider.callCount("setFavorite") == 1)
        #expect(f.provider.callCount("setPlayed") == 1)
        #expect(f.committed.states.last?.played == true)
    }

    @Test func laterToggleIsVisibleImmediatelyAfterAnEarlierCommit() async throws {
        let f = try await fixture { Self.movie($0) }
        await f.model.load()
        await f.model.toggleFavorite()
        #expect(f.committed.states.last?.favorite == true)
        f.provider.delay = .milliseconds(200)
        let task = Task { await f.model.togglePlayed() }
        while f.provider.callCount("setPlayed") == 0 { await Task.yield() }
        #expect(f.model.item?.user.played == true, "shown before the server answers")
        f.provider.delay = .zero
        await task.value
    }

    @Test func concurrentTogglesNeverPersistAnUnconfirmedFlag() async throws {
        let f = try await fixture { Self.movie($0) }
        await f.model.load()
        f.provider.delay = .milliseconds(150)
        let played = Task { await f.model.togglePlayed() }
        while f.provider.callCount("setPlayed") == 0 { await Task.yield() }
        f.provider.error = .network("down")
        let favorite = Task { await f.model.toggleFavorite() }
        await played.value
        await favorite.value
        #expect(f.committed.states.count == 1)
        #expect(f.committed.states.last?.played == true)
        #expect(f.committed.states.last?.favorite == false, "the favourite was never confirmed")
        #expect(f.model.item?.user.favorite == false)
        #expect(f.model.item?.user.played == true)
    }

    @Test func aSeriesOpensOnTheSeasonOfItsNextUnwatchedEpisode() async throws {
        let server = FakeProvider.makeDescriptor(name: "home")
        func season(_ n: Int, unplayed: Int) -> MediaItem {
            MediaItem(id: ItemRef(server: server.id, key: "s\(n)"), kind: .season, title: "Season \(n)", user: UserState(unplayedCount: unplayed))
        }
        let f = try await fixture(item: { MediaItem(id: $0, kind: .series, title: "Severance") },
                                  children: [season(1, unplayed: 0), season(2, unplayed: 3), season(3, unplayed: 9)], descriptor: server)
        await f.model.load()
        #expect(f.model.seasons.map(\.title) == ["Season 1", "Season 2", "Season 3"])
        #expect(f.model.currentSeason?.key == "s2")
        #expect(f.model.episodes(season: ItemRef(server: server.id, key: "s2")) != nil, "its episodes are loaded")
        #expect(f.model.episodes(season: ItemRef(server: server.id, key: "s3")) == nil)
    }

    @Test func similarTitlesFailingDoesNotBreakThePage() async throws {
        // The provider has no `similar`: the page still shows.
        let f = try await fixture { Self.movie($0) }
        await f.model.load()
        #expect(f.model.item?.title == "Arrival")
        #expect(f.model.similar.isEmpty)
        #expect(f.model.loadError == nil)
    }

    @Test func aTitleThatCannotBeReadIsAnError() async throws {
        let f = try await fixture { Self.movie($0) }
        f.provider.error = .network("down")
        await f.model.load()
        #expect(f.model.item == nil)
        #expect(f.model.loadError != nil)
    }
}
