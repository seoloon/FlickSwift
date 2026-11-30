import Testing
import Foundation
import FlickCore
import FlickStorage
import FlickCatalog
import FlickTestSupport
@testable import FlickUI

/// An app over a temporary folder whose stored servers answer with fake
/// providers (one per connection, kept across restores), and its
/// `profiles.json` at launch.
@MainActor
private struct Rig {
    let root: URL
    let app: AppModel
    let providers: [ServerID: FakeProvider]

    init(servers: [ServerDescriptor], config: ProfilesConfig, shared: Settings = Settings()) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-profileflow-\(UUID().uuidString)")
        let store = try Store(paths: Paths(root: root))
        try store.saveServers(servers)
        try store.saveProfiles(config)
        try store.saveSettings(shared)
        let secrets = MemoryBackend()
        for d in servers { try Secrets.storeToken("token-\(d.name)", for: d.id, in: secrets) }
        let providers = Dictionary(uniqueKeysWithValues: servers.map { d in
            (d.id, FakeProvider(descriptor: d, libraries: [Library(id: ItemRef(server: d.id, key: "lib"), name: "Movies on \(d.name)", kind: .movies)]))
        })
        self.providers = providers
        app = try AppModel(paths: Paths(root: root), secrets: secrets,
                           makeProvider: { d, _, _ in providers[d.id] ?? FakeProvider(descriptor: d) })
    }

    var store: Store { get throws { try Store(paths: Paths(root: root)) } }

    var loaded: Set<ServerID> {
        get async { Set(await app.catalog.providers.map(\.descriptor.id)) }
    }

    var libraryServers: Set<ServerID> { Set(app.libraries.map(\.server.id)) }
}

private func server(_ name: String) -> ServerDescriptor {
    FakeProvider.makeDescriptor(name: name)
}

private func manual(_ name: String, _ connections: [ServerDescriptor], prefs: PersonalSettings = PersonalSettings()) -> Profile {
    var p = Profile(name: name, color: Profiles.colors[0], origin: .manual, prefs: prefs)
    p.connections = connections.map(\.id)
    return p
}

/// Multi-user on in mode A; `resume` is picked again at startup (no picker).
private func config(_ profiles: [Profile], resume: Profile? = nil, enabled: Bool = true) -> ProfilesConfig {
    var c = ProfilesConfig()
    c.enabled = enabled
    c.mode = .local
    c.profiles = profiles
    c.askOnStartup = resume == nil
    c.lastProfile = resume?.id
    return c
}

private func prefs(autoplay: Bool, scale: Double) -> PersonalSettings {
    var s = Settings()
    s.playback.autoplayNext = autoplay
    s.subtitles.scale = scale
    return PersonalSettings(settings: s)
}

@MainActor @Suite struct ProfileSwitchFlowTests {
    /// Nothing of the previous profile shows after a switch (Review Focus 3):
    /// its flags, its Home, its libraries, even an answer to a load started
    /// before the switch that arrives after it.
    @Test func switchingDropsThePreviousProfilesDataAndLateAnswers() async throws {
        let a = server("A"), b = server("B")
        let ann = manual("Ann", [a]), ben = manual("Ben", [b])
        let rig = try Rig(servers: [a, b], config: config([ann, ben], resume: ann))
        await rig.app.start()
        #expect(rig.app.profiles.activeID == ann.id, "Ann resumed at startup")
        #expect(await rig.loaded == [a.id])
        #expect(rig.libraryServers == [a.id])

        let item = ItemRef(server: a.id, key: "1")
        rig.app.commit(FlagOverride(favorite: true), of: item)
        rig.app.commitPlayback(FlagOverride(positionMs: 60_000), of: ItemRef(server: a.id, key: "2"), since: Date())
        let generation = rig.app.homeKey.generation
        let epoch = rig.app.profileEpoch

        // A libraries load under Ann that answers once Ben is in.
        let provider = try #require(rig.providers[a.id])
        provider.delay = .seconds(1)
        let calls = provider.callCount("libraries")
        let late = Task { await rig.app.reloadLibraries() }
        while provider.callCount("libraries") == calls { await Task.yield() }

        let outcome = try await rig.app.switchProfile(ben.id, pin: nil, plexPin: nil)
        #expect(outcome.failed.isEmpty)
        #expect(rig.app.switchPhase == .entering)
        #expect(rig.app.profiles.state.active == ben.id, "the new profile list is ready before the screen fades in")
        #expect(rig.app.overrides.isEmpty)
        #expect(rig.app.playbackPatches.isEmpty)
        #expect(rig.app.homeKey.generation != generation, "Home reads again")
        #expect(rig.app.profileEpoch != epoch, "every window goes back to Home")
        #expect(await rig.loaded == [b.id])
        #expect(rig.libraryServers == [b.id])

        await late.value
        #expect(rig.libraryServers == [b.id], "Ann's late answer is dropped")

        rig.app.finishSwitch()
        #expect(rig.app.switchPhase == .idle)
    }

    @Test func aRefusedSwitchGoesBackToIdleAndChangesNothing() async throws {
        let a = server("A"), b = server("B")
        let ann = manual("Ann", [a])
        var ben = manual("Ben", [b])
        ben.pin = try PIN.hash("1234")
        let rig = try Rig(servers: [a, b], config: config([ann, ben], resume: ann))
        await rig.app.start()
        rig.app.commit(FlagOverride(favorite: true), of: ItemRef(server: a.id, key: "1"))
        let epoch = rig.app.profileEpoch

        await #expect(throws: FlickError.wrongPin) { try await rig.app.switchProfile(ben.id, pin: "0000", plexPin: nil) }
        #expect(rig.app.switchPhase == .idle)
        #expect(rig.app.profiles.activeID == ann.id)
        #expect(rig.app.overrides.count == 1)
        #expect(rig.app.profileEpoch == epoch)
    }

    /// A second pick while a switch runs (another window, a double tap) is
    /// refused without touching the running switch: its fade goes on.
    @Test func aSecondSwitchWhileOneRunsLeavesItsFadeAlone() async throws {
        let a = server("A"), b = server("B"), c = server("C")
        let ann = manual("Ann", [a]), ben = manual("Ben", [b]), cleo = manual("Cleo", [c])
        let rig = try Rig(servers: [a, b, c], config: config([ann, ben, cleo], resume: ann))
        await rig.app.start()
        let first = Task { try await rig.app.switchProfile(ben.id, pin: nil, plexPin: nil) }
        while rig.app.switchPhase != .leaving { await Task.yield() }

        await #expect(throws: FlickError.self) { try await rig.app.switchProfile(cleo.id, pin: nil, plexPin: nil) }
        #expect(rig.app.switchPhase == .leaving, "the running switch keeps fading")

        _ = try await first.value
        #expect(rig.app.switchPhase == .entering)
        #expect(rig.app.profiles.activeID == ben.id)
    }

    /// Port of `ProfileGate`: multi-user on, nobody resumed and someone to
    /// pick: "Who's watching?" opens at startup, once.
    @Test func theGateOpensThePickerOnceWhenNobodyIsPicked() async throws {
        let a = server("A")
        let ann = manual("Ann", [a])
        let rig = try Rig(servers: [a], config: config([ann]))
        await rig.app.start()
        #expect(rig.app.showsPicker)
        #expect(await rig.loaded.isEmpty, "nothing loads until someone is picked")
        rig.app.showsPicker = false
        await rig.app.start()
        #expect(!rig.app.showsPicker, "once")

        // Somebody resumed, multi-user off, or nobody with an account: no picker.
        let resumed = try Rig(servers: [a], config: config([ann], resume: ann))
        await resumed.app.start()
        #expect(!resumed.app.showsPicker)
        let off = try Rig(servers: [a], config: config([ann], enabled: false))
        await off.app.start()
        #expect(!off.app.showsPicker)
        var hidden = manual("Hid", [a])
        hidden.hidden = true
        let nobody = try Rig(servers: [a], config: config([manual("Empty", []), hidden]))
        await nobody.app.start()
        #expect(!nobody.app.showsPicker)
    }

    /// D6: the active profile's part of the settings is its own (saved in
    /// its prefs), the rest is shared (`settings.json`).
    @Test func personalSettingsFollowTheActiveProfile() async throws {
        let a = server("A"), b = server("B")
        let ann = manual("Ann", [a], prefs: prefs(autoplay: false, scale: 1.5))
        let ben = manual("Ben", [b], prefs: prefs(autoplay: true, scale: 0.8))
        let rig = try Rig(servers: [a, b], config: config([ann, ben], resume: ann))
        await rig.app.start()
        #expect(rig.app.settings.playback.autoplayNext == false)
        #expect(rig.app.settings.subtitles.scale == 1.5)
        #expect(try rig.store.loadSettings().subtitles.scale == 1.0, "resuming saves nothing as shared")

        rig.app.settings.subtitles.scale = 2.0
        rig.app.settings.appearance.blur = false
        #expect(try rig.store.loadProfiles().profiles.first { $0.id == ann.id }?.prefs.subtitles.scale == 1.5, "written once changes pause")

        // The switch first writes what was waiting, under Ann.
        _ = try await rig.app.switchProfile(ben.id, pin: nil, plexPin: nil)
        let saved = try rig.store
        #expect(saved.loadProfiles().profiles.first { $0.id == ann.id }?.prefs.subtitles.scale == 2.0, "Ann's own")
        #expect(saved.loadProfiles().profiles.first { $0.id == ben.id }?.prefs.subtitles.scale == 0.8, "never under Ben")
        #expect(saved.loadSettings().subtitles.scale == 1.0, "not the shared one")
        #expect(saved.loadSettings().appearance.blur == false, "shared")

        #expect(rig.app.settings.playback.autoplayNext == true)
        #expect(rig.app.settings.subtitles.scale == 0.8)
        #expect(rig.app.settings.appearance.blur == false, "shared settings stay")
        #expect(try rig.store.loadSettings().subtitles.scale == 1.0)
        #expect(try rig.store.loadProfiles().profiles.first { $0.id == ann.id }?.prefs.subtitles.scale == 2.0, "Ann's kept")
    }

    @Test func turningMultiUserOffRestoresTheSharedSettingsAndEveryServer() async throws {
        let a = server("A"), b = server("B")
        let ann = manual("Ann", [a], prefs: prefs(autoplay: false, scale: 1.5))
        let rig = try Rig(servers: [a, b], config: config([ann, manual("Ben", [b])], resume: ann))
        await rig.app.start()
        rig.app.commit(FlagOverride(favorite: true), of: ItemRef(server: a.id, key: "1"))
        #expect(rig.app.servers.map(\.server.id) == [a.id], "the Servers screen lists Ann's")
        #expect(rig.app.settings.subtitles.scale == 1.5)
        let epoch = rig.app.profileEpoch

        try await rig.app.changeProfiles { (p) async throws(FlickError) in try await p.configure(enabled: false, mode: .local, askOnStartup: true, pin: nil) }
        #expect(rig.app.profiles.activeID == nil)
        #expect(rig.app.settings == (try rig.store.loadSettings()), "the shared settings")
        #expect(rig.app.settings.subtitles.scale == 1.0)
        #expect(rig.app.servers.map(\.server.id) == [a.id, b.id])
        #expect(await rig.loaded == [a.id, b.id])
        #expect(rig.libraryServers == [a.id, b.id])
        #expect(rig.app.overrides.isEmpty, "Ann's flags leave with her")
        #expect(rig.app.profileEpoch != epoch)
    }
}
