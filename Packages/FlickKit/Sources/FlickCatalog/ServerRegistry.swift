import Foundation
import Observation
import OSLog
import FlickCore
import FlickNet
import FlickProviders
import FlickStorage

/// A stored connection as the Servers screen shows it.
public struct ServerEntry: Hashable, Sendable {
    public var server: ServerDescriptor
    /// False when the connection is turned off or its token is missing from
    /// the credential store.
    public var connected: Bool
    /// The last health check, `nil` until `refreshStatus` ran.
    public var status: ServerStatus?

    public init(server: ServerDescriptor, connected: Bool, status: ServerStatus? = nil) {
        self.server = server
        self.connected = connected
        self.status = status
    }
}

/// What the person picks from after signing in to plex.tv.
public struct PlexServerChoice: Hashable, Sendable {
    public var machineID: String
    public var name: String
    public var owned: Bool
    public var version: String?
    /// Best reachable address, if any.
    public var url: URL?
}

/// The app's server state: the stored connections, their tokens (Keychain
/// only: `servers.json`, logs and errors never hold one) and the live
/// providers of the `Catalog`. Port of the server part of
/// `DESK/app/src/state.rs` and of `commands/servers.rs`.
///
/// The registry knows no profiles (D2): the profile layer tells it which
/// connections may load (`setLoadable`), which ones the Servers screen lists
/// (`setMembers`) and hooks into sign-ins, removals and changes (`onAttach`,
/// `onRemove`, `onChange`). Without them every connection that is not
/// turned off loads.
@MainActor @Observable
public final class ServerRegistry {
    /// Keychain slot of the plex.tv account token (adds more servers without a new PIN).
    public static let plexAccountKey = "plex-account"

    /// Keychain slot of a Plex user's own plex.tv token (their Watchlist),
    /// keyed by plex.tv account id.
    public static func plexUserKey(_ userID: String) -> String { "plex-user:\(userID)" }

    /// Descriptor, token and the HTTP client (with the current network policy) the provider must use.
    public typealias MakeProvider = @Sendable (ServerDescriptor, String, HTTPClient) throws -> any MediaProvider

    public private(set) var entries: [ServerEntry] = []
    /// False until the first `restore()` connected the stored servers.
    /// `entries` is filled from `servers.json` at once, but until then the
    /// catalogue is empty: screens wait for this before loading.
    public private(set) var restored = false

    @ObservationIgnored private var servers: [ServerDescriptor] {
        didSet { revision &+= 1 }
    }
    /// Moves on every change of the stored connections: what the profile
    /// layer computed from `descriptors` is stale once it has moved.
    @ObservationIgnored private(set) var revision = 0
    /// The restore running or queued last: restores run one after the other,
    /// so a late one never overwrites what a newer one loaded.
    @ObservationIgnored private var restoring: Task<Void, Never>?
    @ObservationIgnored private var live: Set<ServerID> = []
    @ObservationIgnored private var statuses: [ServerID: ServerStatus] = [:]

    @ObservationIgnored private let store: Store
    @ObservationIgnored private let secrets: any SecretsBackend
    @ObservationIgnored private let catalog: Catalog
    @ObservationIgnored private var http: HTTPClient
    @ObservationIgnored private let injected: MakeProvider?
    @ObservationIgnored private let version: String
    @ObservationIgnored private let log = Logger(subsystem: "com.seoloon.flick", category: "provider")

    @ObservationIgnored private var loadable: @MainActor (ServerDescriptor) -> Bool = { _ in true }
    @ObservationIgnored private var isMember: @MainActor (ServerDescriptor) -> Bool = { _ in true }
    /// A connection was registered with `attach` (it may join the active profile).
    @ObservationIgnored public var onAttach: (@MainActor (ServerID) throws(FlickError) -> Void)?
    /// A connection was removed (no profile may keep referring to it), with
    /// what was stored for it (`nil` when it was not stored).
    @ObservationIgnored public var onRemove: (@MainActor (ServerID, ServerDescriptor?) throws(FlickError) -> Void)?
    /// The stored connections changed (`entries` was rebuilt).
    @ObservationIgnored public var onChange: (@MainActor () -> Void)?

    /// `makeProvider` replaces the real Jellyfin/Plex providers (tests).
    public init(
        store: Store, secrets: any SecretsBackend = KeychainBackend(), catalog: Catalog, http: HTTPClient,
        version: String = "0.1.0", makeProvider: MakeProvider? = nil
    ) {
        self.store = store
        self.secrets = secrets
        self.catalog = catalog
        self.http = http
        self.version = version
        self.injected = makeProvider
        self.servers = store.loadServers()
        rebuild()
    }

    // MARK: Identities and auth

    public func jellyfinIdentity() throws -> JellyfinIdentity {
        let id = try store.identity()
        return JellyfinIdentity(device: id.deviceName, deviceId: id.deviceId, version: version)
    }

    public func plexIdentity() throws -> PlexIdentity {
        let id = try store.identity()
        return PlexIdentity(version: version, clientIdentifier: id.deviceId, deviceName: id.deviceName, platform: Self.platformName)
    }

    public func jellyfinAuth() throws -> JellyfinAuth {
        JellyfinAuth(http: http, identity: try jellyfinIdentity())
    }

    public func plexAuth() throws -> PlexAuth {
        PlexAuth(http: http, identity: try plexIdentity())
    }

    private static var platformName: String {
        #if os(macOS)
        "macOS"
        #elseif os(tvOS)
        "tvOS"
        #else
        "iOS"
        #endif
    }

    // MARK: Providers

    /// Instantiates the provider for a stored descriptor with its token.
    private func buildProvider(_ d: ServerDescriptor, token: String) throws -> any MediaProvider {
        if let injected { return try injected(d, token, http) }
        switch d.kind {
        case .jellyfin:
            return JellyfinProvider(descriptor: d, http: http, identity: try jellyfinIdentity(), token: token)
        case .plex:
            return PlexProvider(
                descriptor: d, http: http, identity: try plexIdentity(), token: token,
                owned: d.user.isAdmin, watchlist: try plexWatchlist(d)
            )
        }
    }

    /// The plex.tv Watchlist of a Plex connection's user: their own token,
    /// else (connections made before per-user tokens) the signed-in
    /// account's, used only once plex.tv confirms it is this user's.
    private func plexWatchlist(_ d: ServerDescriptor) throws -> PlexWatchlist? {
        let identity = try plexIdentity()
        if let token = (try? Secrets.load(key: Self.plexUserKey(d.user.id), in: secrets)) ?? nil {
            return PlexWatchlist(http: http, identity: identity, token: token)
        }
        if !d.homeMember, let token = (try? Secrets.load(key: Self.plexAccountKey, in: secrets)) ?? nil {
            return PlexWatchlist(http: http, identity: identity, token: token, expectedUser: d.user.id)
        }
        return nil
    }

    private func rebuild() {
        entries = servers.map { ServerEntry(server: $0, connected: live.contains($0.id), status: statuses[$0.id]) }
        onChange?()
    }

    // MARK: Profiles

    /// Which connections the catalogue may hold (the desktop's `wanted`):
    /// `restore`, `register` and `setEnabled` load only these. Set it before
    /// the first `restore`.
    public func setLoadable(_ filter: @escaping @MainActor (ServerDescriptor) -> Bool) {
        loadable = filter
    }

    /// Which connections belong to whoever uses the app now, turned-off ones
    /// included (the desktop's `active_members`): `entries(all: false)`.
    public func setMembers(_ filter: @escaping @MainActor (ServerDescriptor) -> Bool) {
        isMember = filter
    }

    /// Every stored connection (`servers.json`), loaded or not.
    public var descriptors: [ServerDescriptor] { servers }

    /// The Servers screen's list (`servers_list`): the active profile's
    /// connections, or every one with `all`.
    public func entries(all: Bool) -> [ServerEntry] {
        all ? entries : entries.filter { isMember($0.server) }
    }

    // MARK: Lifecycle

    /// Connects the stored connections that are not turned off and may load
    /// (`setLoadable`). A missing token is not an error: the server is listed
    /// as needing sign-in. Overlapping calls run in turn, each with the
    /// filter as it is when its turn comes, so the last call wins.
    public func restore() async {
        let previous = restoring
        let turn = Task { @MainActor in
            await previous?.value
            await self.restoreNow()
        }
        restoring = turn
        await turn.value
    }

    private func restoreNow() async {
        var providers: [any MediaProvider] = []
        for d in servers {
            if d.disabled {
                log.info("server \(d.name, privacy: .public) disabled; not connecting")
                continue
            }
            if !loadable(d) { continue }
            do {
                guard let token = try Secrets.loadToken(for: d.id, in: secrets) else {
                    log.warning("server \(d.name, privacy: .public): no stored token; sign-in required")
                    continue
                }
                providers.append(try buildProvider(d, token: token))
            } catch {
                log.error("server \(d.name, privacy: .public): could not connect: \(String(describing: error), privacy: .public)")
            }
        }
        await catalog.replace(providers)
        live = Set(providers.map(\.descriptor.id))
        statuses = statuses.filter { live.contains($0.key) }
        rebuild()
        restored = true
    }

    /// New network settings (timeout, parallelism, proxy, certificates...):
    /// the client changes and every connected server is reconnected with it,
    /// like the desktop's `restore_servers` after `settings_set`.
    public func apply(http: HTTPClient) async {
        self.http = http
        await restore()
    }

    /// The network policy new providers are built with (for inspection).
    public var httpConfiguration: URLSessionConfiguration { http.configuration }

    /// Persists a new or updated connection and its token and connects it
    /// when it may load. Signing in again as the same user on the same
    /// server keeps the connection's id (profiles and caches refer to it).
    /// The address is stored without any `user:password@` part
    /// (`servers.json` never holds a secret).
    ///
    /// `attach`: the connection may join the active profile (`onAttach`). A
    /// profile switch signing a member in while the previous profile is
    /// still active passes `false`.
    ///
    /// The mutators rebuild `entries` on every way out, a failed one
    /// included: the list always says what the catalogue holds.
    @discardableResult
    public func register(_ descriptor: ServerDescriptor, token: String, attach: Bool = true) async throws -> ServerDescriptor {
        defer { rebuild() }
        var d = descriptor
        d.baseURL = d.baseURL.withoutUserInfo
        d.alternateURLs = d.alternateURLs.map(\.withoutUserInfo)
        if let existing = servers.first(where: { $0.kind == d.kind && $0.remoteID == d.remoteID && $0.user.id == d.user.id }) {
            d = d.merged(with: existing)
        }
        try Secrets.storeToken(token, for: d.id, in: secrets)
        var updated = servers.filter { $0.id != d.id }
        updated.append(d)
        try store.saveServers(updated)
        servers = updated
        if attach { try onAttach?(d.id) }
        if d.disabled || !loadable(d) {
            await catalog.remove(d.id)
            live.remove(d.id)
        } else {
            await catalog.add(try buildProvider(d, token: token))
            live.insert(d.id)
        }
        statuses[d.id] = nil
        log.info("server \(d.name, privacy: .public) connected")
        return d
    }

    /// Forgets a connection: its token, its entry, its provider, then every
    /// profile's reference to it (`onRemove`). What is stored changes first,
    /// so a failure leaves it loaded and listed.
    public func remove(_ id: ServerID) async throws {
        defer { rebuild() }
        try Secrets.deleteToken(for: id, in: secrets)
        let gone = servers.first { $0.id == id }
        let kept = servers.filter { $0.id != id }
        try store.saveServers(kept)
        servers = kept
        await catalog.remove(id)
        live.remove(id)
        statuses[id] = nil
        try onRemove?(id, gone)
    }

    /// Turns a server on or off. Off keeps it and its token but takes it out
    /// of the catalogue; on reconnects it with the stored token, when it may load.
    public func setEnabled(_ id: ServerID, _ enabled: Bool) async throws {
        defer { rebuild() }
        guard let index = servers.firstIndex(where: { $0.id == id }) else {
            throw FlickError.notFound(FlickCode.srvNotConnected.tag("This server is no longer in Flick. Add it again in Settings › Servers."))
        }
        var updated = servers
        updated[index].disabled = !enabled
        try store.saveServers(updated)
        servers = updated
        let d = updated[index]
        if enabled, loadable(d), let token = try Secrets.loadToken(for: id, in: secrets) {
            await catalog.add(try buildProvider(d, token: token))
            live.insert(id)
        } else {
            if enabled, loadable(d) { log.warning("server \(d.name, privacy: .public) enabled without a stored token; sign-in required") }
            await catalog.remove(id)
            live.remove(id)
        }
        statuses[id] = nil
        log.info("server \(d.name, privacy: .public) toggled, enabled: \(enabled)")
    }

    /// Checks a connection's health. A server that is not connected has no status.
    public func refreshStatus(_ id: ServerID) async {
        if let provider = try? await catalog.provider(id) {
            statuses[id] = await provider.status()
        } else {
            statuses[id] = nil
        }
        rebuild()
    }

    // MARK: Plex

    /// `nil` while the person has not approved the PIN yet. Once approved the
    /// account token is kept (to add servers later without a new PIN) and
    /// the servers the account can reach are offered.
    public func pollPlexPin(id: Int) async throws -> (account: PlexAccount, choices: [PlexServerChoice])? {
        let auth = try plexAuth()
        guard let account = try await auth.pollPin(id: id) else { return nil }
        let found = try await auth.discover(accountToken: account.token)
        try Secrets.store(account.token, key: Self.plexAccountKey, in: secrets)
        storePlexUserToken(account.userID, account.token)
        let choices = found.map {
            PlexServerChoice(machineID: $0.machineID, name: $0.name, owned: $0.owned, version: $0.version, url: $0.reachable.first)
        }
        return (account, choices)
    }

    /// The account of the plex.tv sign-in kept from a previous PIN.
    public func storedPlexAccount() async throws -> PlexAccount {
        guard let token = try Secrets.load(key: Self.plexAccountKey, in: secrets) else { throw FlickError.unauthorized }
        return try await plexAuth().account(token: token)
    }

    /// The plex.tv account token kept from the last sign-in, if any.
    func plexAccountToken() -> String? {
        do { return try Secrets.load(key: Self.plexAccountKey, in: secrets) } catch {
            log.warning("plex.tv account token unreadable: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Without it the person only loses Plex favourites.
    func storePlexUserToken(_ userID: String, _ token: String) {
        do {
            try Secrets.store(token, key: Self.plexUserKey(userID), in: secrets)
        } catch {
            log.warning("plex.tv token not stored, Plex favourites unavailable: \(String(describing: error), privacy: .public)")
        }
    }

    /// Connects the chosen Plex servers for `account`, each with the access
    /// token plex.tv gives for it.
    public func addPlexServers(machineIDs: [String], account: PlexAccount) async throws -> [ServerDescriptor] {
        // Before the connections, so their providers get the Watchlist.
        storePlexUserToken(account.userID, account.token)
        let user = UserProfile(id: account.userID, name: account.username, avatar: account.avatar)
        return try await registerPlex(token: account.token, user: user, homeMember: false) { machineIDs.contains($0.machineID) }
    }

    /// Connects a Plex Home member reached by a profile switch to the servers
    /// `keep` selects, with the access tokens plex.tv gives that member
    /// (`token` is the member's own). These connections are marked
    /// `homeMember` and do not join the profile still active (`attach: false`).
    func addPlexMemberServers(token: String, user: UserProfile, keep: (DiscoveredServer) -> Bool) async throws -> [ServerDescriptor] {
        try await registerPlex(token: token, user: user, homeMember: true, keep: keep)
    }

    /// Registers `user`'s connections to the Plex servers `keep` selects
    /// (port of `register_plex`): the account's own join the active profile,
    /// a Home member's do not.
    private func registerPlex(
        token: String, user: UserProfile, homeMember: Bool, keep: (DiscoveredServer) -> Bool
    ) async throws -> [ServerDescriptor] {
        var added: [ServerDescriptor] = []
        for server in try await plexAuth().discover(accountToken: token) where keep(server) {
            let base = try PlexAuth.requireReachable(server)
            var who = user
            who.isAdmin = server.owned
            let d = ServerDescriptor(
                id: ServerID(), kind: .plex, name: server.name, remoteID: server.machineID, baseURL: base,
                alternateURLs: Array(server.reachable.dropFirst()), version: server.version,
                user: who, homeMember: homeMember
            )
            added.append(try await register(d, token: server.accessToken, attach: !homeMember))
        }
        return added
    }

    // MARK: Jellyfin

    /// The connection a Jellyfin sign-in makes (port of `jellyfin_descriptor`).
    public static func jellyfinDescriptor(_ session: JellyfinSession) -> ServerDescriptor {
        ServerDescriptor(
            id: ServerID(), kind: .jellyfin, name: session.serverName, remoteID: session.serverID, baseURL: session.baseURL,
            version: session.version, user: UserProfile(id: session.userID, name: session.userName, isAdmin: session.isAdmin)
        )
    }
}
