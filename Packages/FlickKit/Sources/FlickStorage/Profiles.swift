import Foundation
import FlickCore

/// Profiles: who can be picked, resolved from `profiles.json` and the stored
/// connections. Pure (no I/O), so every rule is unit-tested (port of DESK
/// `storage/src/profiles.rs`).
public enum Profiles {
    /// Profile colours: saturated enough to glow, light enough for white initials.
    public static let colors = ["#5e8bff", "#ff6b6b", "#3ecf8e", "#ffb547", "#b07cff", "#ff7ac6", "#35c6d6", "#a3a3a3"]

    public struct ResolvedAccount: Hashable, Sendable {
        public var kind: ProviderKind
        public var serverName: String
        public var baseURL: URL
        public var userName: String
        public var avatar: URL?
        /// Signed in here.
        public var connection: ServerDescriptor?
        /// Seen by discovery (a pending account, or a Plex Home member).
        public var discovered: DiscoveredUser?
    }

    public struct Resolved: Hashable, Sendable {
        public var profile: Profile
        public var accounts: [ResolvedAccount]
    }

    /// Same hash as the desktop, so a colour follows the name across apps.
    static func colorFor(_ key: String) -> String {
        let h = key.utf8.reduce(UInt32(0)) { $0 &* 31 &+ UInt32($1) }
        return colors[Int(h % UInt32(colors.count))]
    }

    /// `d` is the connection of discovered user `u` (same physical server, same user).
    public static func sameUser(_ d: ServerDescriptor, _ servers: [ServerDescriptor], _ u: DiscoveredUser) -> Bool {
        guard let home = servers.first(where: { $0.id == u.server }) else { return false }
        return d.kind == u.kind && d.remoteID == home.remoteID && d.user.id == u.remoteUserID
    }

    private static func connected(_ d: ServerDescriptor, _ servers: [ServerDescriptor], _ discovered: [DiscoveredUser]) -> ResolvedAccount {
        let seen = discovered.first { sameUser(d, servers, $0) }
        return ResolvedAccount(
            kind: d.kind, serverName: d.name, baseURL: d.baseURL, userName: d.user.name,
            avatar: d.user.avatar ?? seen?.avatar, connection: d, discovered: seen)
    }

    /// The profiles of the current mode. In mode B, groups that have no profile
    /// yet get one (appended to `config.profiles`; the caller saves).
    public static func resolve(_ config: inout ProfilesConfig, servers: [ServerDescriptor], defaults: () -> PersonalSettings) -> [Resolved] {
        switch config.mode {
        case .serverUsers:
            return derive(&config, servers, defaults)
        case .local, .linked:
            return config.profiles
                .filter { $0.origin == .manual }
                .map { p in
                    Resolved(
                        profile: p,
                        accounts: p.connections
                            .compactMap { id in servers.first { $0.id == id } }
                            .map { connected($0, servers, config.discovered) })
                }
        }
    }

    private static func derive(_ config: inout ProfilesConfig, _ servers: [ServerDescriptor], _ defaults: () -> PersonalSettings) -> [Resolved] {
        let detached = Set(config.profiles.flatMap(\.detached))
        // Hand-made merges: every folded key stands for the profile it was folded into.
        var alias: [String: String] = [:]
        for p in config.profiles {
            if case let .derived(key) = p.origin {
                for m in p.merged { alias[m] = key }
            }
        }
        func groupKey(_ name: String) -> String {
            let key = TextRules.normalizeName(name)
            return alias[key] ?? key
        }
        // (key, display name, accounts), in order of first appearance.
        var groups: [(key: String, name: String, accounts: [ResolvedAccount])] = []
        func add(_ key: String, _ name: String, _ account: ResolvedAccount) {
            if let i = groups.firstIndex(where: { $0.key == key }) {
                groups[i].accounts.append(account)
            } else {
                groups.append((key, name, [account]))
            }
        }
        for d in servers {
            let key = detached.contains(d.id) ? "detached:\(d.id)" : groupKey(d.user.name)
            add(key, d.user.name, connected(d, servers, config.discovered))
        }
        for u in config.discovered {
            if servers.contains(where: { sameUser($0, servers, u) }) { continue }
            guard let home = servers.first(where: { $0.id == u.server }) else { continue }
            let account = ResolvedAccount(
                kind: u.kind, serverName: home.name, baseURL: home.baseURL, userName: u.name,
                avatar: u.avatar, connection: nil, discovered: u)
            add(groupKey(u.name), u.name, account)
        }
        return groups.map { group in
            let origin = ProfileOrigin.derived(key: group.key)
            let profile: Profile
            if let existing = config.profiles.first(where: { $0.origin == origin }) {
                profile = existing
            } else {
                profile = Profile(name: group.name, color: colorFor(group.key), origin: origin, prefs: defaults())
                config.profiles.append(profile)
            }
            return Resolved(profile: profile, accounts: group.accounts)
        }
    }

    /// What the catalogue loads for this profile.
    public static func connections(of r: Resolved) -> [ServerID] {
        r.accounts.compactMap(\.connection).filter { !$0.disabled }.map(\.id)
    }

    public static func avatar(of r: Resolved) -> URL? {
        switch r.profile.avatar {
        case .initials: nil
        case .server: r.accounts.lazy.compactMap(\.avatar).first
        }
    }

    public static func card(_ r: Resolved, offline: Set<ServerID>) -> ProfileCard {
        ProfileCard(
            id: r.profile.id, name: r.profile.name, color: r.profile.color,
            avatarKey: avatar(of: r).map { String(avatarCacheKey($0).prefix(12)) },
            locked: r.profile.pin != nil, hidden: r.profile.hidden, merged: !r.profile.merged.isEmpty,
            accounts: r.accounts.map { a in
                let connection = a.connection?.id
                let home = a.discovered?.server
                let state: AccountState
                if a.connection?.disabled == true {
                    state = .disabled
                } else if (connection ?? home).map(offline.contains) == true {
                    state = .offline
                } else if connection != nil {
                    state = .connected
                } else {
                    state = .pending
                }
                return ProfileAccount(
                    kind: a.kind, serverName: a.serverName, userName: a.userName, state: state,
                    connection: connection, baseURL: a.baseURL,
                    needsPassword: connection == nil && a.discovered?.hasPassword == true,
                    plexPin: a.discovered?.protected == true)
            })
    }

    /// When multi-user is switched on, the profile that already holds what is
    /// loaded (so nobody is thrown out of what they were watching). Never a
    /// locked or hidden profile.
    public static func bestMatch(_ resolved: [Resolved], loaded: Set<ServerID>) -> ProfileID? {
        var best: (count: Int, id: ProfileID)?
        for r in resolved where r.profile.pin == nil && !r.profile.hidden {
            let n = connections(of: r).filter(loaded.contains).count
            if n > 0, n > (best?.count ?? 0) { best = (n, r.profile.id) }
        }
        return best?.id
    }

    /// Connections the catalogue may load, in `servers` order: not disabled, in
    /// `wanted` (the active profile's; `nil` = multi-user off, everything), and
    /// never a PIN-protected Plex user plex.tv has not checked in this run. With
    /// multi-user off, only Home-member connections need that check (the
    /// signed-in account's own connection loads as it always did).
    public static func loadable(
        servers: [ServerDescriptor], discovered: [DiscoveredUser], wanted: Set<ServerID>?,
        verified: Set<ServerID>, multiUser: Bool
    ) -> [ServerID] {
        servers
            .filter { !$0.disabled }
            .filter { wanted?.contains($0.id) ?? true }
            .filter { d in
                let protected = discovered.contains { $0.protected && sameUser(d, servers, $0) }
                let gated = protected && (multiUser || d.homeMember)
                return !gated || verified.contains(d.id)
            }
            .map(\.id)
    }

    /// Other PIN-protected manual profiles using a connection that `next` adds
    /// to profile `id`: linking it needs their PIN (modes A/C).
    public static func lockedOwners(_ all: [Profile], id: ProfileID, next: [ServerID]) -> [ProfileID] {
        let current = all.first { $0.id == id }?.connections ?? []
        let added = next.filter { !current.contains($0) }
        return all
            .filter { $0.id != id && $0.origin == .manual && $0.pin != nil }
            .filter { p in added.contains { p.connections.contains($0) } }
            .map(\.id)
    }
}
