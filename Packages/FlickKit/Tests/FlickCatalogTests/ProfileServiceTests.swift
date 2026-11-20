import Foundation
import Testing
import FlickCore
import FlickNet
import FlickStorage
import FlickTestSupport
@testable import FlickCatalog

/// A registry on a temporary `Store`, fake providers, and the profile service over both.
@MainActor
private struct Rig {
    let store: Store
    let backend = MemoryBackend()
    let catalog: Catalog
    let registry: ServerRegistry
    let profiles: ProfileService

    /// `servers` are stored with a token each; `config` is `profiles.json` at launch.
    init(servers: [ServerDescriptor] = [], config: ProfilesConfig = ProfilesConfig(), clock: any Clock<Duration> = ContinuousClock()) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("flick-\(UUID().uuidString)")
        let store = try Store(paths: Paths(root: dir))
        try store.saveServers(servers)
        try store.saveProfiles(config)
        for d in servers { try Secrets.storeToken("token-\(d.name)", for: d.id, in: backend) }
        self.store = store
        catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        registry = ServerRegistry(
            store: store, secrets: backend, catalog: catalog,
            http: HTTPClient.stubbed { _ in (404, [:], Data()) },
            makeProvider: { d, _, _ in FakeProvider(descriptor: d) }
        )
        profiles = ProfileService(store: store, registry: registry, settings: { store.loadSettings() }, clock: clock)
    }

    var loaded: [ServerID] {
        get async { await catalog.providers.map(\.descriptor.id) }
    }

    func profile(_ id: ProfileID) -> Profile? {
        store.loadProfiles().profiles.first { $0.id == id }
    }

    func card(named name: String) -> ProfileCard? {
        profiles.state.profiles.first { $0.name == name }
    }
}

private func server(_ name: String, kind: ProviderKind = .jellyfin, user: String? = nil, userID: String? = nil, remote: String? = nil) -> ServerDescriptor {
    var d = FakeProvider.makeDescriptor(name: name, kind: kind)
    d.remoteID = remote ?? name
    d.user = UserProfile(id: userID ?? "id-\(user ?? name)", name: user ?? "Kid")
    return d
}

private func manual(_ name: String, _ connections: [ServerDescriptor], pin: String? = nil) throws -> Profile {
    var p = Profile(name: name, color: Profiles.colors[1], origin: .manual)
    p.connections = connections.map(\.id)
    p.pin = try pin.map(PIN.hash)
    return p
}

private func config(_ mode: ProfileMode, enabled: Bool = true, _ profiles: [Profile] = []) -> ProfilesConfig {
    var c = ProfilesConfig()
    c.enabled = enabled
    c.mode = mode
    c.profiles = profiles
    return c
}

/// The error `body` throws, `nil` when it does not.
@MainActor private func failure(_ body: () async throws -> Void) async -> FlickError? {
    do {
        try await body()
        return nil
    } catch {
        return error as? FlickError ?? .other("not a FlickError: \(error)")
    }
}

/// Locked, whatever the wait left (it shrinks between two calls).
private func isLocked(_ error: FlickError?) -> Bool {
    if case .pinLocked? = error { true } else { false }
}

@MainActor @Suite struct ProfileServiceTests {
    @Test func configureNeedsAPinToTurnMultiUserOffOrChangeMode() async throws {
        let a = server("A")
        let locked = try manual("Ann", [a], pin: "1234")
        let rig = try Rig(servers: [a], config: config(.local, [locked]))
        await rig.registry.restore()

        #expect(await failure { try await rig.profiles.configure(enabled: false, mode: .local, askOnStartup: true, pin: nil) } == .wrongPin)
        #expect(await failure { try await rig.profiles.configure(enabled: true, mode: .linked, askOnStartup: true, pin: "0000") } == .wrongPin)
        #expect(rig.profiles.state.enabled && rig.profiles.state.mode == .local, "a refused change changes nothing")
        #expect(rig.store.loadProfiles().enabled)

        // Asking at startup or not needs no PIN.
        try await rig.profiles.configure(enabled: true, mode: .local, askOnStartup: false, pin: nil)
        #expect(rig.profiles.state.askOnStartup == false)

        try await rig.profiles.configure(enabled: true, mode: .linked, askOnStartup: false, pin: "1234")
        #expect(rig.profiles.state.mode == .linked)
        try await rig.profiles.configure(enabled: false, mode: .linked, askOnStartup: false, pin: "1234")
        #expect(rig.profiles.state.enabled == false)
        #expect(rig.store.loadProfiles().enabled == false)
        #expect(rig.profiles.activeID == nil)
        #expect(await rig.loaded == [a.id], "multi-user off: every connection loads")
    }

    @Test func aLockedConfigGuardNeverBlocksAChangeThatNeedsNoPin() async throws {
        let rig = try Rig(config: config(.local, [try manual("Ann", [], pin: "1234")]))
        for _ in 0..<4 {
            #expect(await failure { try await rig.profiles.configure(enabled: false, mode: .local, askOnStartup: true, pin: "0000") } == .wrongPin)
        }
        #expect(await failure { try await rig.profiles.configure(enabled: false, mode: .local, askOnStartup: true, pin: "0000") } == .pinLocked(30))
        #expect(isLocked(await failure { try await rig.profiles.configure(enabled: false, mode: .local, askOnStartup: true, pin: "1234") }))
        try await rig.profiles.configure(enabled: true, mode: .local, askOnStartup: false, pin: nil)
        #expect(rig.profiles.state.askOnStartup == false)
    }

    @Test func enablingKeepsThePersonInTheProfileHoldingWhatIsLoaded() async throws {
        let a = server("A"), b = server("B")
        let one = try manual("One", [a])
        let both = try manual("Both", [a, b])
        let lockedBoth = try manual("Locked", [a, b], pin: "1234")
        let rig = try Rig(servers: [a, b], config: config(.local, enabled: false, [one, lockedBoth, both]))
        await rig.registry.restore()
        #expect(Set(await rig.loaded) == [a.id, b.id])

        try await rig.profiles.configure(enabled: true, mode: .local, askOnStartup: true, pin: nil)
        #expect(rig.profiles.activeID == both.id, "the open profile holding the most of what is loaded")
        #expect(rig.profiles.state.active == both.id)
        #expect(Set(await rig.loaded) == [a.id, b.id])
        #expect(rig.store.loadProfiles().lastProfile == both.id)

        // Servers screen: the active profile's connections, or all of them.
        try await rig.profiles.configure(enabled: false, mode: .local, askOnStartup: true, pin: "1234")
        #expect(rig.registry.entries(all: false).count == 2, "multi-user off: everything is a member")
    }

    @Test func enablingWithNothingInCommonLoadsNothingUntilSomeoneIsPicked() async throws {
        let a = server("A"), b = server("B")
        let onlyB = try manual("B only", [b])
        let rig = try Rig(servers: [a, b], config: config(.local, enabled: false, [onlyB]))
        try await rig.registry.setEnabled(b.id, false)
        await rig.registry.restore()
        #expect(await rig.loaded == [a.id])

        try await rig.profiles.configure(enabled: true, mode: .local, askOnStartup: true, pin: nil)
        #expect(rig.profiles.activeID == nil)
        #expect(await rig.loaded.isEmpty, "nobody picked yet: nothing loaded")
        #expect(rig.registry.entries(all: false).isEmpty)
        #expect(rig.registry.entries(all: true).count == 2)

        let failed = try await rig.profiles.activate(onlyB.id)
        #expect(failed.isEmpty, "a turned-off connection is not a failure")
        #expect(rig.registry.entries(all: false).map(\.server.id) == [b.id], "disabled members are listed")
    }

    @Test func manualModesStartWithOneProfileHoldingEveryConnection() async throws {
        let a = server("A"), b = server("B")
        let rig = try Rig(servers: [a, b])
        await rig.registry.restore()

        try await rig.profiles.configure(enabled: true, mode: .linked, askOnStartup: true, pin: nil)
        let saved = rig.store.loadProfiles()
        #expect(saved.profiles.count == 1)
        let first = try #require(saved.profiles.first)
        #expect(first.origin == .manual)
        #expect(first.connections == [a.id, b.id])
        #expect(first.color == "#5e8bff")
        #expect(first.name == ProfileService.firstProfileName)
        #expect(!first.name.isEmpty)
        #expect(rig.profiles.activeID == first.id, "it holds what is loaded")
        #expect(Set(await rig.loaded) == [a.id, b.id])

        // Changing mode again does not add a second one.
        try await rig.profiles.configure(enabled: true, mode: .local, askOnStartup: true, pin: nil)
        #expect(rig.store.loadProfiles().profiles.count == 1)

        // Mode B starts with none: profiles come from the servers' users.
        let other = try Rig(servers: [a])
        try await other.profiles.configure(enabled: true, mode: .serverUsers, askOnStartup: true, pin: nil)
        #expect(other.store.loadProfiles().profiles.allSatisfy { $0.origin != .manual })
    }

    @Test func everyPinEntryPointSharesTheProfilesGuard() async throws {
        let a = server("A")
        let ann = try manual("Ann", [a], pin: "1234")
        let bob = try manual("Bob", [], pin: "5678")
        let open = try manual("Open", [])
        let rig = try Rig(servers: [a], config: config(.local, [ann, bob, open]))
        let p = rig.profiles

        // A prompt with nothing typed is never an attempt.
        for _ in 0..<6 {
            #expect(await failure { try await p.checkPIN(ann.id, nil) } == .wrongPin)
        }
        #expect(await failure { try await p.checkPIN(ann.id, "0000") } == .wrongPin)
        #expect(await failure { try await p.update(ann.id, edit: ProfileEdit(name: "X"), pin: "0000", ownerPin: nil) } == .wrongPin)
        #expect(await failure { try await p.setPIN(ann.id, current: "0000", next: "4321") } == .wrongPin)
        #expect(await failure { try await p.detach(ann.id, connection: a.id, pin: "0000") } == .wrongPin)
        // The 5th failure, through a merge's second PIN.
        #expect(await failure { try await p.merge(from: open.id, into: ann.id, pin: nil, intoPin: "0000") } == .pinLocked(30))
        #expect(isLocked(await failure { try await p.unmerge(ann.id, pin: "1234") }), "the right PIN waits too")
        #expect(isLocked(await failure { _ = try await p.delete(ann.id, pin: "1234") }))
        #expect(isLocked(await failure { _ = try await p.switchTo(ann.id, pin: "1234", plexPin: nil) }))
        #expect(rig.profile(ann.id)?.name == "Ann", "nothing changed")
        #expect(p.activeID == nil)

        // Another profile has its own guard.
        try await p.checkPIN(bob.id, "5678")
        try await p.checkPIN(open.id, nil)
        #expect(await failure { try await p.checkPIN(ProfileID(), nil) } == .notFound(FlickCode.profNotFound.tag("This profile no longer exists.")))
    }

    @Test func guessesSentTogetherCannotOutrunTheLockout() async throws {
        let ann = try manual("Ann", [], pin: "1234")
        let rig = try Rig(config: config(.local, [ann]))
        let p = rig.profiles
        let guesses = (0..<8).map { guess in
            Task { @MainActor in await failure { try await p.checkPIN(ann.id, String(format: "%04d", 5000 + guess)) } }
        }
        var errors: [FlickError?] = []
        for guess in guesses { errors.append(await guess.value) }
        #expect(errors.filter { $0 == .wrongPin }.count == 4)
        #expect(errors.filter(isLocked).count == 4, "the 5th guess locks, whatever arrives together")
    }

    @Test func theLockoutRunsOnTheServicesClock() async throws {
        let clock = ManualClock()
        let ann = try manual("Ann", [], pin: "1234")
        let rig = try Rig(config: config(.local, [ann]), clock: clock)
        for _ in 0..<4 {
            #expect(await failure { try await rig.profiles.checkPIN(ann.id, "0000") } == .wrongPin)
        }
        #expect(await failure { try await rig.profiles.checkPIN(ann.id, "0000") } == .pinLocked(30))
        clock.advance(by: .seconds(29))
        #expect(await failure { try await rig.profiles.checkPIN(ann.id, "1234") } == .pinLocked(1))
        clock.advance(by: .seconds(1))
        try await rig.profiles.checkPIN(ann.id, "1234")
    }

    @Test func aQueuedModeChangeIsCheckedAgainstTheModeBeforeIt() async throws {
        let ann = try manual("Ann", [], pin: "1234")
        let rig = try Rig(config: config(.local, [ann]))
        let p = rig.profiles
        // Sent together: the second one waits behind the first one's PIN check.
        let toLinked = Task { @MainActor in await failure { try await p.configure(enabled: true, mode: .linked, askOnStartup: true, pin: "1234") } }
        let backToLocal = Task { @MainActor in await failure { try await p.configure(enabled: true, mode: .local, askOnStartup: true, pin: nil) } }
        #expect(await toLinked.value == nil)
        #expect(await backToLocal.value == .wrongPin, "leaving linked needs the PIN too")
        #expect(p.state.mode == .linked)
    }

    @Test func aConnectionAddedWithMultiUserOffLoadsAtOnce() async throws {
        let a = server("A")
        let rig = try Rig(servers: [a])
        await rig.registry.restore()
        #expect(rig.registry.entries(all: false).map(\.server.id) == [a.id])
        let b = try await rig.registry.register(server("B"), token: "t")
        #expect(Set(await rig.loaded) == [a.id, b.id])
        #expect(rig.registry.entries(all: false).map(\.server.id) == [a.id, b.id])
    }

    @Test func linkingALockedProfilesConnectionNeedsTheOwnersPin() async throws {
        let a = server("A")
        let owner = try manual("Owner", [a], pin: "1111")
        let kid = try manual("Kid", [])
        let rig = try Rig(servers: [a], config: config(.linked, [owner, kid]))
        _ = try await rig.profiles.activate(kid.id)
        #expect(await rig.loaded.isEmpty)

        // Signing in while Kid is active: a new connection joins Kid...
        let fresh = try await rig.registry.register(server("B"), token: "t")
        #expect(rig.profile(kid.id)?.connections == [fresh.id])
        #expect(await rig.loaded == [fresh.id])
        // ...but not one the protected Owner already uses.
        let again = try await rig.registry.register(server("A2", userID: a.user.id, remote: "A"), token: "t2")
        #expect(again.id == a.id)
        #expect(rig.profile(kid.id)?.connections == [fresh.id])
        #expect(await rig.loaded == [fresh.id])
        // A switch signing someone in does not attach either.
        let quiet = try await rig.registry.register(server("C"), token: "t3", attach: false)
        #expect(rig.profile(kid.id)?.connections == [fresh.id])
        #expect(!(await rig.loaded.contains(quiet.id)))

        // Linking it by hand asks the owner's PIN.
        let link = ProfileEdit(connections: [fresh.id, a.id])
        #expect(await failure { try await rig.profiles.update(kid.id, edit: link, pin: nil, ownerPin: nil) } == .wrongPin)
        #expect(await failure { try await rig.profiles.update(kid.id, edit: link, pin: nil, ownerPin: "0000") } == .wrongPin)
        #expect(rig.profile(kid.id)?.connections == [fresh.id])
        try await rig.profiles.update(kid.id, edit: link, pin: nil, ownerPin: "1111")
        #expect(rig.profile(kid.id)?.connections == [fresh.id, a.id])
        #expect(Set(await rig.loaded) == [fresh.id, a.id], "the active profile reloads")

        // Other edits; an empty name is ignored.
        try await rig.profiles.update(kid.id, edit: ProfileEdit(name: "  ", color: "#3ecf8e", avatar: .initials), pin: nil, ownerPin: nil)
        let edited = try #require(rig.profile(kid.id))
        #expect(edited.name == "Kid" && edited.color == "#3ecf8e" && edited.avatar == .initials)
        #expect(rig.card(named: "Kid")?.color == "#3ecf8e")
    }

    @Test func avatarURLIsTheServerPictureUnlessTheStyleIsInitials() async throws {
        var a = server("A", user: "Alice")
        a.user.avatar = URL(string: "http://a.local/Users/alice/Images/Primary?tag=t")!
        let kid = try manual("Kid", [a])
        let rig = try Rig(servers: [a], config: config(.local, [kid]))
        #expect(rig.profiles.avatarURL(for: kid.id) == a.user.avatar)
        #expect(rig.card(named: "Kid")?.avatarKey != nil)
        try await rig.profiles.update(kid.id, edit: ProfileEdit(avatar: .initials), pin: nil, ownerPin: nil)
        #expect(rig.profiles.avatarURL(for: kid.id) == nil)
        #expect(rig.profiles.avatarURL(for: ProfileID()) == nil)
    }

    @Test func mergeIsTransitiveAndUnmergeRestoresThePeople() async throws {
        let a = server("A", user: "Alice"), b = server("B", user: "Ally"), c = server("C", user: "Al")
        let rig = try Rig(servers: [a, b, c], config: config(.serverUsers))
        await rig.registry.restore()
        let alice = try #require(rig.card(named: "Alice")?.id)
        let ally = try #require(rig.card(named: "Ally")?.id)
        let al = try #require(rig.card(named: "Al")?.id)
        _ = try await rig.profiles.activate(al)
        #expect(await rig.loaded == [c.id])

        #expect(await failure { try await rig.profiles.merge(from: al, into: al, pin: nil, intoPin: nil) }
            == .invalid(FlickCode.profMergeSelf.tag("A profile cannot be merged with itself.")))

        try await rig.profiles.merge(from: al, into: ally, pin: nil, intoPin: nil)
        #expect(rig.profiles.activeID == ally, "the active person follows the merge")
        #expect(rig.store.loadProfiles().lastProfile == ally)
        #expect(Set(await rig.loaded) == [b.id, c.id])
        try await rig.profiles.merge(from: ally, into: alice, pin: nil, intoPin: nil)
        #expect(rig.profiles.state.profiles.map(\.name) == ["Alice"])
        #expect(rig.card(named: "Alice")?.accounts.count == 3)
        #expect(rig.card(named: "Alice")?.merged == true)
        #expect(Set(rig.profile(alice)?.merged ?? []) == ["al", "ally"])
        #expect(rig.profile(ally)?.merged == [], "what was folded into Ally moved along")

        try await rig.profiles.unmerge(alice, pin: nil)
        #expect(Set(rig.profiles.state.profiles.map(\.name)) == ["Alice", "Ally", "Al"])
        #expect(rig.card(named: "Alice")?.accounts.count == 1)

        // Hand-made profiles cannot be merged.
        let rigC = try Rig(servers: [a], config: config(.local, [try manual("M", [a]), try manual("N", [])]))
        let ids = rigC.store.loadProfiles().profiles.map(\.id)
        #expect(await failure { try await rigC.profiles.merge(from: ids[0], into: ids[1], pin: nil, intoPin: nil) }
            == .invalid(FlickCode.profMergeKind.tag("Only profiles made from server users can be merged.")))
    }

    @Test func removingAServerCleansEveryProfile() async throws {
        let a = server("A"), b = server("B")
        var first = try manual("First", [a, b])
        first.detached = [a.id]
        let second = try manual("Second", [a])
        var derived = Profile(name: "Kid", origin: .derived(key: "kid"))
        derived.detached = [a.id, b.id]
        let rig = try Rig(servers: [a, b], config: config(.local, [first, second, derived]))
        await rig.registry.restore()

        try await rig.registry.remove(a.id)
        let saved = rig.store.loadProfiles().profiles
        #expect(saved.map(\.connections) == [[b.id], [], []])
        #expect(saved.map(\.detached) == [[], [], [b.id]])
        #expect(rig.card(named: "First")?.accounts.count == 1)
    }

    @Test func deletingAManualProfileReturnsOrphanConnections() async throws {
        let a = server("A"), b = server("B"), c = server("C")
        let gone = try manual("Gone", [a, b], pin: "1234")
        let stays = try manual("Stays", [b, c])
        let rig = try Rig(servers: [a, b, c], config: config(.local, [gone, stays]))
        _ = try await rig.profiles.activate(gone.id)
        #expect(rig.store.loadProfiles().lastProfile == gone.id)

        #expect(await failure { _ = try await rig.profiles.delete(gone.id, pin: nil) } == .wrongPin)
        let orphans = try await rig.profiles.delete(gone.id, pin: "1234")
        #expect(orphans == [a.id], "B is still used by Stays")
        #expect(rig.store.loadProfiles().profiles.map(\.id) == [stays.id])
        #expect(rig.store.loadProfiles().lastProfile == nil)
        #expect(rig.profiles.activeID == nil)
        #expect(await rig.loaded.isEmpty, "nobody picked: nothing loaded")
        #expect(await failure { _ = try await rig.profiles.delete(gone.id, pin: nil) }
            == .notFound(FlickCode.profNotFound.tag("This profile no longer exists.")))
    }

    @Test func derivedProfilesAreHiddenNotDeleted() async throws {
        let a = server("A", user: "Kid")
        let rig = try Rig(servers: [a], config: config(.serverUsers))
        let kid = try #require(rig.card(named: "Kid")?.id)

        #expect(await failure { _ = try await rig.profiles.delete(kid, pin: nil) }
            == .invalid(FlickCode.profHideOnly.tag("Profiles made from server users are hidden, not deleted. Hide it instead.")))
        try await rig.profiles.update(kid, edit: ProfileEdit(hidden: true), pin: nil, ownerPin: nil)
        #expect(rig.card(named: "Kid")?.hidden == true)
        #expect(rig.store.loadProfiles().profiles.first?.hidden == true)

        // Mode B ignores connection edits; detaching needs an account of the profile.
        try await rig.profiles.update(kid, edit: ProfileEdit(connections: []), pin: nil, ownerPin: nil)
        #expect(rig.card(named: "Kid")?.accounts.count == 1)
        #expect(await failure { try await rig.profiles.detach(kid, connection: ServerID(), pin: nil) }
            == .invalid(FlickCode.profAccount.tag("That account is not part of this profile.")))
        try await rig.profiles.detach(kid, connection: a.id, pin: nil)
        #expect(rig.store.loadProfiles().profiles.first { $0.id == kid }?.detached == [a.id])
    }

    @Test func createNeedsANameAndTakesTheSharedPersonalSettings() async throws {
        let rig = try Rig(config: config(.local))
        var shared = Settings()
        shared.playback.autoplayNext = false
        try rig.store.saveSettings(shared)

        #expect(throws: FlickError.invalid(FlickCode.profName.tag("A profile needs a name."))) {
            try rig.profiles.create(name: "   ", color: Profiles.colors[0])
        }
        let id = try rig.profiles.create(name: "  Zoé ", color: Profiles.colors[2])
        let made = try #require(rig.profile(id))
        #expect(made.name == "Zoé" && made.origin == .manual && made.color == "#3ecf8e")
        #expect(made.prefs.autoplayNext == false)
        #expect(rig.card(named: "Zoé") != nil)
    }

    @Test func setPinProtectsAndOpensAProfile() async throws {
        let open = try manual("Open", [])
        let rig = try Rig(config: config(.local, [open]))
        #expect(await failure { try await rig.profiles.setPIN(open.id, current: nil, next: "12a4") }
            == .invalid(FlickCode.profPinFormat.tag("A PIN is exactly 4 digits.")))
        try await rig.profiles.setPIN(open.id, current: nil, next: "2468")
        let hash = try #require(rig.profile(open.id)?.pin)
        #expect(hash.hasPrefix("$argon2id$") && !hash.contains("2468"))
        #expect(rig.profiles.state.anyLocked && rig.card(named: "Open")?.locked == true)
        #expect(await failure { try await rig.profiles.setPIN(open.id, current: nil, next: nil) } == .wrongPin)
        try await rig.profiles.setPIN(open.id, current: "2468", next: nil)
        #expect(rig.profile(open.id)?.pin == nil)
    }

    @Test func resumeSkipsAProfileThatNeedsTyping() async throws {
        let a = server("A")
        let locked = try manual("Locked", [a], pin: "1234")
        let open = try manual("Open", [a])
        var c = config(.local, [locked, open])
        c.askOnStartup = false
        c.lastProfile = locked.id
        let rig = try Rig(servers: [a], config: c)
        #expect(await rig.profiles.resumeLastProfile() == false, "a Flick PIN is typed")
        #expect(rig.profiles.activeID == nil)

        c.lastProfile = open.id
        c.askOnStartup = true
        let asking = try Rig(servers: [a], config: c)
        #expect(await asking.profiles.resumeLastProfile() == false, "the picker is wanted")

        c.askOnStartup = false
        let resuming = try Rig(servers: [a], config: c)
        #expect(await resuming.profiles.resumeLastProfile())
        #expect(resuming.profiles.activeID == open.id)
        #expect(await resuming.loaded == [a.id])

        // Mode B: a protected Plex Home member types plex.tv's PIN.
        let plex = server("P", kind: .plex, user: "Kid", userID: "42")
        var b = config(.serverUsers)
        b.askOnStartup = false
        b.discovered = [DiscoveredUser(server: plex.id, kind: .plex, remoteUserID: "42", switchID: "u", name: "Kid", hasPassword: false, protected: true)]
        let probe = try Rig(servers: [plex], config: b)
        b.profiles = probe.store.loadProfiles().profiles
        b.lastProfile = try #require(probe.card(named: "Kid")?.id)
        let member = try Rig(servers: [plex], config: b)
        #expect(await member.profiles.resumeLastProfile() == false)
    }

    @Test func settingsEditedUnderAProfileSplitBetweenStoreAndProfile() async throws {
        var shared = Settings()
        shared.subtitles.scale = 1.0
        let mine = try manual("Mine", [])
        var prefs = PersonalSettings(settings: shared)
        prefs.subtitles.scale = 1.5
        var withPrefs = mine
        withPrefs.prefs = prefs
        let rig = try Rig(config: config(.local, [withPrefs]))
        try rig.store.saveSettings(shared)

        // Nobody active: everything is shared.
        var edited = rig.profiles.effectiveSettings
        #expect(edited == shared)
        edited.network.timeoutSecs = 30
        try rig.profiles.saveSettings(edited)
        #expect(rig.store.loadSettings().network.timeoutSecs == 30)

        _ = try await rig.profiles.activate(mine.id)
        var effective = rig.profiles.effectiveSettings
        #expect(effective.subtitles.scale == 1.5, "the store with the profile's prefs")
        #expect(effective.network.timeoutSecs == 30)

        effective.subtitles.scale = 2.0
        effective.playback.autoplayNext = false
        effective.network.timeoutSecs = 45
        try rig.profiles.saveSettings(effective)
        let stored = rig.store.loadSettings()
        #expect(stored.network.timeoutSecs == 45, "shared part to the store")
        #expect(stored.subtitles.scale == 1.0 && stored.playback.autoplayNext, "personal part stays out of it")
        let saved = try #require(rig.profile(mine.id)?.prefs)
        #expect(saved.subtitles.scale == 2.0 && saved.autoplayNext == false)
        #expect(rig.profiles.effectiveSettings == effective)

        // updatePrefs alone.
        var next = saved
        next.preferredAudioLanguages = ["fra"]
        rig.profiles.updatePrefs(next)
        #expect(rig.profile(mine.id)?.prefs.preferredAudioLanguages == ["fra"])
    }
}
