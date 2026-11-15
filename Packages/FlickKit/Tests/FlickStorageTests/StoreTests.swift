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

    /// A file that cannot be read now (permissions, data protection before
    /// the first unlock) is not damaged: defaults for now, the file untouched.
    @Test func anUnreadableFileIsLeftInPlace() throws {
        let dir = makeTempDir()
        let store = try Store(paths: Paths(root: dir))
        var saved = Settings()
        saved.audio.passthrough = true
        try store.saveSettings(saved)
        let file = dir.appendingPathComponent("settings.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        #expect(store.loadSettings() == Settings())
        let aside = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains(".corrupt-") }
        #expect(aside.isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        #expect(store.loadSettings().audio.passthrough, "the file is still there, as it was")
    }

    /// Restoring a backup on another device must not clone the installation
    /// identity (Jellyfin would sign the other device out).
    @Test func theIdentityIsLeftOutOfBackups() throws {
        let dir = makeTempDir()
        _ = try Store(paths: Paths(root: dir)).identity()
        let values = try dir.appendingPathComponent("identity.json").resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    /// The caches (regenerable, purgeable) live apart from the documents.
    @Test func cachesLiveApartFromTheDocuments() {
        let documents = URL(fileURLWithPath: "/tmp/support/Flick")
        let caches = URL(fileURLWithPath: "/tmp/caches/Flick")
        let paths = Paths(documents: .folder(documents), caches: caches)
        #expect(paths.cacheDatabase.path == "/tmp/caches/Flick/cache.sqlite")
        #expect(paths.images.path == "/tmp/caches/Flick/images")
        #expect(paths.documentsLocation == "/tmp/support/Flick")
    }

    /// The caches that sat with the documents are dropped; the documents stay.
    @Test func legacyCachesBesideTheDocumentsAreRemoved() throws {
        let documents = makeTempDir()
        for name in ["cache.sqlite", "settings.json"] { try Data("x".utf8).write(to: documents.appendingPathComponent(name)) }
        try FileManager.default.createDirectory(at: documents.appendingPathComponent("images"), withIntermediateDirectories: true)
        Paths(root: documents).removeLegacyCaches()
        #expect(FileManager.default.fileExists(atPath: documents.appendingPathComponent("cache.sqlite").path), "one folder for all: nothing is legacy")
        Paths(documents: .folder(documents), caches: makeTempDir()).removeLegacyCaches()
        let left = try FileManager.default.contentsOfDirectory(atPath: documents.path)
        #expect(left == ["settings.json"])
    }

    /// tvOS keeps no app files for sure: the documents live in UserDefaults,
    /// behind the same API.
    @Test func documentsCanLiveInUserDefaults() throws {
        let suite = "flick-tests-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let paths = Paths(documents: .userDefaults(suite: suite), caches: makeTempDir())
        let store = try Store(paths: paths)
        var s = store.loadSettings()
        s.audio.passthrough = true
        try store.saveSettings(s)
        let d = ServerDescriptor(id: ServerID(), kind: .jellyfin, name: "Home", remoteID: "r", baseURL: URL(string: "https://x.test")!, user: UserProfile(id: "u", name: "Léa"))
        try store.saveServers([d])
        let identity = try store.identity()

        let again = try Store(paths: paths)
        #expect(again.loadSettings().audio.passthrough)
        #expect(again.loadServers() == [d])
        #expect(try again.identity() == identity)

        // A damaged value: defaults, the value kept aside once.
        UserDefaults(suiteName: suite)?.set(Data("{broken".utf8), forKey: "Flick/settings.json")
        #expect(again.loadSettings() == Settings())
        #expect(UserDefaults(suiteName: suite)?.data(forKey: "Flick/settings.json") == nil)
        #expect(UserDefaults(suiteName: suite)?.data(forKey: "Flick/settings.json.corrupt") == Data("{broken".utf8))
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
