import Testing
import Foundation
import FlickCore
import FlickCatalog
import FlickStorage
import FlickServer
import FlickTestSupport
@testable import FlickUI

@MainActor @Suite struct DetailModelTests {
    private struct Fixture {
        var model: DetailModel
        var provider: FakeProvider
        var catalog: Catalog
        var committed: Box
    }

    /// What the model reported as saved, for the app to show everywhere.
    @MainActor final class Box { var states: [FlagOverride] = [] }

    private func fixture(item: (ItemRef) -> MediaItem, servers: [ServerDescriptor] = [], children: [MediaItem]? = nil,
                         similar: [MediaItem]? = nil, descriptor: ServerDescriptor = FakeProvider.makeDescriptor(name: "home")) async throws -> Fixture {
        let id = ItemRef(server: descriptor.id, key: "42")
        let provider = FakeProvider(descriptor: descriptor, similar: similar, item: item(id), children: children)
        let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        await catalog.add(provider)
        let box = Box()
        let model = DetailModel(id: id, catalog: catalog, servers: { servers.isEmpty ? [descriptor] : servers },
                                commit: { _, patch in box.states.append(patch) })
        return Fixture(model: model, provider: provider, catalog: catalog, committed: box)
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
        #expect(f.committed.states == [FlagOverride(favorite: true), FlagOverride(played: true, positionMs: 0)],
                "only what each toggle changed is reported")
    }

    /// A newer copy read while a toggle is on its way is what a refusal goes back to.
    @Test func aRefusedToggleGoesBackToTheLatestCopyNotTheOneAtToggleTime() async throws {
        let f = try await fixture { Self.movie($0, position: 600_000) }
        await f.model.load()
        // Long enough for the reload below to happen while the toggle is on its way, even on a busy machine.
        f.provider.configure { $0.delay = .seconds(1); $0.error = .network("down") }
        let toggle = Task { await f.model.togglePlayed() }
        while f.provider.callCount("setPlayed") == 0 { await Task.yield() }
        // Meanwhile the title was watched further on another device, and the page reloads.
        f.provider.configure {
            $0.delay = .zero
            $0.error = nil
            $0.item = Self.movie(f.model.id, position: 700_000)
        }
        await f.catalog.invalidateItem(f.model.id)
        await f.model.load()
        #expect(f.model.item?.user.played == true, "the toggle on its way keeps its optimistic value")
        await toggle.value
        #expect(f.model.item?.user.played == false)
        #expect(f.model.item?.user.positionMs == 700_000, "back to the newer copy, not the one at toggle time")
        #expect(f.committed.states.isEmpty)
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
        #expect(f.committed.states == [FlagOverride(played: true, positionMs: 0)], "the favourite was never confirmed")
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

    /// Task 20: once a player over the page is left, the page loads again
    /// (`DetailView.Reload`), and the open season's episodes are read again
    /// with it: the one just watched shows its new progress. (The fake
    /// answers every `children` read with the same list.)
    @Test func aReloadReadsTheOpenSeasonsEpisodesAgain() async throws {
        let server = FakeProvider.makeDescriptor(name: "home")
        func season(position: Int) -> MediaItem {
            MediaItem(id: ItemRef(server: server.id, key: "s1"), kind: .season, title: "Season 1", user: UserState(positionMs: position, unplayedCount: 3))
        }
        let f = try await fixture(item: { MediaItem(id: $0, kind: .series, title: "Severance") }, children: [season(position: 0)], descriptor: server)
        await f.model.load()
        let open = try #require(f.model.currentSeason)
        #expect(f.model.episodes(season: open)?.first?.user.positionMs == 0)

        f.provider.configure { $0.children = [season(position: 600_000)] }
        await f.model.load()
        #expect(f.model.episodes(season: open)?.first?.user.positionMs == 600_000, "read again, not kept from the first load")
    }

    /// The episodes row reads `episodes(season:)` and `episodesFailed(season:)`:
    /// their arrival must redraw it, else it spins forever (all platforms, Jellyfin).
    @Test func episodesArrivingOrFailingRedrawTheRow() async throws {
        let server = FakeProvider.makeDescriptor(name: "home")
        let s1 = MediaItem(id: ItemRef(server: server.id, key: "s1"), kind: .season, title: "Season 1", user: UserState(unplayedCount: 3))
        let f = try await fixture(item: { MediaItem(id: $0, kind: .series, title: "Severance") }, children: [s1], descriptor: server)
        await f.model.load()
        let open = try #require(f.model.currentSeason)
        let model = f.model

        /// Whether `change` is seen by a view that read the row's two answers.
        func observed(_ change: () async -> Void) async -> Bool {
            let told = Box()
            withObservationTracking {
                _ = model.episodes(season: open)
                _ = model.episodesFailed(season: open)
            } onChange: { MainActor.assumeIsolated { told.states.append(FlagOverride()) } }
            await change()
            return !told.states.isEmpty
        }

        #expect(await observed { await model.loadEpisodes(force: true) }, "episodes arriving redraw the row")
        f.provider.error = .network("down")
        #expect(await observed { await model.loadEpisodes(force: true) }, "a failure redraws the row (Try again)")
        #expect(model.episodesFailed(season: open))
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

    // MARK: Watch together and downloads (`Detail.tsx`)

    private func room(host: Bool) -> RoomState {
        var room = RoomState(roomID: "R", shareCode: "R-1", you: "me")
        room.hostID = host ? "me" : "alice"
        return room
    }

    @Test func watchTogetherFollowsTheRoomAndTheKindOfTitle() {
        let movie = MediaItem(id: ItemRef(server: ServerID(), key: "m"), kind: .movie, title: "M")
        let series = MediaItem(id: movie.id, kind: .series, title: "S")
        #expect(DetailView.watchButton(item: movie, room: nil, available: true) == .together)
        #expect(DetailView.watchButton(item: movie, room: nil, available: false) == nil, "not available")
        #expect(DetailView.watchButton(item: series, room: nil, available: true) == nil, "movies and episodes only")
        #expect(DetailView.watchButton(item: movie, room: room(host: true), available: true) == .inRoom)
        #expect(DetailView.watchButton(item: movie, room: room(host: false), available: true) == nil, "a guest does not pick")
        #if !os(tvOS)
        let download = MediaItem(id: ItemRef(server: LocalLibrary.serverID, key: "x"), kind: .movie, title: "L")
        #expect(DetailView.watchButton(item: download, room: nil, available: true) == nil, "a download is not shared")
        #expect(DetailView.watchButton(item: download, room: room(host: true), available: true) == nil)
        #endif
        #expect(DetailView.guestMustWait(room: room(host: false)))
        #expect(!DetailView.guestMustWait(room: room(host: true)) && !DetailView.guestMustWait(room: nil))
    }

    #if !os(tvOS)
    @Test func downloadButtonFollowsTheDownloadState() {
        let ref = ItemRef(server: ServerID(), key: "m")
        let movie = MediaItem(id: ref, kind: .movie, title: "M")
        func download(_ state: DownloadState, offset: UInt64 = 0, _ edit: (inout DownloadItem) -> Void = { _ in }) -> DownloadItem {
            var d = DownloadItem(NewDownload(backend: .jellyfin, itemID: "m", itemRef: ref.description, title: "M", kind: .movie), nowMs: 0)
            d.state = state
            d.offset = offset
            d.size = 1000
            edit(&d)
            return d
        }
        func button(_ item: MediaItem = movie, configured: Bool = true, forbidden: Bool = false, _ d: DownloadItem? = nil) -> DetailView.DownloadButton {
            DetailView.downloadButton(item: item, configured: configured, forbidden: forbidden, download: d)
        }
        #expect(button() == .idle)
        #expect(button(configured: false) == .hidden, "no Flick Server link")
        #expect(button(forbidden: true) == .hidden, "this account may not download")
        #expect(button(MediaItem(id: ItemRef(server: LocalLibrary.serverID, key: "x"), kind: .movie, title: "L")) == .hidden, "already a download")
        #expect(button(MediaItem(id: ref, kind: .collection, title: "C")) == .hidden)
        #expect(button(MediaItem(id: ref, kind: .series, title: "S")) == .idle)
        #expect(button(movie, download(.active, offset: 420)) == .progress("Downloading · 42 %"))
        #expect(button(movie, download(.queued)) == .progress("Downloading · 0 %"))
        #expect(button(movie, download(.paused, offset: 420)) == .progress("Paused"))
        #expect(button(movie, download(.done)) == .done)
        #expect(button(movie, download(.done) { $0.missing = true }) == .idle, "the file is gone: download again")
    }
    #endif
}
