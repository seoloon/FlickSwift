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
        await app.settingsApplied?.value
        #expect(await app.imageCache.maxBytes == 32 << 20)
    }

    @Test func settingsAreSavedOnEveryChange() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-appmodel-\(UUID().uuidString)")
        let app = try AppModel(paths: Paths(root: root), secrets: MemoryBackend())
        app.settings.appearance.blur = false
        #expect(try Store(paths: Paths(root: root)).loadSettings().appearance.blur == false)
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
}
