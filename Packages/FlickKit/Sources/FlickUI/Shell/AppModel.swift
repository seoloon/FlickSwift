import Foundation
import Observation
import OSLog
import FlickCore
import FlickNet
import FlickStorage
import FlickCatalog
import FlickCapabilities
import FlickPlayer
import FlickServer
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A short message shown at the bottom of the screen (the desktop's toasts).
struct Toast: Identifiable, Equatable, Sendable {
    let id = UUID()
    var message: String
    /// A second, quieter line (sonner's `description`).
    var detail: String?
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

    /// This patch without the fields `other` sets.
    func removing(_ other: FlagOverride) -> FlagOverride {
        FlagOverride(played: other.played == nil ? played : nil, positionMs: other.positionMs == nil ? positionMs : nil, favorite: other.favorite == nil ? favorite : nil)
    }

    var isEmpty: Bool { played == nil && positionMs == nil && favorite == nil }
}

/// What a playback left in an item's override (`AppModel.commitPlayback`,
/// R-T13-1): the fields it set, since when, and whether the server has
/// answered its Stop report.
struct PlaybackPatch: Hashable, Sendable {
    /// The fields this device's playback set (a toggle since takes its own back).
    var fields: FlagOverride
    /// When the playback started (wall clock): data the server stamps as
    /// played at or after it counts this playback, once read after `answeredAt`.
    var since: Date
    /// When the Stop report was answered; nil until then. Only a copy read
    /// after it replaces this patch (`AppModel.overridden`).
    var answeredAt: Date?
    var reported: Bool { answeredAt != nil }
    /// Bumped by each playback of the item: an older wait changes nothing.
    var generation: Int
}

/// Where a profile switch stands (`useProfileSwitch` in `lib/profiles.ts`):
/// the screen fades out while the profile changes, then the new profile's
/// screen fades in.
public enum SwitchPhase: Sendable {
    case idle, leaving, entering
}

/// The app's state, built once at launch from the real files: settings,
/// servers, profiles, catalogue, artwork and ambience, shared by every
/// window. Each window has its own `Router` (`RootView`). `RootView` injects both.
@MainActor @Observable
public final class AppModel {
    public let store: Store
    /// The settings in force: the shared ones with the active profile's
    /// personal part (D6). Saved once changes pause (`saveDebounce`), split
    /// between `settings.json` and the profile (`ProfileService.saveSettings`);
    /// applied at once (player, network policy, cache TTL, artwork cache size).
    public var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            if !adopting { save() }
            if !reverting { apply(from: oldValue) }
        }
    }
    public let registry: ServerRegistry
    /// Multi-user profiles: who uses the app, which connections load.
    public let profiles: ProfileService
    /// Person pages and the TMDB key.
    public let people: PeopleService
    public let catalog: Catalog
    public let images: ImageLoader

    /// Profile pictures for `ProfileAvatar`: the server's, through the image
    /// cache and the network policy; `nil` bytes = initials.
    public var profileAvatars: ProfileAvatarSource {
        ProfileAvatarSource { [profiles, images] card in
            guard let url = await profiles.avatarURL(for: card.id) else { return nil }
            return try? await images.avatar(url)
        }
    }
    public let ambient: AmbientState
    /// What this device can play (displays, audio routes, decoders), probed
    /// on first use and again when they change.
    public let capabilities: CapabilityManager

    /// Every server's libraries: Movies and TV Shows only show when one exists.
    public private(set) var libraries: [ServerLibraries] = []
    /// The message on screen, if any.
    private(set) var toast: Toast?
    /// Watched / favourite as the person last left them, so every card
    /// showing an item updates at once (`lib/itemMenu.ts` overrides).
    private(set) var overrides: [ItemRef: FlagOverride] = [:]
    /// The part of `overrides` a playback made (R-T13-1): it masks the
    /// server only until the server has it (see `overridden`).
    private(set) var playbackPatches: [ItemRef: PlaybackPatch] = [:]
    /// Bumped whenever what the servers hold for the person changes from the
    /// app (a toggle; in chantier 2, a playback report): Home, which stays
    /// alive under a title's page, reads again (the desktop invalidates
    /// `["home"]` and `["favorites"]`). Part of `homeKey`.
    private(set) var homeGeneration = 0
    /// Where a profile switch stands: the screens fade on it (`RootView`).
    private(set) var switchPhase: SwitchPhase = .idle
    /// Bumped each time the profile in use changes (`resetForProfile`):
    /// every window goes back to Home and builds its screens afresh, so
    /// nothing the previous profile loaded shows for a frame.
    private(set) var profileEpoch = 0
    /// "Who's watching?" covers the app (D9: an overlay of `RootView`, not a
    /// route). Opened at startup by the gate (`start()`), or by the person.
    var showsPicker = false
    /// The launch animation over every window (`RootView`).
    let intro = IntroController()
    /// Flick Frame is on (macOS, iPad: `toggleFrame`). tvOS is always in it
    /// (`Shell`), whatever this says.
    private(set) var frame = false
    /// The desktop sidebar shows its icons only (`DesktopShell`, View ›
    /// Toggle Sidebar). Per device, like the desktop's localStorage.
    var sidebarCollapsed = UserDefaults.standard.bool(forKey: "sidebar.collapsed") {
        didSet { UserDefaults.standard.set(sidebarCollapsed, forKey: "sidebar.collapsed") }
    }
    /// What entering and leaving Flick Frame does to the window (a stand-in in tests).
    @ObservationIgnored var frameWindow = FrameWindow.system
    /// Flick Frame is being entered: a second press meanwhile starts no second intro.
    @ObservationIgnored private var enteringFrame = false
    /// The profile the picker opens at once (`/profiles?pick=`: the quick
    /// switch's way in for someone who needs something typed).
    private(set) var pickerPick: ProfileID?
    /// The window whose Settings › Profiles made the last profile change,
    /// and the `profileEpoch` it led to: it stays where it is (the desktop
    /// stays on Settings) while every other window goes back to Home.
    @ObservationIgnored private var keptWindow: (epoch: Int, router: ObjectIdentifier)?

    @ObservationIgnored let imageCache: ImageCache
    @ObservationIgnored private var started = false
    /// The settings write waiting for changes to pause (`save`).
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    /// `changeProfiles` calls running: settings are written at once meanwhile.
    @ObservationIgnored private var changingProfiles = 0
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var applying: Task<Void, Never>?
    @ObservationIgnored private var pendingNetwork: Task<Void, Never>?
    /// The network policy the live `HTTPClient` was built from: what the UI must show.
    @ObservationIgnored private var appliedNetwork: NetworkSettings
    /// "Accept self-signed certificates" for the connections `HTTPClient`
    /// does not make: the watch rooms' WebSocket (the downloads read
    /// `URLSessionTransport.trust`, the system player its options).
    @ObservationIgnored let serverTrust = TrustPolicy()
    @ObservationIgnored private var reverting = false
    /// Set while the active profile's settings are taken in: applied, not saved.
    @ObservationIgnored private var adopting = false
    /// Bumped by each libraries load: only the latest one is kept, so an
    /// answer from before a profile change never shows.
    @ObservationIgnored private var librariesLoad = 0
    /// Each item's wait for its Stop report (`commitPlayback`).
    @ObservationIgnored private var settling: [ItemRef: Task<Void, Never>] = [:]
    @ObservationIgnored private let log = Logger(subsystem: "com.seoloon.flick", category: "app")
    @ObservationIgnored private let makeSession: @MainActor (AppModel) -> PlayerSession
    @ObservationIgnored private var session: PlayerSession?
    @ObservationIgnored private var terminationObserver: (any NSObjectProtocol)?
    /// A `switchProfile` call is running: only it moves `switchPhase`.
    @ObservationIgnored private var switching = false
    /// The network client in force (`applyNetwork`), for what is built on demand (watch rooms).
    @ObservationIgnored var http: HTTPClient
    @ObservationIgnored private let secrets: any SecretsBackend
    @ObservationIgnored private var flickServer: FlickServerService?
    @ObservationIgnored private let makeWatch: @MainActor (AppModel) -> WatchHub
    @ObservationIgnored private var hub: WatchHub?
    #if !os(tvOS)
    /// Downloads (`Downloads` in `app/src/downloads.rs`); nil until `enableDownloads`, which only
    /// the running app calls: tests, previews and demo launches have none. Never on tvOS (D-C5-2).
    /// Set once at launch, before any screen, so not tracked (both are observable themselves).
    @ObservationIgnored public private(set) var downloads: DownloadsService?
    /// Offline mode, with the downloads.
    @ObservationIgnored public private(set) var offline: OfflineWatcher?
    #endif
    #if os(tvOS)
    /// The Top Shelf's snapshot (§3.7), written after each Home load.
    @ObservationIgnored let topShelf: TopShelfWriter
    #endif

    /// Builds everything under `paths`. A broken cache database or image
    /// folder degrades to memory / temporary storage instead of failing.
    /// `makeProvider` replaces the real Jellyfin/Plex providers, `makeSession`
    /// the real playback session, `makeWatch` the watch rooms' (tests).
    public init(
        paths: Paths,
        secrets: any SecretsBackend = KeychainBackend(),
        makeProvider: ServerRegistry.MakeProvider? = nil,
        capabilities: CapabilityManager = CapabilityManager(),
        makeSession: (@MainActor (AppModel) -> PlayerSession)? = nil,
        makeWatch: (@MainActor (AppModel) -> WatchHub)? = nil
    ) throws {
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

        let registry = ServerRegistry(store: store, secrets: secrets, catalog: catalog, http: http, version: Self.version, makeProvider: makeProvider)
        self.store = store
        self.appliedNetwork = settings.network
        self.settings = settings
        self.imageCache = imageCache
        self.catalog = catalog
        self.images = images
        self.registry = registry
        #if os(tvOS)
        self.topShelf = TopShelfWriter.live(images: images)
        #endif
        // Before the first restore (`start()`): it decides what loads. It
        // reads the shared settings, as `settings.json` holds them.
        self.profiles = ProfileService(store: store, registry: registry, settings: { store.loadSettings() })
        self.people = PeopleService(catalog: catalog, cache: metadata, http: http, secrets: secrets)
        self.ambient = AmbientState(images: images)
        self.capabilities = capabilities
        self.makeSession = makeSession ?? Self.systemSession
        self.makeWatch = makeWatch ?? { WatchHub(app: $0) }
        self.http = http
        self.secrets = secrets
        // The bundled subtitle fonts, for the Subtitles preview (D17), off the main thread.
        SubtitleFonts.registerBundled()
        observeTermination()
        // Start in Flick Frame: the launch intro covers, held, until the
        // window has gone full screen (`start`), as the desktop's `main.tsx`.
        if self.settings.general.startInMaxiFrame && FrameMode.available { intro.hold() }
        serverTrust.trustAnyServer = self.settings.network.allowInvalidCertificates
        #if !os(tvOS)
        URLSessionTransport.trust.trustAnyServer = self.settings.network.allowInvalidCertificates
        #endif
    }

    /// The app's one playback session (D8), built on first use: a playback
    /// started in another window (macOS) stops the one before.
    public var player: PlayerSession {
        if let session { return session }
        let made = makeSession(self)
        // Only a room minds a pause the system made (`WatchHub.externalPause`).
        made.onExternalPause = { [weak self] in self?.hub?.externalPause() }
        session = made
        return made
    }

    /// The Flick Server link (Keychain), its connection test and tokens, built on first use.
    public var server: FlickServerService {
        if let flickServer { return flickServer }
        let made = FlickServerService(
            link: ServerLink(secrets: secrets),
            http: { [unowned self] in self.http },
            identity: { [unowned self] in self.watchIdentity },
            enabled: { [unowned self] in self.settings.flickSync.enabled }
        )
        flickServer = made
        return made
    }

    /// Watch together (`Hub`), built on first use.
    var watch: WatchHub {
        if let hub { return hub }
        let made = makeWatch(self)
        hub = made
        return made
    }

    /// Who this device is in a room (D-C5-12, `Hub::identity`).
    var watchIdentity: FlickServer.Identity {
        let state = profiles.state
        return FlickServerService.identity(
            displayName: settings.flickSync.displayName,
            profileName: state.profiles.first { $0.id == state.active }?.name,
            accountName: servers.first { !$0.server.disabled }?.server.user.name,
            deviceID: (try? store.identity().deviceId) ?? ""
        )
    }

    #if !os(tvOS)
    /// Starts the downloads in `directory` on the app's one background session (D-C5-3), and
    /// offline mode. Once.
    func enableDownloads(directory: URL) {
        guard downloads == nil else { return }
        let cellular = settings.downloads.cellular
        let service = DownloadsService(
            directory: directory, store: store, catalog: catalog, images: images, server: server,
            http: { [unowned self] in self.http },
            // One background session per identifier: never a second transport.
            transport: URLSessionTransport.shared(directory: directory, cellular: cellular),
            cellular: cellular
        )
        downloads = service
        service.onChange = { [weak self] before, after in
            let reaction = DownloadsService.reaction(before: before, after: after)
            if let toast = reaction.toast { self?.show(toast.message, detail: toast.detail) }
            if reaction.reloadLibraries { Task { await self?.reloadLibraries() } }
        }
        offline = OfflineWatcher(catalog: catalog) { [weak self] _ in
            guard let self else { return }
            homeGeneration &+= 1
            await reloadLibraries()
        }
        service.start()
    }
    #endif

    /// Watch together's status is read again at launch, when it is turned
    /// on or off, and when the link changes (`WatchEvents.tsx`).
    private func followWatchSetup() {
        let server = self.server
        Task { [weak self] in
            var seen: (link: Int, enabled: Bool)?
            for await (link, enabled) in Observations({ @MainActor [weak self] in (server.revision, self?.settings.flickSync.enabled ?? false) }) {
                guard let self else { return }
                if let seen, seen.link == link, seen.enabled == enabled { continue }
                seen = (link, enabled)
                await self.watch.refreshStatus()
            }
        }
    }

    // MARK: Quitting

    /// How long quitting waits for the last Stop report: the desktop bounds
    /// what it waits for on quit (its cast stop) at 3 s.
    public nonisolated static let quitReportWait: Duration = .seconds(3)

    /// The app is quitting: the title playing stops, its Stop report goes
    /// out and the engine is released (the desktop's `player.shutdown()` on
    /// window `Destroyed`). Returns once the reports sent are answered, or
    /// after `within`, whichever comes first. macOS waits for it before it
    /// quits (`FlickMacAppDelegate`).
    public func prepareToQuit(within: Duration = AppModel.quitReportWait) async {
        guard let session else { return }
        session.shutdown()
        // Whichever comes first; the report left behind is not waited for.
        let latch = QuitLatch()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task { @MainActor in
                await session.reportsAnswered()
                latch.fire(done)
            }
            Task { @MainActor in
                try? await Task.sleep(for: within)
                latch.fire(done)
            }
        }
    }

    /// Resumes `prepareToQuit` once.
    @MainActor private final class QuitLatch {
        private var fired = false
        func fire(_ done: CheckedContinuation<Void, Never>) {
            guard !fired else { return }
            fired = true
            done.resume()
        }
    }

    /// The last moment before the process ends (every platform; on iOS and
    /// tvOS the only one, best effort: the system gives no time to wait):
    /// a settings change still waiting is written, the title stops and its
    /// Stop report is sent.
    private func observeTermination() {
        #if os(macOS)
        let name = NSApplication.willTerminateNotification
        #else
        let name = UIApplication.willTerminateNotification
        #endif
        terminationObserver = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.flushSettings()
                self?.session?.shutdown()
            }
        }
    }

    /// The real engines (mpv, AVPlayer) over this app's capabilities and
    /// catalogue: the catalogue forgets an item once its Stop report is sent.
    private static func systemSession(_ app: AppModel) -> PlayerSession {
        // The bundled subtitle fonts (D17): mpv's `sub-fonts-dir`.
        // and the bundled root certificates mpv verifies servers against on
        // iOS and tvOS (R-F-1).
        let engines = SystemEngineFactory(capabilities: app.capabilities, fontsDir: SubtitleFonts.directory, trustAnchors: TrustAnchors.bundled) { [weak app] in app?.settings ?? Settings() }
        return PlayerSession(engines: engines, capabilities: app.capabilities, catalog: app.catalog)
    }

    /// The model of the running app (one per process: every window shares
    /// the same servers and caches).
    public static let shared: AppModel = launch()

    /// The platform's folders (`Paths.standard`), else a temporary folder,
    /// said on screen (never a crash at launch).
    static func launch() -> AppModel {
        #if DEBUG
        // Demo launches (`-FlickDemo…`, `-FlickShowcase`) run over a throwaway folder and an
        // in-memory credential store: they never read or write the real
        // settings, servers or Keychain.
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-FlickDemo") || $0 == "-FlickShowcase" }) {
            removeOldDemoFolders()
            let tmp = Paths(root: FileManager.default.temporaryDirectory.appendingPathComponent("Flick-Demo-\(UUID().uuidString)"))
            // Never fall through to the real files.
            do { return try AppModel(paths: tmp, secrets: MemoryBackend()) } catch { fatalError("Demo store unusable: \(error)") }
        }
        #endif
        do {
            let paths = try Paths.standard()
            paths.removeLegacyCaches()
            let model = try AppModel(paths: paths)
            #if !os(tvOS)
            if let downloads = paths.downloads { model.enableDownloads(directory: downloads) }
            #endif
            return model
        } catch {
            Logger(subsystem: "com.seoloon.flick", category: "app")
                .fault("storage unusable, running from a temporary folder: \(String(describing: error), privacy: .public)")
            let tmp = Paths(root: FileManager.default.temporaryDirectory.appendingPathComponent("Flick-\(UUID().uuidString)"))
            let model: AppModel
            do { model = try AppModel(paths: tmp) } catch { fatalError("Flick cannot create its files: \(error)") }
            model.show(L("Flick cannot save to this device: your settings and servers last until it closes."))
            return model
        }
    }

    #if DEBUG
    /// Each demo launch fills a throwaway folder (artwork cache included); left behind they
    /// grew a simulator by gigabytes. Those not touched for 10 minutes go (another demo
    /// running at the same time keeps its own).
    private static func removeOldDemoFolders() {
        let files = FileManager.default
        let tmp = files.temporaryDirectory
        let old = Date.now.addingTimeInterval(-600)
        for url in (try? files.contentsOfDirectory(at: tmp, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where url.lastPathComponent.hasPrefix("Flick-Demo-") {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if modified < old { try? files.removeItem(at: url) }
        }
    }
    #endif

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }

    /// True once the stored servers are connected (`start()`): Home,
    /// Libraries and Search load only then, or an empty catalogue would read
    /// as "nothing here". Part of their task ids.
    var ready: Bool { registry.restored }

    /// Resumes the last profile when nothing has to be typed, else connects
    /// the stored servers (what may load: `ProfileService`), then loads what
    /// navigation needs and, nobody picked, opens "Who's watching?". Once.
    public func start() async {
        guard !started else { return }
        started = true
        trimCaches()
        // Start in Flick Frame, while the app loads under the held launch intro.
        if intro.held { Task { await enterFrameAtLaunch() } }
        #if DEBUG
        // `-FlickDemoFrame`: the demo in Flick Frame (iPad / Mac screenshots).
        if ProcessInfo.processInfo.arguments.contains("-FlickDemoFrame"), FrameMode.available, !intro.held {
            Task { await frameWindow.ready(); setFrame(true) }
        }
        #endif
        if await profiles.resumeLastProfile() {
            adoptProfileSettings()
        } else {
            await registry.restore()
        }
        await reloadLibraries()
        openPickerIfNobodyIsPicked()
        listenToWatch()
        followWatchSetup()
        #if !os(tvOS)
        // Once the servers are connected: there is something to probe.
        offline?.start()
        #endif
    }

    /// The artwork cache back under the budget its setting promises, at low
    /// priority on the cache's own actor: never in the launch's way. The
    /// metadata cache is never purged: offline, any title once opened still shows.
    private func trimCaches() {
        Task(priority: .utility) { [imageCache] in
            _ = try? await imageCache.enforceLimit()
        }
    }

    /// After servers change (added, removed, turned on or off). An answer
    /// overtaken by a later load (a profile change) is dropped.
    public func reloadLibraries() async {
        librariesLoad &+= 1
        let load = librariesLoad
        let found = await catalog.libraries().data
        guard load == librariesLoad else { return }
        libraries = found
        #if os(tvOS)
        // The last server went: nothing of it stays on the Top Shelf.
        if servers.isEmpty { await topShelf.clear() }
        #endif
    }

    #if os(tvOS)
    /// Home loaded `rows`: the Top Shelf follows (§3.7). Nobody picked, or a
    /// PIN (Flick or Plex Home) on the profile in use: an empty shelf. No offline
    /// mode on tvOS (D-C5-2): online means a connection is on. `generation`:
    /// the `homeGeneration` the load started under; a stale pass (a profile
    /// change since) is dropped.
    func homeLoaded(_ rows: [HomeRow], generation: Int) async {
        guard generation == homeGeneration else { return }
        let state = profiles.state
        let card = state.profiles.first { $0.id == state.active }
        let protected = state.enabled && (card.map { $0.locked || $0.accounts.contains(where: \.plexPin) } ?? true)
        await topShelf.update(rows: rows, profileProtected: protected, online: servers.contains(where: \.connected))
    }
    #endif

    /// The connections of whoever uses the app (every one with multi-user
    /// off), turned-off ones included: the Servers screen, navigation and
    /// pages list these (`servers_list`). Removing or turning off one of
    /// another profile's connections is never offered (R-C3-2).
    var servers: [ServerEntry] {
        // Who is active decides; read it so views follow a switch.
        _ = profiles.state.active
        return registry.entries(all: false)
    }

    var navItems: [NavItem] {
        // `roomOpen`, not `room`: the room's heartbeats never redraw the navigation.
        let watching = watch.roomOpen || watch.status.available
        #if DEBUG
        // `-FlickDemoFavorites…`: the sample's server counts as connected, so Favourites has its tab (UI tests).
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-FlickDemoFavorites") }) {
            return NavItems.items(libraries: libraries, servers: [ServerEntry(server: DetailDemo.home, connected: true)], watch: watching)
        }
        if WatchDemo.isOn { return NavItems.items(libraries: libraries, servers: servers, watch: true) }
        #endif
        return NavItems.items(libraries: libraries, servers: servers, watch: watching)
    }

    /// The servers that answer, as a value: a screen reloads when it changes.
    var serversKey: [String] { servers.map { "\($0.server.id)-\($0.connected)" } }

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

    // MARK: Flick Frame (`lib/mode.ts`)

    /// The sidebar's Flick Frame, the bar's Exit Flick Frame, ⇧⌘F and the
    /// controller's View button. Entering covers the window with the intro,
    /// held, switches underneath and starts the animation only once the
    /// window has finished growing (an animation already playing would be
    /// seen stretching with it). Leaving is at once. The intro is released
    /// on every path: one skipped while held never releases itself.
    func toggleFrame() async {
        guard FrameMode.available, !enteringFrame else { return }
        guard !frame else { return setFrame(false) }
        enteringFrame = true
        defer { enteringFrame = false }
        intro.play(held: true, brief: true)
        await intro.covering()
        setFrame(true)
        await frameWindow.sized()
        await intro.covering()
        intro.release()
    }

    /// `moveWindow: false` only switches the layout: the caller already moved
    /// the window. The pointer hides while idle in Flick Frame (`FrameShell`).
    func setFrame(_ on: Bool, moveWindow: Bool = true) {
        frame = on
        if moveWindow { frameWindow.setFullscreen(on) }
    }

    /// Start in Flick Frame: the launch intro, held since `init`, covers
    /// while the window appears and goes full screen, then plays (no intro
    /// of its own).
    private func enterFrameAtLaunch() async {
        enteringFrame = true
        defer { enteringFrame = false }
        await frameWindow.ready()
        setFrame(true)
        await frameWindow.sized()
        await intro.covering()
        intro.release()
    }

    // MARK: Profiles

    /// Content fade before the swap (`LEAVE_MS`).
    nonisolated static let switchLeave: Duration = .milliseconds(200)

    /// Switches to profile `id` (port of `switchProfile`, D5): the screen
    /// fades out while `ProfileService` switches, then what the previous
    /// profile left goes (`resetForProfile`) and the new profile's screen
    /// fades in (`finishSwitch` once it is there). A refused switch (wrong
    /// PIN, busy) brings the screen back as it was and throws.
    public func switchProfile(_ id: ProfileID, pin: String?, plexPin: String?) async throws(FlickError) -> SwitchOutcome {
        // A second pick while one runs (another window, a double tap) is
        // refused before it touches the running switch's fade or playback.
        guard !switching else { throw .invalid(FlickCode.profBusy.tag("A profile switch is already in progress.")) }
        // Under the profile they were made for; saved at once until the switch ends (`save`).
        flushSettings()
        switching = true
        defer { switching = false }
        switchPhase = .leaving
        // No player stays open across a switch: the title playing stops now,
        // its Stop report going to the previous profile's server, and every
        // window closes its player (`RootView`).
        session?.stop()
        let fade = Task { try? await Task.sleep(for: Self.switchLeave) }
        let outcome: SwitchOutcome
        do {
            outcome = try await profiles.switchTo(id, pin: pin, plexPin: plexPin)
        } catch {
            fade.cancel()
            switchPhase = .idle
            throw error
        }
        await fade.value
        // Never one frame of the previous profile's data.
        await resetForProfile()
        switchPhase = .entering
        return outcome
    }

    /// The new profile's screen has faded in.
    public func finishSwitch() {
        switchPhase = .idle
    }

    /// Runs a profile change made outside a switch (Settings › Profiles:
    /// multi-user, mode, deleting, merging, a profile's connections) and
    /// follows it: someone else in use, what the previous profile left goes
    /// (`resetForProfile`); otherwise the settings in force and the
    /// libraries are read again. The change's error is thrown after.
    /// `keeping`: the window the change was made from (Settings ›
    /// Profiles), which stays where it is (`keepsPlace`).
    @discardableResult
    func changeProfiles<T>(keeping window: Router? = nil, _ change: (ProfileService) async throws(FlickError) -> T) async throws(FlickError) -> T {
        // Under the profile they were made for, and before the change reads them back (`save`).
        flushSettings()
        changingProfiles += 1
        defer { changingProfiles -= 1 }
        let before = profiles.activeID
        let result: Result<T, FlickError>
        do { result = .success(try await change(profiles)) } catch { result = .failure(error) }
        if profiles.activeID != before {
            // No title plays across the change: it stops (its Stop report to
            // the previous profile's server) before anything is reset, and
            // every window closes its player (`RootView`, `profileEpoch`).
            session?.stop()
            await resetForProfile(keeping: window)
        } else {
            adoptProfileSettings()
            await reloadLibraries()
        }
        return try result.get()
    }

    /// What the previous profile left on screen goes (D5): flags, playback
    /// patches, Home (`homeGeneration`), the ambience, every window's pages
    /// (`profileEpoch`: back to Home, built afresh) and the libraries; the
    /// active profile's settings are applied. The metadata cache stays: it
    /// is keyed by connection.
    func resetForProfile(keeping window: Router? = nil) async {
        #if os(tvOS)
        // Before anything else: the previous profile's titles leave the Top Shelf.
        await topShelf.clear()
        #endif
        overrides = [:]
        playbackPatches = [:]
        for wait in settling.values { wait.cancel() }
        settling = [:]
        homeGeneration &+= 1
        ambient.reset()
        profileEpoch &+= 1
        keptWindow = window.map { (profileEpoch, ObjectIdentifier($0)) }
        libraries = []
        adoptProfileSettings()
        await reloadLibraries()
    }

    /// Whether `window` stays where it is after the last profile change: it
    /// made the change from Settings › Profiles, which shows nothing of the
    /// previous profile (the desktop stays on Settings and reloads). Every
    /// other window goes back to Home, its pages built afresh.
    func keepsPlace(_ window: Router) -> Bool {
        guard let keptWindow, keptWindow.epoch == profileEpoch, keptWindow.router == ObjectIdentifier(window) else { return false }
        return window.path.isEmpty && { if case .settings = window.root { true } else { false } }()
    }

    /// What `window` does once the profile in use changed (`profileEpoch`):
    /// the window whose Settings › Profiles made the change stays there,
    /// closing only its player (`keepsPlace`); every other one starts over
    /// at Home. While "Who's watching?" covers the app its dialog stays: a
    /// profile sheet opened from the picker (deleting the profile in use)
    /// still has the unused sign-ins to ask about.
    func follow(profileChangeIn window: Router) {
        if keepsPlace(window) { window.closePlayer() } else { window.startOver(keepingDialog: showsPicker) }
    }

    /// Opens "Who's watching?", on `pick` when it names someone.
    func openPicker(pick: ProfileID? = nil) {
        pickerPick = pick
        showsPicker = true
    }

    /// "Who's watching?" gives way to the app.
    func closePicker() {
        showsPicker = false
        pickerPick = nil
    }

    /// Takes in the active profile's personal settings (shared ones with
    /// multi-user off or nobody picked), as `apply_effective_settings`:
    /// applied (player…), not saved. What is shared stays as it is.
    private func adoptProfileSettings() {
        var next = settings
        PersonalSettings(settings: profiles.effectiveSettings).apply(to: &next)
        adopting = true
        settings = next
        adopting = false
    }

    /// Port of `ProfileGate`: at startup, multi-user on and nobody picked
    /// (no profile resumed), "Who's watching?" opens, when it has someone
    /// to offer.
    private func openPickerIfNobodyIsPicked() {
        let state = profiles.state
        if state.enabled, state.active == nil, ProfileHelpers.anyPickable(state.profiles) { showsPicker = true }
    }

    // MARK: Settings

    /// How long saving waits after the last settings change: dragging a
    /// slider writes `settings.json` and `profiles.json` once, not per step.
    nonisolated static let saveDebounce: Duration = .milliseconds(300)

    /// Writes the settings once their changes pause (`saveDebounce`). While
    /// a profile changes, at once, as before: a later write could land under
    /// the next profile.
    private func save() {
        guard !switching, changingProfiles == 0 else {
            pendingSave?.cancel()
            pendingSave = nil
            return write()
        }
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            do { try await Task.sleep(for: Self.saveDebounce) } catch { return }
            self?.flushSettings()
        }
    }

    /// Writes the settings change still waiting, if any: before a profile
    /// change, when a window leaves the screen (`RootView`) and on quitting.
    func flushSettings() {
        guard let pending = pendingSave else { return }
        pending.cancel()
        pendingSave = nil
        write()
    }

    private func write() {
        do { try profiles.saveSettings(settings) } catch {
            log.error("settings not saved: \(error.message, privacy: .public)")
            show(L("Your settings could not be saved."))
        }
    }

    /// How long the network policy waits after its last change before it is
    /// applied: dragging a slider reconnects the servers once, not per step.
    nonisolated static let networkDebounce: Duration = .milliseconds(300)

    /// Pushes the settings to the actors in order: each change waits for the
    /// previous one, so the last value always wins. The network policy is
    /// applied once its changes pause (`networkDebounce`).
    private func apply(from old: Settings) {
        // What can change while playing reaches the open player at once
        // (styles, decoding, volume, buffer…), as the desktop's `settings_set`
        // calls `apply_settings`; the rest is for the next start.
        session?.applySettings(settings)
        if settings.network != old.network {
            pendingNetwork?.cancel()
            pendingNetwork = Task { [weak self] in
                do { try await Task.sleep(for: Self.networkDebounce) } catch { return }
                self?.applyNetwork()
            }
        }
        let cache = settings.cache
        let ttlChanged = cache.metadataTTLSecs != old.cache.metadataTTLSecs
        let sizeChanged = cache.imageCacheMib != old.cache.imageCacheMib
        guard ttlChanged || sizeChanged else { return }
        enqueue { [catalog, imageCache] in
            if ttlChanged { await catalog.setTTL(cache.metadataTTLSecs) }
            if sizeChanged {
                await imageCache.setMaxBytes(cache.imageCacheMib << 20)
                _ = try? await imageCache.enforceLimit()
            }
        }
    }

    /// Builds the client for the network settings now shown and reconnects
    /// the servers with it. A rejected policy (an unusable proxy) is reverted
    /// and the person is told why.
    private func applyNetwork() {
        guard settings.network != appliedNetwork else { return }
        let client: HTTPClient
        do {
            client = try HTTPClient(settings: settings.network)
        } catch {
            // Fail closed: the settings go back to the policy in force, so the
            // UI never shows a stricter policy than the client really has.
            log.error("network settings rejected: \(error.message, privacy: .public)")
            reverting = true
            settings.network = appliedNetwork
            reverting = false
            // The open player had the refused values (`apply(from:)`): it
            // takes the policy in force again (mpv's buffer, the session's
            // settings for a relaunch).
            session?.applySettings(settings)
            show(L("Network settings not applied: \(error.message)"))
            return
        }
        appliedNetwork = settings.network
        serverTrust.trustAnyServer = settings.network.allowInvalidCertificates
        #if !os(tvOS)
        URLSessionTransport.trust.trustAnyServer = settings.network.allowInvalidCertificates
        #endif
        http = client
        enqueue { [images, registry, people] in
            await images.setHTTP(client)
            people.apply(http: client)
            await registry.apply(http: client)
        }
    }

    private func enqueue(_ work: @escaping @MainActor @Sendable () async -> Void) {
        let previous = applying
        applying = Task {
            await previous?.value
            await work()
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
            show(L("The cache could not be cleared: \((error as? FlickError)?.message ?? error.localizedDescription)"))
            return nil
        }
    }

    /// Waits until every settings change so far is applied, the pending
    /// network policy included, and written (tests).
    func settingsSettled() async {
        await pendingNetwork?.value
        await applying?.value
        flushSettings()
    }

    // MARK: Item flags (`lib/itemMenu.ts`)

    /// `item` with the watched / favourite state last set from the app.
    ///
    /// What a playback set (`commitPlayback`) masks the server's values until
    /// its Stop report is answered, so no card flashes the old resume point.
    /// After that, a copy read from the server after that answer
    /// (`MediaItem.readAt`) that the server stamps as played since the playback
    /// started (another device later) shows as it is. A copy read before the
    /// answer, even one read mid-playback, or one without a read time (a hand-built
    /// item), still shows the playback's values.
    func overridden(_ item: MediaItem) -> MediaItem {
        guard var patch = overrides[item.id] else { return item }
        if let made = playbackPatches[item.id], let answered = made.answeredAt,
           let read = item.readAt, read > answered,
           let played = item.user.lastPlayed, played >= made.since {
            patch = patch.removing(made.fields)
        }
        var copy = item
        copy.user = patch.applied(to: item.user)
        return copy
    }

    /// Toggles watched or favourite on the server, then everywhere it shows.
    /// A failure leaves everything as it was and says so.
    /// True when the server accepted the change.
    @discardableResult
    func toggle(_ flag: ItemFlag, of listed: MediaItem) async -> Bool {
        let item = overridden(listed)
        let patch = FlagOverride.toggling(flag, of: item.user)
        let epoch = profileEpoch
        do {
            switch flag {
            case .played: try await catalog.setPlayed(item.id, patch.played ?? false)
            case .favorite: try await catalog.setFavorite(item.id, patch.favorite ?? false)
            }
            commit(patch, of: item.id, epoch: epoch)
            return true
        } catch {
            show((error as? FlickError)?.message ?? error.localizedDescription)
            return false
        }
    }

    /// Records what the server now has for `id`, so every card showing it
    /// follows, and has Home read again. A toggle's fields are the person's
    /// from then on, whatever a playback set before (chantier 1 semantics).
    /// `epoch`: the `profileEpoch` the change was made under; an answer
    /// arriving once another profile is in use is dropped.
    func commit(_ patch: FlagOverride, of id: ItemRef, epoch: Int? = nil) {
        if let epoch, epoch != profileEpoch { return }
        overrides[id] = (overrides[id] ?? FlagOverride()).merging(patch)
        if var made = playbackPatches[id] {
            made.fields = made.fields.removing(patch)
            playbackPatches[id] = made.fields.isEmpty ? nil : made
        }
        homeGeneration &+= 1
    }

    /// What a playback that started at `since` leaves for `id` (its resume
    /// point, or watched), told to every card at once and to Home. Once the
    /// session has the item's Stop report answered (`PlayerSession.reported`),
    /// Home and the title's page read again, and the server's values win
    /// over this patch for data stamped since (`overridden`): progress made
    /// later on another device shows (R-T13-1). `epoch`: the `profileEpoch`
    /// the playback started under; a playback of a previous profile (its
    /// window closing after the switch) leaves nothing here.
    func commitPlayback(_ patch: FlagOverride, of id: ItemRef, since: Date, epoch: Int? = nil) {
        if let epoch, epoch != profileEpoch { return }
        overrides[id] = (overrides[id] ?? FlagOverride()).merging(patch)
        let generation = (playbackPatches[id]?.generation ?? 0) &+ 1
        let fields = (playbackPatches[id]?.fields ?? FlagOverride()).merging(patch)
        // Since this playback: data stamped between an earlier one and this
        // one does not know of this one.
        playbackPatches[id] = PlaybackPatch(fields: fields, since: since, generation: generation)
        homeGeneration &+= 1
        guard let session else { return }
        settling[id]?.cancel()
        settling[id] = Task { [weak self] in
            await session.reported(id)
            guard !Task.isCancelled else { return }
            self?.playbackReported(id, generation: generation)
        }
    }

    /// The server answered the Stop report of `id`'s playback (now): the screens
    /// read again, and copies read after this moment win (`overridden`).
    /// The screens read again even when a toggle since took every field
    /// back: the server's resume point changed all the same.
    func playbackReported(_ id: ItemRef, generation: Int) {
        settling[id] = nil
        if var made = playbackPatches[id], made.generation == generation {
            made.answeredAt = Date()
            playbackPatches[id] = made
        }
        homeGeneration &+= 1
    }

    /// Waits for every playback patch's report to be handled (tests).
    func playbackSettled() async {
        while let task = settling.values.first {
            await task.value
        }
    }

    // MARK: Toasts

    func show(_ message: String, detail: String? = nil) {
        let toast = Toast(message: message, detail: detail)
        self.toast = toast
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, self?.toast == toast else { return }
            self?.toast = nil
        }
    }
}
