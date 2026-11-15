import Foundation
import Observation
import OSLog
import FlickCore
import FlickNet
import FlickStorage
import FlickCatalog

/// A short message shown at the bottom of the screen (the desktop's toasts).
struct Toast: Identifiable, Equatable, Sendable {
    let id = UUID()
    var message: String
}

/// What the item menu toggles.
enum ItemFlag: Sendable { case played, favorite }

/// Watched / favourite as the person last set them from the app: a patch
/// merged field by field over fresh data, so progress read later (another
/// device, a reload) still shows. Port of `Override` in `lib/itemMenu.ts`:
/// `positionMs` is only set when watched was toggled (it clears the resume point).
struct FlagOverride: Hashable, Sendable {
    var played: Bool?
    var positionMs: Int?
    var favorite: Bool?

    /// The patch that flips `flag` of `user`.
    static func toggling(_ flag: ItemFlag, of user: UserState) -> FlagOverride {
        switch flag {
        case .played: FlagOverride(played: !user.played, positionMs: 0)
        case .favorite: FlagOverride(favorite: !user.favorite)
        }
    }

    /// `user` with the fields this patch sets.
    func applied(to user: UserState) -> UserState {
        var user = user
        if let played { user.played = played }
        if let positionMs { user.positionMs = positionMs }
        if let favorite { user.favorite = favorite }
        return user
    }

    /// This patch, then `newer` over it.
    func merging(_ newer: FlagOverride) -> FlagOverride {
        FlagOverride(played: newer.played ?? played, positionMs: newer.positionMs ?? positionMs, favorite: newer.favorite ?? favorite)
    }
}

/// The app's state, built once at launch from the real files: settings,
/// servers, catalogue, artwork and ambience, shared by every window. Each
/// window has its own `Router` (`RootView`). `RootView` injects both.
@MainActor @Observable
public final class AppModel {
    public let store: Store
    /// Saved on every change, then applied (network policy, cache TTL, artwork cache size).
    public var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            save()
            if !reverting { apply(from: oldValue) }
        }
    }
    public let registry: ServerRegistry
    public let catalog: Catalog
    public let images: ImageLoader
    public let ambient: AmbientState

    /// Every server's libraries: Movies and TV Shows only show when one exists.
    public private(set) var libraries: [ServerLibraries] = []
    /// The message on screen, if any.
    private(set) var toast: Toast?
    /// Watched / favourite as the person last left them, so every card
    /// showing an item updates at once (`lib/itemMenu.ts` overrides).
    private(set) var overrides: [ItemRef: FlagOverride] = [:]
    /// Bumped whenever what the servers hold for the person changes from the
    /// app (a toggle; in chantier 2, a playback report): Home, which stays
    /// alive under a title's page, reads again (the desktop invalidates
    /// `["home"]` and `["favorites"]`). Part of `homeKey`.
    private(set) var homeGeneration = 0

    @ObservationIgnored let imageCache: ImageCache
    @ObservationIgnored private var started = false
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var applying: Task<Void, Never>?
    /// The network policy the live `HTTPClient` was built from: what the UI must show.
    @ObservationIgnored private var appliedNetwork: NetworkSettings
    @ObservationIgnored private var reverting = false
    @ObservationIgnored private let log = Logger(subsystem: "com.seoloon.flick", category: "app")

    /// Builds everything under `paths`. A broken cache database or image
    /// folder degrades to memory / temporary storage instead of failing.
    /// `makeProvider` replaces the real Jellyfin/Plex providers (tests).
    public init(paths: Paths, secrets: any SecretsBackend = KeychainBackend(), makeProvider: ServerRegistry.MakeProvider? = nil) throws {
        let store = try Store(paths: paths)
        var settings = store.loadSettings()
        let log = Logger(subsystem: "com.seoloon.flick", category: "app")

        let http: HTTPClient
        do { http = try HTTPClient(settings: settings.network) } catch {
            log.error("network settings rejected, using defaults: \(error.message, privacy: .public)")
            http = try HTTPClient(settings: NetworkSettings())
            // The settings show the policy that is really in force.
            settings.network = NetworkSettings()
        }
        let metadata: MetadataCache
        do { metadata = try MetadataCache(path: paths.cacheDatabase) } catch {
            log.error("metadata cache unavailable, keeping it in memory: \(String(describing: error), privacy: .public)")
            metadata = try MetadataCache(path: nil)
        }
        let maxBytes = settings.cache.imageCacheMib << 20
        let imageCache: ImageCache
        do { imageCache = try ImageCache(directory: paths.images, maxBytes: maxBytes) } catch {
            log.error("artwork cache unavailable, using a temporary folder: \(String(describing: error), privacy: .public)")
            imageCache = try ImageCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("FlickImages"), maxBytes: maxBytes)
        }
        let catalog = Catalog(cache: metadata, ttlSecs: settings.cache.metadataTTLSecs)
        let images = ImageLoader(cache: imageCache, catalog: catalog, http: http)

        self.store = store
        self.appliedNetwork = settings.network
        self.settings = settings
        self.imageCache = imageCache
        self.catalog = catalog
        self.images = images
        self.registry = ServerRegistry(store: store, secrets: secrets, catalog: catalog, http: http, version: Self.version, makeProvider: makeProvider)
        self.ambient = AmbientState(images: images)
    }

    /// The model of the running app (one per process: every window shares
    /// the same servers and caches).
    public static let shared: AppModel = launch()

    /// The platform's folders (`Paths.standard`), else a temporary folder,
    /// said on screen (never a crash at launch).
    static func launch() -> AppModel {
        #if DEBUG
        // Demo launches (`-FlickDemo…`) run over a throwaway folder and an
        // in-memory credential store: they never read or write the real
        // settings, servers or Keychain.
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-FlickDemo") }) {
            let tmp = Paths(root: FileManager.default.temporaryDirectory.appendingPathComponent("Flick-Demo-\(UUID().uuidString)"))
            // Never fall through to the real files.
            do { return try AppModel(paths: tmp, secrets: MemoryBackend()) } catch { fatalError("Demo store unusable: \(error)") }
        }
        #endif
        do {
            let paths = try Paths.standard()
            paths.removeLegacyCaches()
            return try AppModel(paths: paths)
        } catch {
            Logger(subsystem: "com.seoloon.flick", category: "app")
                .fault("storage unusable, running from a temporary folder: \(String(describing: error), privacy: .public)")
            let tmp = Paths(root: FileManager.default.temporaryDirectory.appendingPathComponent("Flick-\(UUID().uuidString)"))
            let model: AppModel
            do { model = try AppModel(paths: tmp) } catch { fatalError("Flick cannot create its files: \(error)") }
            model.show("Flick cannot save to this device: your settings and servers last until it closes.")
            return model
        }
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    /// True once the stored servers are connected (`start()`): Home,
    /// Libraries and Search load only then, or an empty catalogue would read
    /// as "nothing here". Part of their task ids.
    var ready: Bool { registry.restored }

    /// Connects the stored servers, then loads what navigation needs. Once.
    public func start() async {
        guard !started else { return }
        started = true
        await registry.restore()
        await reloadLibraries()
    }

    /// After servers change (added, removed, turned on or off).
    public func reloadLibraries() async {
        libraries = await catalog.libraries().data
    }

    var navItems: [NavItem] { NavItems.items(libraries: libraries, servers: registry.entries) }

    /// The servers that answer, as a value: a screen reloads when it changes.
    var serversKey: [String] { registry.entries.map { "\($0.server.id)-\($0.connected)" } }

    /// What a screen's content depends on: its `.task(id:)`.
    struct LoadKey: Hashable, Sendable {
        var ready: Bool
        var servers: [String]
        var generation = 0
    }

    /// Home's task id: readiness, the servers, and what was changed from the app since.
    var homeKey: LoadKey { LoadKey(ready: ready, servers: serversKey, generation: homeGeneration) }

    /// Libraries' task id: readiness and the servers.
    var librariesKey: LoadKey { LoadKey(ready: ready, servers: serversKey) }

    // MARK: Settings

    private func save() {
        do { try store.saveSettings(settings) } catch {
            log.error("settings not saved: \(String(describing: error), privacy: .public)")
            show("Your settings could not be saved.")
        }
    }

    /// Pushes the cache settings to the actors in order: each change waits
    /// for the previous one, so the last value always wins.
    private func apply(from old: Settings) {
        let cache = settings.cache
        // A rejected policy (an unusable proxy) is reverted and the person is told why.
        var client: HTTPClient?
        if settings.network != old.network {
            do {
                client = try HTTPClient(settings: settings.network)
                appliedNetwork = settings.network
            } catch {
                // Fail closed: the settings go back to the policy in force, so the
                // UI never shows a stricter policy than the client really has.
                log.error("network settings rejected: \(error.message, privacy: .public)")
                reverting = true
                settings.network = appliedNetwork
                reverting = false
                show("Network settings not applied: \(error.message)")
            }
        }
        guard client != nil || cache.metadataTTLSecs != old.cache.metadataTTLSecs || cache.imageCacheMib != old.cache.imageCacheMib else { return }
        let previous = applying
        applying = Task { [catalog, imageCache, registry, images] in
            await previous?.value
            if let client {
                await images.setHTTP(client)
                await registry.apply(http: client)
            }
            if cache.metadataTTLSecs != old.cache.metadataTTLSecs { await catalog.setTTL(cache.metadataTTLSecs) }
            if cache.imageCacheMib != old.cache.imageCacheMib {
                await imageCache.setMaxBytes(cache.imageCacheMib << 20)
                _ = try? await imageCache.enforceLimit()
            }
        }
    }

    /// Settings › Clear artwork cache: empties the artwork folder and returns
    /// the bytes freed (`nil` when the folder could not be cleared; the toast
    /// says so).
    @discardableResult
    func clearArtworkCache() async -> Int? {
        let before = await imageCache.sizeBytes()
        do {
            try await imageCache.clear()
            return before
        } catch {
            show("The cache could not be cleared: \((error as? FlickError)?.message ?? error.localizedDescription)")
            return nil
        }
    }

    /// The last settings application; the next one runs after it.
    var settingsApplied: Task<Void, Never>? { applying }

    // MARK: Item flags (`lib/itemMenu.ts`)

    /// `item` with the watched / favourite state last set from the app.
    func overridden(_ item: MediaItem) -> MediaItem {
        guard let patch = overrides[item.id] else { return item }
        var copy = item
        copy.user = patch.applied(to: item.user)
        return copy
    }

    /// Toggles watched or favourite on the server, then everywhere it shows.
    /// A failure leaves everything as it was and says so.
    func toggle(_ flag: ItemFlag, of listed: MediaItem) async {
        let item = overridden(listed)
        let patch = FlagOverride.toggling(flag, of: item.user)
        do {
            switch flag {
            case .played: try await catalog.setPlayed(item.id, patch.played ?? false)
            case .favorite: try await catalog.setFavorite(item.id, patch.favorite ?? false)
            }
            commit(patch, of: item.id)
        } catch {
            show((error as? FlickError)?.message ?? error.localizedDescription)
        }
    }

    /// Records what the server now has for `id`, so every card showing it
    /// follows, and has Home read again.
    func commit(_ patch: FlagOverride, of id: ItemRef) {
        overrides[id] = (overrides[id] ?? FlagOverride()).merging(patch)
        homeGeneration &+= 1
    }

    // MARK: Toasts

    func show(_ message: String) {
        let toast = Toast(message: message)
        self.toast = toast
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, self?.toast == toast else { return }
            self?.toast = nil
        }
    }
}
