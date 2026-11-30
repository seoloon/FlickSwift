import Testing
import Foundation
import FlickCore
import FlickStorage
import FlickTestSupport
@testable import FlickUI

@MainActor @Suite struct AppModelTests {
    private func model() throws -> AppModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-appmodel-\(UUID().uuidString)")
        return try AppModel(paths: Paths(root: root), secrets: MemoryBackend())
    }

    /// Settings applied in quick succession reach the caches in order: the last value wins.
    @Test func settingsApplyInOrderSoTheLastValueWins() async throws {
        let app = try model()
        for mib in [64, 128, 256, 512, 32] { app.settings.cache.imageCacheMib = mib }
        await app.settingsSettled()
        #expect(await app.imageCache.maxBytes == 32 << 20)
    }

    /// A slider's steps write the files once, after they pause; a flush (a
    /// profile change, the window leaving the screen, quitting) writes at once.
    @Test func settingsAreSavedOnceChangesPause() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-appmodel-\(UUID().uuidString)")
        let app = try AppModel(paths: Paths(root: root), secrets: MemoryBackend())
        let stored = { try Store(paths: Paths(root: root)).loadSettings() }
        for secs in 5...60 { app.settings.network.timeoutSecs = secs }
        #expect(try stored().network.timeoutSecs == NetworkSettings().timeoutSecs, "not at every step")
        for _ in 0..<60 {
            if try stored().network.timeoutSecs == 60 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(try stored().network.timeoutSecs == 60, "written once the changes pause")

        app.settings.appearance.blur = false
        #expect(try stored().appearance.blur == true)
        app.flushSettings()
        #expect(try stored().appearance.blur == false, "flushed at once")
    }

    // MARK: Item flags (`lib/itemMenu.ts`)

    private static func movie(_ id: ItemRef, user: UserState) -> MediaItem {
        MediaItem(id: id, kind: .movie, title: "Arrival", runtimeMs: 2 * 3_600_000, user: user)
    }

    /// The override is a patch over fresh data, as on the desktop: progress
    /// made since (another device, a later Home load) still shows.
    @Test func anOverrideKeepsTheFreshPositionAndPlayCount() async throws {
        let app = try model()
        let provider = FakeProvider()
        await app.catalog.add(provider)
        let id = ItemRef(server: provider.descriptor.id, key: "1")
        await app.toggle(.favorite, of: Self.movie(id, user: UserState(playCount: 1, positionMs: 60_000)))

        let fresh = Self.movie(id, user: UserState(playCount: 2, positionMs: 900_000, lastPlayed: Date(timeIntervalSince1970: 9)))
        let shown = app.overridden(fresh)
        #expect(shown.user.favorite == true)
        #expect(shown.user.positionMs == 900_000, "favourite never touches the resume point")
        #expect(shown.user.playCount == 2)
        #expect(shown.user.lastPlayed == Date(timeIntervalSince1970: 9))

        await app.toggle(.played, of: fresh)
        let later = app.overridden(Self.movie(id, user: UserState(playCount: 3, positionMs: 400_000)))
        #expect(later.user.played == true)
        #expect(later.user.positionMs == 0, "watched clears the resume point, as on the desktop")
        #expect(later.user.playCount == 3)
        #expect(later.user.favorite == true, "the earlier favourite stays")
    }

    /// A playback starts at T0 and its Stop report is answered at T2. A copy
    /// read at T1, between the two, already carries `lastPlayed >= T0` but not
    /// the Stop: only a copy read after T2 replaces the playback's values.
    @Test func aCopyReadBeforeTheStopAnswerIsNotFresh() async throws {
        let app = try model()
        let id = ItemRef(server: ServerID(), key: "1")
        let t0 = Date()
        app.commitPlayback(FlagOverride(positionMs: 600_000), of: id, since: t0)
        func copy(readAt: Date?) -> MediaItem {
            var item = Self.movie(id, user: UserState(positionMs: 100_000, lastPlayed: t0.addingTimeInterval(1)))
            item.readAt = readAt
            return item
        }
        let t1 = t0
        #expect(app.overridden(copy(readAt: t1)).user.positionMs == 600_000, "before the answer")

        app.playbackReported(id, generation: app.playbackPatches[id]!.generation)
        let t2 = app.playbackPatches[id]!.answeredAt!
        #expect(app.overridden(copy(readAt: t1)).user.positionMs == 600_000, "read mid-playback is still stale after the answer")
        #expect(app.overridden(copy(readAt: nil)).user.positionMs == 600_000, "an unstamped copy is never fresh")
        #expect(app.overridden(copy(readAt: t2.addingTimeInterval(1))).user.positionMs == 100_000, "read after the answer wins")
    }

    /// Home stays alive under a title's page: a toggle must make it read again.
    @Test func aToggleMakesHomeReload() async throws {
        let app = try model()
        let provider = FakeProvider()
        await app.catalog.add(provider)
        let item = Self.movie(ItemRef(server: provider.descriptor.id, key: "1"), user: UserState())
        let before = app.homeKey
        await app.toggle(.played, of: item)
        #expect(app.homeKey != before)

        let after = app.homeKey
        provider.error = .network("down")
        await app.toggle(.favorite, of: item)
        #expect(app.homeKey == after, "a refused toggle changes nothing")
        #expect(app.overridden(item).user.favorite == false)
    }

    // MARK: Launch

    /// Home, Libraries and Search wait for the stored servers to be
    /// connected: before that the catalogue is empty, and its answer would
    /// read as "Nothing here yet".
    @Test func screensWaitForTheStoredServersBeforeLoading() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-appmodel-\(UUID().uuidString)")
        let server = FakeProvider.makeDescriptor(name: "Seoflix")
        try Store(paths: Paths(root: root)).saveServers([server])
        let secrets = MemoryBackend()
        try Secrets.storeToken("t", for: server.id, in: secrets)
        let row = HomeRow(kind: .continueWatching, title: "Continue Watching",
                          items: [MediaItem(id: ItemRef(server: server.id, key: "1"), kind: .movie, title: "Arrival")])
        let app = try AppModel(paths: Paths(root: root), secrets: secrets,
                               makeProvider: { d, _, _ in FakeProvider(descriptor: d, homeRows: [row]) })

        #expect(app.registry.entries.count == 1, "the stored server is listed at once")
        #expect(!app.ready)
        let early = await app.catalog.home()
        #expect(early.data.isEmpty && early.issues.isEmpty, "what a screen loading now would get")
        let before = (home: app.homeKey, libraries: app.librariesKey)

        await app.start()
        #expect(app.ready)
        #expect(app.homeKey != before.home && app.librariesKey != before.libraries, "the screens load once ready")
        let home = HomeModel(catalog: app.catalog)
        await home.load()
        #expect(home.rows.map(\.title) == ["Continue Watching"])
    }
}
