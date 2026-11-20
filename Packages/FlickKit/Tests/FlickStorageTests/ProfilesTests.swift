import Foundation
import Testing
import FlickCore
@testable import FlickStorage

@Suite struct ProfilesTests {
    private func conn(_ kind: ProviderKind, _ remote: String, _ userID: String, _ user: String) -> ServerDescriptor {
        ServerDescriptor(
            id: ServerID(), kind: kind, name: "\(remote) server", remoteID: remote,
            baseURL: URL(string: "http://\(remote).local/")!, user: UserProfile(id: userID, name: user))
    }

    private func seen(_ on: ServerDescriptor, _ userID: String, _ name: String) -> DiscoveredUser {
        DiscoveredUser(server: on.id, kind: on.kind, remoteUserID: userID, name: name, hasPassword: true, protected: false)
    }

    private func defaults() -> PersonalSettings { PersonalSettings() }

    private func protectedMember(_ on: ServerDescriptor, _ d: ServerDescriptor) -> DiscoveredUser {
        var u = seen(on, d.user.id, d.user.name)
        u.protected = true
        u.hasPassword = false
        return u
    }

    private func manual(_ name: String, _ connections: [ServerID], pin: Bool) -> Profile {
        var p = Profile(name: name, color: "#5e8bff", origin: .manual, prefs: defaults())
        p.connections = connections
        p.pin = pin ? "hash" : nil
        return p
    }

    @Test func namesMatchAcrossCaseAccentsAndSpaces() {
        #expect(TextRules.normalizeName("  Antoine ") == "antoine")
        #expect(TextRules.normalizeName("ANTOINE") == TextRules.normalizeName("antoine"))
        #expect(TextRules.normalizeName("Antoïne") == "antoine")
        #expect(TextRules.normalizeName("Élodie   Martin") == "elodie martin")
        #expect(TextRules.normalizeName("Léa") != TextRules.normalizeName("Leo"))
    }

    @Test func groupsConnectionsByNormalisedName() {
        let jf = conn(.jellyfin, "jf", "j1", "Antoine")
        let px = conn(.plex, "px", "11", "antoine ")
        let lea = conn(.jellyfin, "jf", "j2", "Léa")
        var cfg = ProfilesConfig()
        let r = Profiles.resolve(&cfg, servers: [jf, px, lea], defaults: defaults)
        #expect(r.count == 2)
        #expect(r[0].profile.name == "Antoine")
        #expect(Profiles.connections(of: r[0]) == [jf.id, px.id])
        #expect(Profiles.connections(of: r[1]) == [lea.id])
    }

    @Test func derivedProfilesAreCreatedOnceWithStableIds() {
        let jf = conn(.jellyfin, "jf", "j1", "Antoine")
        var cfg = ProfilesConfig()
        let first = Profiles.resolve(&cfg, servers: [jf], defaults: defaults)
        let again = Profiles.resolve(&cfg, servers: [jf], defaults: defaults)
        #expect(cfg.profiles.count == 1)
        #expect(first[0].profile.id == again[0].profile.id)
        #expect(cfg.profiles[0].origin == .derived(key: "antoine"))
    }

    @Test func discoveredUsersBecomePendingAccountsWithoutDuplicatingConnectedOnes() {
        let jf = conn(.jellyfin, "jf", "j1", "Antoine")
        var cfg = ProfilesConfig()
        cfg.discovered = [seen(jf, "j1", "Antoine"), seen(jf, "j9", "Kid")]
        let r = Profiles.resolve(&cfg, servers: [jf], defaults: defaults)
        #expect(r.count == 2)
        #expect(r[0].accounts.count == 1, "Antoine is not listed twice")
        let kid = Profiles.card(r[1], offline: [])
        #expect(kid.name == "Kid")
        #expect(kid.accounts[0].state == .pending)
        #expect(kid.accounts[0].needsPassword)
        #expect(Profiles.connections(of: r[1]).isEmpty)
    }

    @Test func otherUsersConnectionIsNotInActiveProfile() throws {
        let me = conn(.jellyfin, "jf", "j1", "Antoine")
        let kid = conn(.jellyfin, "jf", "j9", "Kid")
        var cfg = ProfilesConfig()
        let r = Profiles.resolve(&cfg, servers: [me, kid], defaults: defaults)
        let mine = try #require(r.first { $0.profile.name == "Antoine" })
        #expect(Profiles.connections(of: mine) == [me.id])
    }

    @Test func mergedNamesFormOneProfileUntilUnmerged() throws {
        let a = conn(.jellyfin, "jf", "j1", "Antoine")
        let b = conn(.plex, "px", "11", "Toto")
        var cfg = ProfilesConfig()
        let before = Profiles.resolve(&cfg, servers: [a, b], defaults: defaults)
        #expect(before.count == 2)
        let toto = try #require(before.first { $0.profile.name == "Toto" }).profile.id
        let index = try #require(cfg.profiles.firstIndex { $0.name == "Antoine" })
        cfg.profiles[index].merged.append("toto")
        let after = Profiles.resolve(&cfg, servers: [a, b], defaults: defaults)
        #expect(after.count == 1)
        #expect(after[0].profile.name == "Antoine")
        #expect(Profiles.connections(of: after[0]) == [a.id, b.id])
        #expect(Profiles.card(after[0], offline: []).merged)
        for i in cfg.profiles.indices { cfg.profiles[i].merged.removeAll() }
        let split = Profiles.resolve(&cfg, servers: [a, b], defaults: defaults)
        #expect(split.count == 2)
        #expect(split.contains { $0.profile.id == toto }, "the folded profile comes back as it was")
    }

    @Test func detachedConnectionFormsItsOwnProfile() {
        let a = conn(.jellyfin, "jf", "j1", "Alex")
        let b = conn(.plex, "px", "11", "alex")
        var cfg = ProfilesConfig()
        let before = Profiles.resolve(&cfg, servers: [a, b], defaults: defaults)
        #expect(before.count == 1)
        cfg.profiles[0].detached.append(b.id)
        let after = Profiles.resolve(&cfg, servers: [a, b], defaults: defaults)
        #expect(after.count == 2)
        #expect(Profiles.connections(of: after[0]) == [a.id])
        #expect(Profiles.connections(of: after[1]) == [b.id])
    }

    @Test func disabledConnectionsAreListedButNotLoaded() {
        var jf = conn(.jellyfin, "jf", "j1", "Antoine")
        jf.disabled = true
        var cfg = ProfilesConfig()
        let r = Profiles.resolve(&cfg, servers: [jf], defaults: defaults)
        #expect(r[0].accounts.count == 1)
        #expect(Profiles.connections(of: r[0]).isEmpty)
        #expect(Profiles.card(r[0], offline: []).accounts[0].state == .disabled)
    }

    @Test func manualModesListTheirOwnConnectionsOnly() {
        let a = conn(.jellyfin, "jf", "j1", "Antoine")
        let b = conn(.plex, "px", "11", "Antoine")
        var p = Profile(name: "Salon", color: "#5e8bff", origin: .manual, prefs: defaults())
        p.connections = [b.id, ServerID() /* removed since */]
        var cfg = ProfilesConfig()
        cfg.mode = .linked
        cfg.profiles = [p]
        let r = Profiles.resolve(&cfg, servers: [a, b], defaults: defaults)
        #expect(r.count == 1)
        #expect(Profiles.connections(of: r[0]) == [b.id])
    }

    @Test func offlineAndProtectedAccountsShowOnCards() {
        let px = conn(.plex, "px", "11", "Antoine")
        var member = seen(px, "12", "Léa")
        member.protected = true
        member.hasPassword = false
        var cfg = ProfilesConfig()
        cfg.discovered = [member]
        let r = Profiles.resolve(&cfg, servers: [px], defaults: defaults)
        #expect(Profiles.card(r[0], offline: [px.id]).accounts[0].state == .offline)
        let lea = Profiles.card(r[1], offline: [])
        #expect(lea.accounts[0].plexPin)
        #expect(!lea.accounts[0].needsPassword)
    }

    @Test func bestMatchPicksTheProfileHoldingTheLoadedConnections() {
        let a = conn(.jellyfin, "jf", "j1", "Antoine")
        let b = conn(.plex, "px", "11", "Antoine")
        let k = conn(.jellyfin, "jf", "j9", "Kid")
        var cfg = ProfilesConfig()
        let r = Profiles.resolve(&cfg, servers: [a, b, k], defaults: defaults)
        let loaded: Set<ServerID> = [a.id, b.id, k.id]
        #expect(Profiles.bestMatch(r, loaded: loaded) == r[0].profile.id)
        var locked = r
        locked[0].profile.pin = "hash"
        #expect(Profiles.bestMatch(locked, loaded: loaded) == r[1].profile.id, "a locked profile is never entered silently")
        #expect(Profiles.bestMatch(r, loaded: []) == nil)
    }

    @Test func avatarKeysFollowThePicture() {
        var jf = conn(.jellyfin, "jf", "j1", "Antoine")
        jf.user.avatar = URL(string: "https://plex.tv/users/a/avatar")!
        var cfg = ProfilesConfig()
        let r = Profiles.resolve(&cfg, servers: [jf], defaults: defaults)
        let key = Profiles.card(r[0], offline: []).avatarKey
        #expect(key?.count == 12)
        cfg.profiles[0].avatar = .initials
        let again = Profiles.resolve(&cfg, servers: [jf], defaults: defaults)
        #expect(Profiles.card(again[0], offline: []).avatarKey == nil)
    }

    @Test func multiUserOffLoadsEverythingButUnverifiedProtectedHomeMembers() {
        let owner = conn(.plex, "px", "11", "Antoine")
        var kid = conn(.plex, "px", "12", "Léa")
        kid.makeHomeMember()
        let jf = conn(.jellyfin, "jf", "j1", "Antoine")
        let servers = [owner, kid, jf]
        // The account owner can be PIN-protected too: that never gated it before.
        let discovered = [protectedMember(owner, owner), protectedMember(owner, kid)]
        let none: Set<ServerID> = []
        #expect(Profiles.loadable(servers: servers, discovered: discovered, wanted: nil, verified: none, multiUser: false) == [owner.id, jf.id])
        #expect(Profiles.loadable(servers: servers, discovered: discovered, wanted: nil, verified: [kid.id], multiUser: false) == [owner.id, kid.id, jf.id])
        let openMember = [seen(owner, "12", "Léa")]
        #expect(Profiles.loadable(servers: servers, discovered: openMember, wanted: nil, verified: none, multiUser: false) == [owner.id, kid.id, jf.id], "an open member needs no PIN")
    }

    @Test func multiUserOnLoadsTheProfileAndGatesEveryProtectedPlexUser() {
        let owner = conn(.plex, "px", "11", "Antoine")
        var kid = conn(.plex, "px", "12", "Léa")
        kid.makeHomeMember()
        let jf = conn(.jellyfin, "jf", "j1", "Antoine")
        let servers = [owner, kid, jf]
        let discovered = [protectedMember(owner, owner), protectedMember(owner, kid)]
        let none: Set<ServerID> = []
        let mine: Set<ServerID> = [owner.id, jf.id]
        #expect(Profiles.loadable(servers: servers, discovered: discovered, wanted: mine, verified: none, multiUser: true) == [jf.id], "protected, not homeMember, still unverified")
        #expect(Profiles.loadable(servers: servers, discovered: discovered, wanted: mine, verified: [owner.id], multiUser: true) == [owner.id, jf.id])
        #expect(Profiles.loadable(servers: servers, discovered: discovered, wanted: [kid.id], verified: [owner.id], multiUser: true).isEmpty, "verifying one user does not open another")
        #expect(Profiles.loadable(servers: servers, discovered: discovered, wanted: [], verified: [owner.id], multiUser: true).isEmpty, "nobody picked, nothing loaded")
    }

    @Test func disabledConnectionsNeverLoad() {
        var jf = conn(.jellyfin, "jf", "j1", "Antoine")
        jf.disabled = true
        var kid = conn(.plex, "px", "12", "Léa")
        kid.makeHomeMember()
        kid.disabled = true
        let servers = [jf, kid]
        let discovered = [protectedMember(kid, kid)]
        let all: Set<ServerID> = [jf.id, kid.id]
        #expect(Profiles.loadable(servers: servers, discovered: discovered, wanted: nil, verified: all, multiUser: false).isEmpty)
        #expect(Profiles.loadable(servers: servers, discovered: discovered, wanted: all, verified: all, multiUser: true).isEmpty)
    }

    @Test func linkingALockedProfilesConnectionNamesItsOwner() {
        let (shared, parents, open) = (ServerID(), ServerID(), ServerID())
        let kid = manual("Kid", [shared], pin: false)
        let parent = manual("Parent", [shared, parents], pin: true)
        let guest = manual("Guest", [open], pin: false)
        let all = [kid, parent, guest]
        #expect(Profiles.lockedOwners(all, id: kid.id, next: [shared]).isEmpty, "already linked: no new PIN")
        #expect(Profiles.lockedOwners(all, id: kid.id, next: [shared, open]).isEmpty, "an open profile's connection is free")
        #expect(Profiles.lockedOwners(all, id: kid.id, next: [shared, parents]) == [parent.id])
        #expect(Profiles.lockedOwners(all, id: parent.id, next: [shared, parents, open]).isEmpty, "a profile never guards itself")
    }

    @Test func attachingAConnectionToTheActiveProfileRespectsLockedOwners() {
        let parents = ServerID()
        let kid = manual("Kid", [], pin: false)
        let parent = manual("Parent", [parents], pin: true)
        let all = [kid, parent]
        #expect(Profiles.lockedOwners(all, id: kid.id, next: [parents]) == [parent.id], "a locked profile's connection is owned")
        #expect(Profiles.lockedOwners(all, id: kid.id, next: [ServerID()]).isEmpty, "a brand-new connection is free")
    }

    @Test func profilesDocumentRoundtripsThroughTheStore() throws {
        let jf = conn(.jellyfin, "jf", "j1", "Antoine")
        var cfg = ProfilesConfig()
        cfg.enabled = true
        cfg.discovered = [seen(jf, "j9", "Kid")]
        _ = Profiles.resolve(&cfg, servers: [jf], defaults: defaults)

        let folder = try Store(paths: Paths(root: makeTempDir()))
        #expect(folder.loadProfiles() == ProfilesConfig())
        try folder.saveProfiles(cfg)
        #expect(folder.loadProfiles() == cfg)

        let suite = "flick-tests-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let paths = Paths(documents: .userDefaults(suite: suite), caches: makeTempDir())
        let tv = try Store(paths: paths)
        #expect(tv.loadProfiles() == ProfilesConfig())
        try tv.saveProfiles(cfg)
        #expect(try Store(paths: paths).loadProfiles() == cfg)
    }
}

private extension ServerDescriptor {
    mutating func makeHomeMember() { homeMember = true }
}
