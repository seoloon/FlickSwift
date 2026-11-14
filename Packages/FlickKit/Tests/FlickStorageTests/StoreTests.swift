import Foundation
import Testing
import FlickCore
@testable import FlickStorage

func makeTempDir() -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flick-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Suite struct StoreTests {
    @Test func settingsRoundtripAndStableIdentity() throws {
        let dir = makeTempDir()
        let store = try Store(paths: Paths(root: dir.appendingPathComponent("cfg")))
        var s = store.loadSettings()
        s.audio.passthrough = true
        try store.saveSettings(s)
        #expect(store.loadSettings().audio.passthrough)
        let a = try store.identity()
        let b = try store.identity()
        #expect(a.deviceId == b.deviceId)
        // A second Store over the same folder sees the same identity.
        let again = try Store(paths: Paths(root: dir.appendingPathComponent("cfg")))
        #expect(try again.identity().deviceId == a.deviceId)
    }

    @Test func identityIsRegeneratedOnlyWhenMissing() throws {
        let dir = makeTempDir()
        let store = try Store(paths: Paths(root: dir))
        let a = try store.identity()
        #expect(try store.identity() == a)
        // Unreadable (a folder where the file should be): an error, file untouched.
        let file = dir.appendingPathComponent("identity.json")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(throws: FlickError.self) { try store.identity() }
        #expect(FileManager.default.fileExists(atPath: file.path))
        // Missing: regenerated.
        try FileManager.default.removeItem(at: file)
        #expect(try store.identity().deviceId != a.deviceId)
    }

    @Test func corruptIdentityIsKeptAside() throws {
        let dir = makeTempDir()
        let store = try Store(paths: Paths(root: dir))
        try Data("{broken".utf8).write(to: dir.appendingPathComponent("identity.json"))
        let fresh = try store.identity()
        #expect(!fresh.deviceId.isEmpty)
        let kept = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("identity.json.corrupt-") }
        #expect(kept.count == 1)
        #expect(try store.identity() == fresh)
    }

    @Test func corruptSettingsFallBackToDefaults() throws {
        let dir = makeTempDir()
        let store = try Store(paths: Paths(root: dir))
        try Data("{not json".utf8).write(to: dir.appendingPathComponent("settings.json"))
        #expect(store.loadSettings() == Settings())
        let kept = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("settings.json.corrupt-") }
        #expect(kept.count == 1)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("settings.json").path))
    }

    @Test func corruptServersFileIsKeptAsideAndListIsEmpty() throws {
        let dir = makeTempDir()
        let store = try Store(paths: Paths(root: dir))
        try Data("[ nope".utf8).write(to: dir.appendingPathComponent("servers.json"))
        #expect(store.loadServers().isEmpty)
        let kept = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("servers.json.corrupt-") }
        #expect(kept.count == 1)
    }

    @Test func serversRoundtripWithDates() throws {
        let store = try Store(paths: Paths(root: makeTempDir()))
        let d = ServerDescriptor(id: ServerID(), kind: .jellyfin, name: "Home", remoteID: "r", baseURL: URL(string: "https://x.test")!, user: UserProfile(id: "u", name: "Léa"))
        try store.saveServers([d])
        #expect(store.loadServers() == [d])
    }

    @Test func jsonDatesAcceptFractionalAndPlainISO8601() throws {
        struct Box: Codable, Equatable { var at: Date }
        let plain = try JSONStore.decoder.decode(Box.self, from: Data(#"{"at":"2026-01-02T03:04:05Z"}"#.utf8))
        let frac = try JSONStore.decoder.decode(Box.self, from: Data(#"{"at":"2026-01-02T03:04:05.250Z"}"#.utf8))
        #expect(frac.at.timeIntervalSince(plain.at) == 0.25)
        let round = try JSONStore.decoder.decode(Box.self, from: JSONStore.encoder.encode(frac))
        #expect(round == frac)
    }
}
