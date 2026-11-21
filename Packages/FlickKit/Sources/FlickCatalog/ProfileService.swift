import Foundation
import Observation
import OSLog
import FlickCore
import FlickNet
import FlickProviders
import FlickStorage

/// What a profile edit changes; `nil` leaves a field as it is.
public struct ProfileEdit: Hashable, Sendable {
    /// Trimmed; an empty name is ignored.
    public var name: String?
    public var color: String?
    public var avatar: AvatarStyle?
    /// Modes A/C only (ignored for profiles made from server users).
    public var connections: [ServerID]?
    public var hidden: Bool?

    public init(name: String? = nil, color: String? = nil, avatar: AvatarStyle? = nil, connections: [ServerID]? = nil, hidden: Bool? = nil) {
        self.name = name
        self.color = color
        self.avatar = avatar
        self.connections = connections
        self.hidden = hidden
    }
}

/// What a profile switch could not do (the switch itself went through).
public struct SwitchOutcome: Hashable, Sendable {
    /// Servers of the profile that could not be connected, sorted, once each.
    public var failed: [String]

    public init(failed: [String]) {
        self.failed = failed
    }
}

/// Multi-user profiles: `profiles.json`, the active profile, PIN checks,
/// edits, merges and which connections the `ServerRegistry` loads. Port of
/// DESK `app/src/commands/profiles.rs` and of the profile part of
/// `app/src/state.rs`; the rules live in `Profiles` and `PIN` (FlickStorage),
/// this only wires them.
///
/// PINs are checked one at a time and hashed off the main actor: what the
/// service holds is copied before a hash and re-read after it, never kept
/// across the wait.
@MainActor @Observable
public final class ProfileService {
    /// What the picker and the Profiles settings show.
    public private(set) var state: ProfilesState
    /// The profile in use (multi-user on); `nil` until someone is picked.
    public private(set) var activeID: ProfileID? {
        didSet { filters = nil }
    }

    /// `profiles.json`: multi-user mode, profiles, last discovery.
    @ObservationIgnored private var config: ProfilesConfig {
        didSet { filters = nil }
    }
    /// Failed PIN attempts, per profile, for this run.
    @ObservationIgnored private var guards: [ProfileID: PinGuard] = [:]
    /// Failed PIN attempts on changes that could bypass PINs (turning
    /// multi-user off, changing mode), for this run.
    @ObservationIgnored private var configGuard = PinGuard()
    /// Connections whose server did not answer the last discovery.
    @ObservationIgnored var offline: Set<ServerID> = []
    /// Connections of protected Plex members plex.tv verified in this run.
    @ObservationIgnored var verifiedPlex: Set<ServerID> = [] {
        didSet { filters = nil }
    }

    /// What the registry's filters read: computed once, dropped when the
    /// profiles, the active profile, the Plex checks or the stored
    /// connections (`ServerRegistry.revision`) change. Views list the
    /// connections on every render; that must not resolve profiles each time.
    private struct Filters {
        var revision: Int
        var loadable: Set<ServerID>
        /// `nil` = multi-user off (every connection is a member).
        var members: Set<ServerID>?
    }
    @ObservationIgnored private var filters: Filters?

    /// One profile switch at a time (`profBusy`).
    @ObservationIgnored private var switching = false

    /// One PIN check at a time, like the desktop's guard lock held across
    /// the hash: guesses sent together cannot outrun the lockout.
    @ObservationIgnored private var checking = false
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []

    @ObservationIgnored private let store: Store
    @ObservationIgnored private let registry: ServerRegistry
    /// The shared settings, as `settings.json` holds them (no profile's prefs).
    @ObservationIgnored private let settings: () -> Settings
    /// What waits on servers (discovery) and PIN lockouts are timed with.
    @ObservationIgnored let clock: any Clock<Duration>
    /// `clock`'s now, as the instants `PinGuard` counts in.
    @ObservationIgnored private let now: () -> ContinuousClock.Instant
    @ObservationIgnored private let log = Logger(subsystem: "com.seoloon.flick", category: "provider")

    /// Installs the registry's profile hooks (which connections load, which
    /// ones the Servers screen lists, sign-ins and removals): create it
    /// before the registry's first `restore()`.
    public init(store: Store, registry: ServerRegistry, settings: @escaping () -> Settings, clock: any Clock<Duration> = ContinuousClock()) {
        self.store = store
        self.registry = registry
        self.settings = settings
        self.clock = clock
        now = Self.instants(of: clock)
        config = store.loadProfiles()
        state = ProfilesState(enabled: false, mode: .serverUsers, askOnStartup: true, profiles: [], anyLocked: false)
        registry.setLoadable { [weak self] d in self?.currentFilters().loadable.contains(d.id) ?? true }
        registry.setMembers { [weak self] d in self?.currentFilters().members?.contains(d.id) ?? true }
        registry.onAttach = { [weak self] id throws(FlickError) in try self?.attachToActive(id) }
        registry.onRemove = { [weak self] id, gone throws(FlickError) in try self?.connectionRemoved(id, gone) }
        registry.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    /// Reads `clock` as `ContinuousClock` instants: lockouts move with an
    /// injected clock.
    private static func instants<C: Clock>(of clock: C) -> () -> ContinuousClock.Instant where C.Duration == Duration {
        let (base, start) = (ContinuousClock.now, clock.now)
        return { base + start.duration(to: clock.now) }
    }

    /// The first profile of modes A/C (D3): the account's first name on
    /// macOS, "Me" where the device name is generic.
    static var firstProfileName: String {
        #if os(macOS)
        if let word = ProcessInfo.processInfo.fullUserName.split(whereSeparator: \.isWhitespace).first {
            return String(word)
        }
        let short = NSUserName()
        return short.isEmpty ? "Me" : short
        #else
        "Me"
        #endif
    }

    // MARK: State

    private static func notFound() -> FlickError {
        .notFound(FlickCode.profNotFound.tag("This profile no longer exists."))
    }

    /// Recomputes `state` (`profiles_state`).
    private func refresh() {
        let resolved = config.enabled ? resolved() : []
        let next = ProfilesState(
            enabled: config.enabled, mode: config.mode, askOnStartup: config.askOnStartup, active: activeID,
            profiles: resolved.map { Profiles.card($0, offline: offline) },
            anyLocked: config.profiles.contains { $0.pin != nil })
        if next != state { state = next }
    }

    /// The profiles of the current mode. Derived profiles appearing for the
    /// first time are saved.
    private func resolved() -> [Profiles.Resolved] {
        var next = config
        let out = Profiles.resolve(&next, servers: registry.descriptors) { PersonalSettings(settings: settings()) }
        if next.profiles.count != config.profiles.count {
            config = next
            do { try save() } catch { log.warning("profiles not saved: \(error.message, privacy: .public)") }
        }
        return out
    }

    /// The profile's server picture, when its style is "server" and one of
    /// its accounts has one; `nil` = initials.
    public func avatarURL(for id: ProfileID) -> URL? {
        resolved(id).flatMap(Profiles.avatar(of:))
    }

    private func resolved(_ id: ProfileID) -> Profiles.Resolved? {
        resolved().first { $0.profile.id == id }
    }

    /// Connections the catalogue should hold: `nil` = all (multi-user off),
    /// empty = nobody picked yet.
    private func activeConnections() -> Set<ServerID>? {
        guard config.enabled else { return nil }
        guard let id = activeID else { return [] }
        return Set(resolved(id).map(Profiles.connections(of:)) ?? [])
    }

    /// Connections the active profile owns, turned-off ones included: `nil`
    /// = multi-user off (all of them), empty = nobody picked yet.
    private func activeMembers() -> Set<ServerID>? {
        guard config.enabled else { return nil }
        guard let id = activeID else { return [] }
        return Set(resolved(id)?.accounts.compactMap(\.connection?.id) ?? [])
    }

    /// Connections the catalogue may hold now: the active profile's (all of
    /// them with multi-user off), minus protected Plex users plex.tv has not
    /// checked in this run.
    private func loadableIDs() -> Set<ServerID> {
        Set(Profiles.loadable(
            servers: registry.descriptors, discovered: config.discovered, wanted: activeConnections(),
            verified: verifiedPlex, multiUser: config.enabled))
    }

    private func currentFilters() -> Filters {
        if let filters, filters.revision == registry.revision { return filters }
        let fresh = Filters(revision: registry.revision, loadable: loadableIDs(), members: activeMembers())
        filters = fresh
        return fresh
    }

    private func save() throws(FlickError) {
        do { try store.saveProfiles(config) } catch {
            throw (error as? FlickError) ?? .storage(FlickCode.stoFile.tag("Flick could not save its profiles (\(error))."))
        }
    }

    private func updateProfile(_ id: ProfileID, _ change: (inout Profile) -> Void) throws(FlickError) {
        guard let index = config.profiles.firstIndex(where: { $0.id == id }) else { throw Self.notFound() }
        change(&config.profiles[index])
        try save()
    }

    // MARK: PINs

    /// Runs `body` once every PIN check sent before it is done.
    private func oneAtATime<T>(_ body: () async throws(FlickError) -> T) async throws(FlickError) -> T {
        if checking {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            checking = true
        }
        defer {
            if waiting.isEmpty { checking = false } else { waiting.removeFirst().resume() }
        }
        return try await body()
    }

    /// Runs a PIN rule off the main actor on a copy of `start`; returns the
    /// guard as it left it and the rule's error, if any.
    private static func offMain(
        _ start: PinGuard, _ rule: @escaping @Sendable (inout PinGuard) throws(FlickError) -> Void
    ) async -> (PinGuard, FlickError?) {
        await Task.detached {
            var guardState = start
            do throws(FlickError) {
                try rule(&guardState)
                return (guardState, nil)
            } catch {
                return (guardState, error)
            }
        }.value
    }

    /// Checks `pin` against the profile's PIN (open profiles pass). Every
    /// entry point counts in the same per-profile guard; `nil` (nothing
    /// typed) is never an attempt.
    public func checkPIN(_ id: ProfileID, _ pin: String?) async throws(FlickError) {
        try await oneAtATime { () async throws(FlickError) in
            guard let profile = config.profiles.first(where: { $0.id == id }) else { throw Self.notFound() }
            guard let hash = profile.pin else { return }
            let now = now()
            let (updated, error) = await Self.offMain(guards[id] ?? PinGuard()) { g throws(FlickError) in
                try PIN.checkPIN(hash: hash, given: pin, guard: &g, now: now)
            }
            guards[id] = updated
            if let error { throw error }
        }
    }

    // MARK: Mode

    /// Turns multi-user on or off, changes where profiles come from and
    /// whether the picker shows at startup (`profiles_configure`). Turning
    /// it off or changing mode needs one protected profile's PIN.
    public func configure(enabled: Bool, mode: ProfileMode, askOnStartup: Bool, pin: String?) async throws(FlickError) {
        defer { refresh() }
        // Read behind the checks sent before this one: they may change the mode.
        let (wasEnabled, oldMode) = try await oneAtATime { () async throws(FlickError) -> (Bool, ProfileMode) in
            let before = config
            let now = now()
            let (updated, error) = await Self.offMain(configGuard) { g throws(FlickError) in
                try PIN.authorizeConfigChangeGuarded(before, enabled: enabled, mode: mode, pin: pin, guard: &g, now: now)
            }
            configGuard = updated
            if let error { throw error }
            return (before.enabled, before.mode)
        }
        config.enabled = enabled
        config.mode = mode
        config.askOnStartup = askOnStartup
        // Modes A/C start with one profile holding what is configured today.
        if enabled, mode != .serverUsers, !config.profiles.contains(where: { $0.origin == .manual }) {
            var first = Profile(name: Self.firstProfileName, color: Profiles.colors[0], origin: .manual, prefs: PersonalSettings(settings: settings()))
            first.connections = registry.descriptors.map(\.id)
            config.profiles.append(first)
        }
        try save()
        if enabled != wasEnabled || mode != oldMode {
            // Plex PINs are checked again for whoever is picked next.
            verifiedPlex = []
        }
        if !enabled {
            activeID = nil
            await registry.restore()
        } else if !wasEnabled || mode != oldMode {
            // Keep the person where they are: enter the profile holding what is loaded.
            let loaded = Set(registry.entries.filter(\.connected).map(\.server.id))
            if let id = Profiles.bestMatch(resolved(), loaded: loaded) {
                _ = try await activate(id)
            } else {
                // Nobody picked yet: shared settings, nothing loaded until the picker.
                activeID = nil
                await registry.restore()
            }
        }
    }

    // MARK: Editing

    /// A new hand-made profile with the shared personal settings (`profile_create`).
    public func create(name: String, color: String) throws(FlickError) -> ProfileID {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw .invalid(FlickCode.profName.tag("A profile needs a name.")) }
        defer { refresh() }
        let profile = Profile(name: name, color: color, origin: .manual, prefs: PersonalSettings(settings: settings()))
        config.profiles.append(profile)
        try save()
        return profile.id
    }

    /// `ownerPin`: linking a connection that another PIN-protected profile
    /// uses (modes A/C) needs that profile's PIN.
    public func update(_ id: ProfileID, edit: ProfileEdit, pin: String?, ownerPin: String?) async throws(FlickError) {
        defer { refresh() }
        try await checkPIN(id, pin)
        if let next = edit.connections {
            for owner in Profiles.lockedOwners(config.profiles, id: id, next: next) {
                try await checkPIN(owner, ownerPin)
            }
        }
        var reload = false
        try updateProfile(id) { p in
            if let name = edit.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { p.name = name }
            if let color = edit.color { p.color = color }
            if let avatar = edit.avatar { p.avatar = avatar }
            if let hidden = edit.hidden { p.hidden = hidden }
            if let connections = edit.connections, p.origin == .manual {
                p.connections = connections
                reload = true
            }
        }
        if reload, activeID == id { await registry.restore() }
    }

    /// Protects (`next`), changes or removes (`nil`) a profile's PIN.
    public func setPIN(_ id: ProfileID, current: String?, next: String?) async throws(FlickError) {
        defer { refresh() }
        try await checkPIN(id, current)
        var hash: String?
        if let next {
            let made = await Task.detached { () -> Result<String, FlickError> in
                do throws(FlickError) { return .success(try PIN.hash(next)) } catch { return .failure(error) }
            }.value
            hash = try made.get()
        }
        try updateProfile(id) { $0.pin = hash }
    }

    /// Mode B: takes a connection out of this person's group (it forms its own).
    public func detach(_ id: ProfileID, connection: ServerID, pin: String?) async throws(FlickError) {
        defer { refresh() }
        try await checkPIN(id, pin)
        let owns = resolved(id)?.accounts.contains { $0.connection?.id == connection } ?? false
        guard owns else { throw .invalid(FlickCode.profAccount.tag("That account is not part of this profile.")) }
        try updateProfile(id) { p in
            if !p.detached.contains(connection) { p.detached.append(connection) }
        }
        if activeID == id { await registry.restore() }
    }

    /// Mode B: folds `from` into `into` (same person under two names). Both
    /// need their PIN if they have one. `from` leaves the picker; its
    /// settings and PIN are kept for `unmerge`.
    public func merge(from: ProfileID, into: ProfileID, pin: String?, intoPin: String?) async throws(FlickError) {
        guard from != into else { throw .invalid(FlickCode.profMergeSelf.tag("A profile cannot be merged with itself.")) }
        defer { refresh() }
        try await checkPIN(from, pin)
        try await checkPIN(into, intoPin)
        func key(_ id: ProfileID) -> String? {
            guard case let .derived(key)? = config.profiles.first(where: { $0.id == id })?.origin else { return nil }
            return key
        }
        guard let fromKey = key(from), key(into) != nil,
              let fromIndex = config.profiles.firstIndex(where: { $0.id == from }),
              let intoIndex = config.profiles.firstIndex(where: { $0.id == into })
        else { throw .invalid(FlickCode.profMergeKind.tag("Only profiles made from server users can be merged.")) }
        // Everything folded into `from` moves along, so merging stays transitive.
        let folded = config.profiles[fromIndex].merged + [fromKey]
        config.profiles[fromIndex].merged = []
        for k in folded where !config.profiles[intoIndex].merged.contains(k) {
            config.profiles[intoIndex].merged.append(k)
        }
        if config.lastProfile == from { config.lastProfile = into }
        try save()
        if activeID == from { activeID = into }
        if activeID == into { await registry.restore() }
    }

    /// Undoes every manual merge into `id`: the folded people come back as their own profiles.
    public func unmerge(_ id: ProfileID, pin: String?) async throws(FlickError) {
        defer { refresh() }
        try await checkPIN(id, pin)
        try updateProfile(id) { $0.merged = [] }
        if activeID == id { await registry.restore() }
    }

    /// Deletes a hand-made profile. Returns its connections no other
    /// hand-made profile uses (the app offers to remove them).
    public func delete(_ id: ProfileID, pin: String?) async throws(FlickError) -> [ServerID] {
        defer { refresh() }
        try await checkPIN(id, pin)
        guard let index = config.profiles.firstIndex(where: { $0.id == id }) else { throw Self.notFound() }
        guard config.profiles[index].origin == .manual else {
            throw .invalid(FlickCode.profHideOnly.tag("Profiles made from server users are hidden, not deleted. Hide it instead."))
        }
        let removed = config.profiles.remove(at: index)
        if config.lastProfile == id { config.lastProfile = nil }
        try save()
        let used = Set(config.profiles.filter { $0.origin == .manual }.flatMap(\.connections))
        if activeID == id {
            activeID = nil
            await registry.restore()
        }
        return removed.connections.filter { !used.contains($0) }
    }

    // MARK: Activation

    /// Makes `id` the active profile: its preferences (`effectiveSettings`),
    /// its connections. Returns the names of connections that could not be
    /// loaded.
    public func activate(_ id: ProfileID) async throws(FlickError) -> [String] {
        defer { refresh() }
        guard let r = resolved(id) else { throw Self.notFound() }
        activeID = id
        config.lastProfile = id
        // Best effort: only the next start's resume depends on it.
        do { try save() } catch { log.warning("last profile not saved: \(error.message, privacy: .public)") }
        await registry.restore()
        let live = Set(registry.entries.filter(\.connected).map(\.server.id))
        log.info("profile \(r.profile.name, privacy: .public) active")
        return r.accounts.compactMap(\.connection).filter { !$0.disabled && !live.contains($0.id) }.map(\.name)
    }

    /// Multi-user on, picker not wanted at startup: resumes the last profile
    /// when nothing has to be typed. Returns whether a profile was activated.
    public func resumeLastProfile() async -> Bool {
        guard config.enabled, !config.askOnStartup, let id = config.lastProfile, let r = resolved(id) else { return false }
        let needsTyping = r.profile.pin != nil || r.accounts.contains { $0.discovered?.protected == true }
        if needsTyping { return false }
        do {
            _ = try await activate(id)
            return true
        } catch {
            log.warning("last profile not resumed: \(error.message, privacy: .public)")
            return false
        }
    }

    // MARK: Discovery

    /// Per server: a slow one never holds the picker.
    static let discoveryTimeout: Duration = .seconds(3)

    /// Lists server users (mode B): Jellyfin sign-in screens and the Plex
    /// Home, Jellyfin and Plex together, each physical server asked once. A
    /// server that does not answer in time keeps its last list and shows
    /// offline (`profiles_discover`).
    public func discover() async -> ProfilesState {
        let servers = registry.descriptors
        let previous = config.discovered
        var seen = Set<String>()
        let jellyfins = servers.filter { $0.kind == .jellyfin && seen.insert($0.remoteID).inserted }
        seen = []
        let plexes = servers.filter { $0.kind == .plex && seen.insert($0.remoteID).inserted }
        // No token is treated like a failed probe: the last list is kept and
        // the group shows offline, rather than silently dropping (and losing
        // the `protected` flag of) every Plex Home member.
        let plexToken = plexes.isEmpty ? nil : registry.plexAccountToken()
        let jellyfin = try? registry.jellyfinAuth()
        let plex = try? registry.plexAuth()
        let (timeout, clock) = (Self.discoveryTimeout, clock)

        async let jellyfinLists = Self.inParallel(jellyfins.map(\.baseURL)) { base in
            await Self.within(timeout, on: clock) { () async throws(FlickError) -> [JellyfinPublicUser] in
                guard let jellyfin else { throw .unauthorized }
                return try await jellyfin.publicUsers(base: base)
            }
        }
        async let plexMembers: [HomeMember]? = {
            guard let plexToken, let plex else { return nil }
            return await Self.within(timeout, on: clock) { () async throws(FlickError) -> [HomeMember] in
                try await plex.homeUsers(accountToken: plexToken)
            }
        }()
        let (lists, members) = await (jellyfinLists, plexMembers)
        // The picker went away before the answers (its task is cancelled):
        // the probes were cut short, not unanswered. Nothing is written.
        guard !Task.isCancelled else { return state }

        var found: [DiscoveredUser] = []
        var offline: Set<ServerID> = []
        var kept: Set<ServerID> = []
        for (home, users) in zip(jellyfins, lists) {
            guard let users else {
                log.info("user discovery failed on \(home.name, privacy: .public); keeping the last list")
                kept.insert(home.id)
                offline.formUnion(servers.filter { $0.kind == home.kind && $0.remoteID == home.remoteID }.map(\.id))
                continue
            }
            found += users.map { u in
                DiscoveredUser(
                    server: home.id, kind: .jellyfin, remoteUserID: u.id, name: u.name, avatar: u.avatar,
                    hasPassword: u.hasPassword, protected: false)
            }
        }
        if !plexes.isEmpty {
            if let members {
                for home in plexes {
                    found += members.map { m in
                        DiscoveredUser(
                            server: home.id, kind: .plex, remoteUserID: m.id, switchID: m.uuid, name: m.name, avatar: m.avatar,
                            hasPassword: false, protected: m.protected)
                    }
                }
            } else {
                log.info("Plex Home discovery failed; keeping the last list")
                kept.formUnion(plexes.map(\.id))
                let machines = Set(plexes.map(\.remoteID))
                offline.formUnion(servers.filter { $0.kind == .plex && machines.contains($0.remoteID) }.map(\.id))
            }
        }

        config.discovered = found + previous.filter { kept.contains($0.server) }
        do { try save() } catch { log.warning("discovered users not saved: \(error.message, privacy: .public)") }
        self.offline = offline
        refresh()
        return state
    }

    /// `body`'s answer, or `nil` when it fails or `timeout` passes first (it
    /// is then cancelled).
    nonisolated private static func within<T: Sendable>(
        _ timeout: Duration, on clock: any Clock<Duration>, _ body: @escaping @Sendable () async throws(FlickError) -> T
    ) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { try? await body() }
            group.addTask {
                try? await clock.sleep(for: timeout)
                return nil
            }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }

    /// `body` on every input at once, answers in input order.
    nonisolated private static func inParallel<Input: Sendable, Output: Sendable>(
        _ inputs: [Input], _ body: @escaping @Sendable (Input) async -> Output
    ) async -> [Output] {
        await withTaskGroup(of: (Int, Output).self) { group in
            for (i, input) in inputs.enumerated() {
                group.addTask { (i, await body(input)) }
            }
            var out = [Output?](repeating: nil, count: inputs.count)
            for await (i, value) in group { out[i] = value }
            return out.compactMap { $0 }
        }
    }

    // MARK: Switching

    /// Switches to `id` (`profile_switch`): its PIN, then whatever its
    /// accounts need first, then `activate`. Plex Home members not signed in
    /// yet, and protected ones every time, go through plex.tv (`plexPin` is
    /// their Plex PIN); Jellyfin users without a password sign in with an
    /// empty one. One switch at a time.
    public func switchTo(_ id: ProfileID, pin: String?, plexPin: String?) async throws(FlickError) -> SwitchOutcome {
        guard !switching else { throw .invalid(FlickCode.profBusy.tag("A profile switch is already in progress.")) }
        switching = true
        defer {
            switching = false
            refresh()
        }
        try await checkPIN(id, pin)
        guard let resolved = resolved(id) else { throw Self.notFound() }
        let configuredPlex = Set(registry.descriptors.filter { $0.kind == .plex }.map(\.remoteID))
        var failed: [String] = []
        // The Plex PIN is asked at every change: what the previous profile had
        // verified is replaced (not merged) once this switch goes through.
        var verified: Set<ServerID> = []

        for account in resolved.accounts {
            guard let user = account.discovered else { continue }
            switch user.kind {
            // Plex Home: members not signed in yet, and protected ones every
            // time (plex.tv checks their PIN; unverified ones never load, see
            // `Profiles.loadable`).
            case .plex where account.connection == nil || user.protected:
                guard let uuid = user.switchID else {
                    if user.protected { failed.append(account.serverName) }
                    continue
                }
                var memberPin: String?
                if user.protected {
                    // Skipped: unavailable, and plex.tv is not asked.
                    guard let plexPin else {
                        failed.append(account.serverName)
                        continue
                    }
                    memberPin = plexPin
                }
                guard let token = registry.plexAccountToken(), let auth = try? registry.plexAuth() else {
                    failed.append(account.serverName)
                    continue
                }
                let memberToken: String
                do {
                    memberToken = try await auth.switchUser(accountToken: token, uuid: uuid, pin: memberPin)
                } catch {
                    // plex.tv refuses the switch: a wrong PIN, unless the
                    // account's own sign-in has expired.
                    if user.protected, error == .unauthorized || Self.isForbidden(error) {
                        do {
                            _ = try await auth.account(token: token)
                        } catch {
                            log.warning("plex.tv sign-in expired (\(account.serverName, privacy: .public)): \(error.message, privacy: .public)")
                            failed.append(account.serverName)
                            continue
                        }
                        throw .wrongPin
                    }
                    log.warning("Plex switch failed (\(account.serverName, privacy: .public)): \(error.message, privacy: .public)")
                    failed.append(account.serverName)
                    continue
                }
                if let connection = account.connection { verified.insert(connection.id) }
                registry.storePlexUserToken(user.remoteUserID, memberToken)
                let who = UserProfile(id: user.remoteUserID, name: user.name, avatar: user.avatar)
                do {
                    let added = try await registry.addPlexMemberServers(token: memberToken, user: who) { configuredPlex.contains($0.machineID) }
                    verified.formUnion(added.map(\.id))
                } catch {
                    log.warning("Plex member not connected (\(account.serverName, privacy: .public)): \(Self.describe(error), privacy: .public)")
                    failed.append(account.serverName)
                }
            // Jellyfin users without a password sign in on first use.
            case .jellyfin where account.connection == nil && !user.hasPassword:
                let session: JellyfinSession
                do {
                    session = try await registry.jellyfinAuth().login(base: account.baseURL, username: user.name, password: "")
                } catch {
                    log.warning("Jellyfin sign-in failed (\(account.serverName, privacy: .public)): \(Self.describe(error), privacy: .public)")
                    failed.append(account.serverName)
                    continue
                }
                do {
                    try await registry.register(ServerRegistry.jellyfinDescriptor(session), token: session.token, attach: false)
                } catch {
                    throw (error as? FlickError) ?? .storage(FlickCode.stoFile.tag("Flick could not keep the connection (\(error))."))
                }
            default:
                break
            }
        }

        verifiedPlex = verified
        failed += try await activate(id)
        return SwitchOutcome(failed: Array(Set(failed)).sorted())
    }

    private static func isForbidden(_ error: FlickError) -> Bool {
        if case .forbidden = error { true } else { false }
    }

    private static func describe(_ error: any Error) -> String {
        (error as? FlickError)?.message ?? Redact.tokens(String(describing: error))
    }

    // MARK: Settings

    /// The shared settings with the active profile's personal ones.
    public var effectiveSettings: Settings {
        var effective = settings()
        if config.enabled, let id = activeID, let profile = config.profiles.first(where: { $0.id == id }) {
            profile.prefs.apply(to: &effective)
        }
        return effective
    }

    /// The active profile's personal settings (subtitles, audio languages,
    /// autoplay). Nobody active: nothing to keep.
    public func updatePrefs(_ prefs: PersonalSettings) {
        guard config.enabled, let id = activeID else { return }
        do { try updateProfile(id) { $0.prefs = prefs } } catch {
            log.warning("profile settings not saved: \(error.message, privacy: .public)")
        }
    }

    /// Saves settings edited in the app (`settings_set`): with a profile
    /// active, its part goes to the profile and the rest to the shared
    /// `settings.json`.
    public func saveSettings(_ effective: Settings) throws(FlickError) {
        func saveShared(_ shared: Settings) throws(FlickError) {
            do { try store.saveSettings(shared) } catch {
                throw (error as? FlickError) ?? .storage(FlickCode.stoFile.tag("Flick could not save its settings (\(error))."))
            }
        }
        guard config.enabled, let id = activeID else {
            try saveShared(effective)
            return
        }
        let (shared, prefs) = splitSettings(effective: effective, base: settings())
        try saveShared(shared)
        try updateProfile(id) { $0.prefs = prefs }
    }

    // MARK: Registry hooks

    /// Modes A/C: a connection added while a profile is active belongs to
    /// it, unless another PIN-protected profile already uses it (linking
    /// that one asks the owner's PIN, from the profile sheet).
    private func attachToActive(_ id: ServerID) throws(FlickError) {
        guard config.enabled, config.mode != .serverUsers, let active = activeID else { return }
        if !Profiles.lockedOwners(config.profiles, id: active, next: [id]).isEmpty {
            log.info("connection belongs to a protected profile; link it from the profile sheet")
            return
        }
        try updateProfile(active) { p in
            if p.origin == .manual, !p.connections.contains(id) { p.connections.append(id) }
        }
    }

    /// A removed connection leaves every profile. The users discovered
    /// through it move onto another connection to the same physical server
    /// (the one discovery would pick), so a protected Plex Home member stays
    /// recognised, and gated, on the connections that are left; they go
    /// only with the server's last connection.
    private func connectionRemoved(_ id: ServerID, _ gone: ServerDescriptor?) throws(FlickError) {
        defer { refresh() }
        for i in config.profiles.indices {
            config.profiles[i].connections.removeAll { $0 == id }
            config.profiles[i].detached.removeAll { $0 == id }
        }
        let heir = gone.flatMap { g in
            registry.descriptors.first { $0.id != id && $0.kind == g.kind && $0.remoteID == g.remoteID }
        }
        config.discovered = config.discovered.compactMap { u in
            guard u.server == id else { return u }
            guard let heir, heir.kind == u.kind else { return nil }
            var moved = u
            moved.server = heir.id
            return moved
        }
        try save()
    }
}
