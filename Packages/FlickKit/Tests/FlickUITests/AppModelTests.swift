import Testing
import Foundation
import FlickStorage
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
}
