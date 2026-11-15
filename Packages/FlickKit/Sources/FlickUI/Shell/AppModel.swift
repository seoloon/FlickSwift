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

/// The app's state, built once at launch from the real files: settings,
/// servers, catalogue, artwork, history and ambience. `RootView` injects it
/// (and its parts) into the environment.
@MainActor @Observable
public final class AppModel {
    public let store: Store
    /// Saved on every change, then applied (cache TTL, artwork cache size).
    public var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            save()
            apply(from: oldValue)
        }
    }
    public let registry: ServerRegistry
    public let catalog: Catalog
    public let images: ImageLoader
    public let router = Router()
    public let ambient: AmbientState

    /// Every server's libraries: Movies and TV Shows only show when one exists.
    public private(set) var libraries: [ServerLibraries] = []
    /// The message on screen, if any.
    private(set) var toast: Toast?
    /// Watched / favourite as the person last left them, so every card
    /// showing an item updates at once (`lib/itemMenu.ts` overrides).
    private(set) var overrides: [ItemRef: UserState] = [:]

    @ObservationIgnored private let imageCache: ImageCache
    @ObservationIgnored private var started = false
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "com.seoloon.flick", category: "app")

    /// Builds everything under `paths`. A broken cache database or image
    /// folder degrades to memory / temporary storage instead of failing.
    public init(paths: Paths, secrets: any SecretsBackend = KeychainBackend()) throws {
        let store = try Store(paths: paths)
        let settings = store.loadSettings()
        let log = Logger(subsystem: "com.seoloon.flick", category: "app")

        let http: HTTPClient
        do { http = try HTTPClient(settings: settings.network) } catch {
            log.error("network settings rejected, using defaults: \(error.message, privacy: .public)")
            http = try HTTPClient(settings: NetworkSettings())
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
        self.settings = settings
        self.imageCache = imageCache
        self.catalog = catalog
        self.images = images
        self.registry = ServerRegistry(store: store, secrets: secrets, catalog: catalog, http: http, version: Self.version)
        self.ambient = AmbientState(images: images)
    }

    /// The model of the running app (one per process: every window shares
    /// the same servers and caches).
    public static let shared: AppModel = launch()

    /// Application Support, else a temporary folder (never a crash at launch).
    static func launch() -> AppModel {
        do { return try AppModel(paths: .applicationSupport()) } catch {
            Logger(subsystem: "com.seoloon.flick", category: "app")
                .fault("Application Support unusable, running from a temporary folder: \(String(describing: error), privacy: .public)")
            let tmp = Paths(root: FileManager.default.temporaryDirectory.appendingPathComponent("Flick-\(UUID().uuidString)"))
            do { return try AppModel(paths: tmp) } catch { fatalError("Flick cannot create its files: \(error)") }
        }
    }

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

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

    // MARK: Settings

    private func save() {
        do { try store.saveSettings(settings) } catch {
            log.error("settings not saved: \(String(describing: error), privacy: .public)")
            show("Your settings could not be saved.")
        }
    }

    private func apply(from old: Settings) {
        if settings.cache.metadataTTLSecs != old.cache.metadataTTLSecs {
            let ttl = settings.cache.metadataTTLSecs
            Task { await catalog.setTTL(ttl) }
        }
        if settings.cache.imageCacheMib != old.cache.imageCacheMib {
            let bytes = settings.cache.imageCacheMib << 20
            Task { [imageCache] in
                await imageCache.setMaxBytes(bytes)
                _ = try? await imageCache.enforceLimit()
            }
        }
    }

    // MARK: Item flags (`lib/itemMenu.ts`)

    /// `item` with the watched / favourite state last set from the app.
    func overridden(_ item: MediaItem) -> MediaItem {
        guard let user = overrides[item.id] else { return item }
        var copy = item
        copy.user = user
        return copy
    }

    /// Toggles watched or favourite on the server, then everywhere it shows.
    /// A failure leaves everything as it was and says so.
    func toggle(_ flag: ItemFlag, of listed: MediaItem) async {
        let item = overridden(listed)
        var user = item.user
        do {
            switch flag {
            case .played:
                user.played.toggle()
                user.positionMs = 0
                try await catalog.setPlayed(item.id, user.played)
            case .favorite:
                user.favorite.toggle()
                try await catalog.setFavorite(item.id, user.favorite)
            }
            overrides[item.id] = user
        } catch {
            show((error as? FlickError)?.message ?? error.localizedDescription)
        }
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
