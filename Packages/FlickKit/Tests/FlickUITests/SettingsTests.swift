import Testing
import Foundation
import FlickStorage
@testable import FlickUI

@MainActor @Suite struct SettingsTests {
    private func paths() -> Paths {
        Paths(root: FileManager.default.temporaryDirectory.appendingPathComponent("flick-settings-\(UUID().uuidString)"))
    }

    @Test func changingASettingPersistsIt() throws {
        let paths = paths()
        let app = try AppModel(paths: paths, secrets: MemoryBackend())
        app.settings.appearance.blur = false
        app.settings.notifications.serverOffline = false
        let reloaded = try Store(paths: paths).loadSettings()
        #expect(reloaded.appearance.blur == false)
        #expect(reloaded.notifications.serverOffline == false)
        // A new model over the same files starts from what was saved.
        #expect(try AppModel(paths: paths, secrets: MemoryBackend()).settings.appearance.blur == false)
    }

    /// Only the foundation sections show; the later chantiers' sections are absent.
    @Test func laterChantiersSectionsAreAbsent() {
        let ids = SettingsSection.allCases.map(\.rawValue)
        #expect(ids == ["appearance", "servers", "network", "privacy", "advanced"])
        for later in ["playback", "audio", "video", "subtitles", "metadata", "flickserver", "profiles", "controls", "updates"] {
            #expect(SettingsSection(param: later) == nil)
        }
    }

    @Test func movedSectionsLandOnTheirNewHome() {
        #expect(SettingsSection(param: "cache") == .network)
        #expect(SettingsSection(param: "notifications") == .privacy)
        #expect(SettingsSection(param: "performance") == .appearance)
        #expect(SettingsSection(param: "servers") == .servers)
        #expect(SettingsSection(param: nil) == nil)
    }

    @Test func clearingTheArtworkCacheReportsWhatItFreed() async throws {
        let app = try AppModel(paths: paths(), secrets: MemoryBackend())
        try await app.imageCache.put("k", data: Data(count: 4096))
        let freed = await app.clearArtworkCache()
        #expect(freed == 4096)
        #expect(await app.imageCache.sizeBytes() == 0)
    }

    @Test func changingNetworkSettingsReachesTheRegistry() async throws {
        let app = try AppModel(paths: paths(), secrets: MemoryBackend())
        app.settings.network.timeoutSecs = 33
        app.settings.network.concurrentRequests = 3
        await app.settingsApplied?.value
        #expect(app.registry.httpConfiguration.timeoutIntervalForRequest == 33)
        #expect(app.registry.httpConfiguration.httpMaximumConnectionsPerHost == 3)
    }
}
