import Foundation
import Observation
import OSLog
import FlickCore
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
    public private(set) var activeID: ProfileID?

    /// `profiles.json`: multi-user mode, profiles, last discovery.
    @ObservationIgnored private var config: ProfilesConfig
    /// Failed PIN attempts, per profile, for this run.
    @ObservationIgnored private var guards: [ProfileID: PinGuard] = [:]
    /// Failed PIN attempts on changes that could bypass PINs (turning
    /// multi-user off, changing mode), for this run.
    @ObservationIgnored private var configGuard = PinGuard()
    /// Connections whose server did not answer the last discovery.
    @ObservationIgnored var offline: Set<ServerID> = []
    /// Connections of protected Plex members plex.tv verified in this run.
    @ObservationIgnored var verifiedPlex: Set<ServerID> = []

    /// One PIN check at a time, like the desktop's guard lock held across
    /// the hash: guesses sent together cannot outrun the lockout.
    @ObservationIgnored private var checking = false
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []

    @ObservationIgnored private let store: Store
    @ObservationIgnored private let registry: ServerRegistry
    /// The shared settings, as `settings.json` holds them (no profile's prefs).
    @ObservationIgnored private let settings: () -> Settings
    /// What waits on servers (discovery) are timed with.
    @ObservationIgnored let clock: any Clock<Duration>
    @ObservationIgnored private let log = Logger(subsystem: "com.seoloon.flick", category: "provider")

    /// Installs the registry's profile hooks (which connections load, which
    /// ones the Servers screen lists, sign-ins and removals): create it
    /// before the registry's first `restore()`.
    public init(store: Store, registry: ServerRegistry, settings: @escaping () -> Settings, clock: any Clock<Duration> = ContinuousClock()) {
        self.store = store
        self.registry = registry
        self.settings = settings
        self.clock = clock
        config = store.loadProfiles()
        state = ProfilesState(enabled: false, mode: .serverUsers, askOnStartup: true, profiles: [], anyLocked: false)
        registry.setLoadable { [weak self] d in self?.loadableIDs().contains(d.id) ?? true }
        registry.setMembers { [weak self] d in self?.activeMembers()?.contains(d.id) ?? true }
        registry.onAttach = { [weak self] id throws(FlickError) in try self?.attachToActive(id) }
        registry.onRemove = { [weak self] id throws(FlickError) in try self?.connectionRemoved(id) }
        registry.onChange = { [weak self] in self?.refresh() }
        refresh()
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
        let before = config.profiles.count
        let out = Profiles.resolve(&config, servers: registry.descriptors) { PersonalSettings(settings: settings()) }
        if config.profiles.count != before {
            do { try save() } catch { log.warning("profiles not saved: \(error.message, privacy: .public)") }
        }
        return out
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
            let now = ContinuousClock.now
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
        let before = config
        let (wasEnabled, oldMode) = (before.enabled, before.mode)
        try await oneAtATime { () async throws(FlickError) in
            let now = ContinuousClock.now
            let (updated, error) = await Self.offMain(configGuard) { g throws(FlickError) in
                try PIN.authorizeConfigChangeGuarded(before, enabled: enabled, mode: mode, pin: pin, guard: &g, now: now)
            }
            configGuard = updated
            if let error { throw error }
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

    /// A removed connection leaves every profile.
    private func connectionRemoved(_ id: ServerID) throws(FlickError) {
        defer { refresh() }
        for i in config.profiles.indices {
            config.profiles[i].connections.removeAll { $0 == id }
            config.profiles[i].detached.removeAll { $0 == id }
        }
        try save()
    }
}
