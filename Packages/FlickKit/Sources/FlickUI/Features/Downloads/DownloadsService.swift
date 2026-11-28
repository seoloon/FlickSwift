#if !os(tvOS)
import Foundation
import Observation
import OSLog
import FlickCore
import FlickNet
import FlickStorage
import FlickCatalog
import FlickServer
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Downloads in the app: the seam between the FlickDD manager and the rest
/// of Flick. The manager does the transfer; this signs in with the Flick
/// Server link, keeps what a download needs to show without its server (its
/// details and artwork, read back by `LocalLibrary`), and holds what the
/// screens read. Port of `Downloads` in `DESK/app/src/downloads.rs`, of the
/// `downloads_*` commands (`app/src/commands/downloads.rs`) and of the store
/// of `ui/src/features/downloads/store.ts`. Not on tvOS (D-C5-2).
@MainActor @Observable
public final class DownloadsService {
    /// Episodes queued by one Download on a series, so a mistaken press cannot flood the queue.
    nonisolated static let maxEpisodes = 400
    /// Titles whose details and artwork are fetched at once.
    nonisolated static let captureParallel = 4

    /// Every download, by id: whatever the manager last said.
    public private(set) var items: [String: DownloadItem] = [:]
    /// Where downloads are written.
    public let directory: URL
    /// The finished downloads as a library (registered in the catalogue by `start`).
    @ObservationIgnored public let library: LocalLibrary

    /// A Flick Server invitation link is saved: downloads can be tried.
    public var configured: Bool { server.info != nil }

    /// The server answered 403 for this link: Download buttons hide until another link is saved (guide §3.5).
    public var forbidden: Bool {
        guard let forbiddenLink, server.info != nil else { return false }
        return server.invitation.map { $0.link.hashValue } == forbiddenLink
    }

    /// Told of every change with the download before and after it (`nil` before: new; `nil` after: removed),
    /// for the toasts and the libraries (`DownloadEvents.tsx`). Set once at launch.
    @ObservationIgnored public var onChange: (@MainActor (_ before: DownloadItem?, _ after: DownloadItem?) -> Void)?

    /// What the app does about a change (`DownloadEvents.tsx`): the Local block of Libraries comes, changes
    /// or goes with the downloads, and a download that finishes or fails says so.
    struct Reaction: Equatable {
        var reloadLibraries = false
        var toast: (message: String, detail: String?)?

        static func == (a: Self, b: Self) -> Bool {
            a.reloadLibraries == b.reloadLibraries && a.toast?.message == b.toast?.message && a.toast?.detail == b.toast?.detail
        }
    }

    static func reaction(before: DownloadItem?, after: DownloadItem?) -> Reaction {
        guard let after else { return Reaction(reloadLibraries: true) }
        guard let before, before.state != after.state else { return Reaction() }
        var reaction = Reaction(reloadLibraries: after.state == .done || before.state == .done)
        if after.state == .done {
            reaction.toast = (L("Downloaded: \(after.title)"), after.subtitle)
        } else if after.state == .failed {
            reaction.toast = (L("Download failed: \(after.title)"), after.error)
        }
        return reaction
    }

    /// The link refused (its hash: never the secret itself).
    private var forbiddenLink: Int?

    @ObservationIgnored let manager: DownloadManager
    @ObservationIgnored private let catalog: Catalog
    @ObservationIgnored private let images: ImageLoader
    @ObservationIgnored private let server: FlickServerService
    @ObservationIgnored private let cellular: Bool
    @ObservationIgnored private var started = false
    @ObservationIgnored private var monitor: ConditionMonitor?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var listening: Task<Void, Never>?
    /// The downloads an event changed while `start` reads the list (nil otherwise).
    @ObservationIgnored private var touched: Set<String>?
    nonisolated private static let log = Logger(subsystem: "com.seoloon.flick", category: "downloads")

    /// `transport`: the app's one background session (`URLSessionTransport.shared`), or a fake.
    /// `cellular`: `downloads.cellular`, the value the transport's session was made with.
    public init(directory: URL, store: Store, catalog: Catalog, images: ImageLoader, server: FlickServerService,
                http: @escaping @MainActor @Sendable () -> HTTPClient, transport: any SegmentTransport, cellular: Bool = false) {
        let (events, sink) = AsyncStream.makeStream(of: DownloadEvent.self)
        let source = AppSource(directory: directory, signIn: { [weak server] in
            guard let server, let invitation = server.invitation, let jwt = server.token() else { return nil }
            return (DownloadLink(http: http(), base: invitation.baseURL), jwt)
        })
        let manager = DownloadManager(source: source, transport: transport, store: store, onEvent: { sink.yield($0) })
        self.directory = directory
        self.manager = manager
        self.library = LocalLibrary(manager: manager, directory: directory)
        self.catalog = catalog
        self.images = images
        self.server = server
        self.cellular = cellular
        // In order, on the main actor (the desktop's `downloads` event).
        listening = Task { [weak self] in
            for await event in events { self?.apply(event) }
        }
    }

    /// Resumes what was left unfinished, under the network, power and heat conditions, and
    /// registers the downloads' library. Once.
    public func start() {
        guard !started else { return }
        started = true
        prepareFolder()
        monitor = ConditionMonitor(manager: manager, cellular: cellular)
        #if os(iOS)
        observers = Self.followActivity(manager, [(UIApplication.didBecomeActiveNotification, true), (UIApplication.willResignActiveNotification, false)])
        let active = UIApplication.shared.applicationState == .active
        #else
        let active = true
        #endif
        Task {
            await manager.setAppActive(active)
            await catalog.setLocal(library)
            await manager.start()
            // Events applied while the list is read are newer: a download removed meanwhile stays gone.
            touched = []
            let listed = await manager.list()
            for item in listed where touched?.contains(item.id) != true { items[item.id] = item }
            touched = nil
            // A 403 seen in an earlier run still hides downloads for the same link.
            if listed.contains(where: { $0.state == .failed && $0.error == DownloadManager.forbidden }), let invitation = server.invitation {
                forbiddenLink = invitation.link.hashValue
            }
        }
    }

    /// A wake of the background session (D-C5-3): the manager takes what arrived and asks
    /// for the next segments, the background's large ones.
    public func finishBackgroundEvents() async {
        start()
        await manager.setAppActive(false)
    }

    // MARK: Commands (`downloads_*`)

    /// Queues a movie or an episode; a season or a series queues each of its episodes (400 at most).
    public func enqueue(_ ref: ItemRef) async throws(FlickError) -> [DownloadItem] {
        guard configured else {
            throw .invalid(FlickCode.dlNotConfigured.tag("Downloads need a Flick Server invitation link: add one in Settings › Flick Server."))
        }
        let catalog = catalog
        let item = try await Self.flick { try await catalog.item(ref) }
        var episodes: [MediaItem]
        switch item.kind {
        case .movie, .episode:
            episodes = [item]
        case .season:
            episodes = try await Self.flick { try await catalog.children(ref, kind: .season) }
        case .series:
            episodes = []
            for season in try await Self.flick({ try await catalog.children(ref, kind: .series) }) {
                episodes += try await Self.flick { try await catalog.children(season.id, kind: .season) }
            }
        default:
            throw .invalid(FlickCode.dlKind.tag("Only movies and episodes can be downloaded."))
        }
        episodes = Array(episodes.filter { $0.kind == .movie || $0.kind == .episode }.prefix(Self.maxEpisodes))
        guard !episodes.isEmpty else { throw .invalid(FlickCode.dlNothing.tag("There is nothing to download here.")) }
        var queued: [DownloadItem] = []
        var captures: [(download: String, item: ItemRef)] = []
        for e in episodes {
            let download = await manager.enqueue(try await request(e))
            captures.append((download.id, e.id))
            queued.append(download)
        }
        // What the library needs to show them offline is fetched while they download.
        let (images, directory) = (images, directory)
        Task.detached { await Self.capture(captures, catalog: catalog, images: images, directory: directory) }
        return queued
    }

    public func pause(_ id: String) async {
        await manager.pause(id)
    }

    public func resume(_ id: String) async {
        await manager.resume(id)
    }

    /// Cancels a download (its partial file is deleted), or deletes a finished one, with what was kept to show it.
    public func remove(_ id: String) async {
        await manager.remove(id, deleteFile: true)
        Self.forget(directory, id)
        await catalog.invalidateItem(ItemRef(server: LocalLibrary.serverID, key: id))
    }

    /// Everything: queue, files, details and artwork.
    public func clear() async {
        let ids = await manager.list().map(\.id)
        await manager.clear()
        for id in ids {
            await catalog.invalidateItem(ItemRef(server: LocalLibrary.serverID, key: id))
        }
        // Stray files too (partials of an interrupted run, pictures of a download never recorded).
        let fm = FileManager.default
        for entry in (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: entry)
        }
    }

    #if os(macOS)
    /// Shows the downloads folder in the Finder (D-C5-4; the folder is private to the app on iOS).
    public func openFolder() throws(FlickError) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw FlickError.other(FlickCode.dlOpenFolder.tag("The downloads folder could not be created (\(error.localizedDescription))."))
        }
        NSWorkspace.shared.activateFileViewerSelecting([directory])
    }
    #endif

    /// The download of a library item, if any (a failed one does not count).
    public func download(of ref: ItemRef) -> DownloadItem? {
        let key = ref.description
        return items.values.first { $0.itemRef == key && $0.state != .failed }
    }

    // MARK: Plumbing

    private func apply(_ event: DownloadEvent) {
        switch event {
        case .changed(let item):
            touched?.insert(item.id)
            let before = items[item.id]
            items[item.id] = item
            defer { onChange?(before, item) }
            if item.state == .failed, item.error == DownloadManager.forbidden, let invitation = server.invitation {
                forbiddenLink = invitation.link.hashValue
            } else if item.state == .done {
                // The server lets this account download after all (a refusal kept from an earlier run).
                forbiddenLink = nil
            }
        case .removed(let id):
            touched?.insert(id)
            items[id] = nil
            onChange?(nil, nil)
        }
    }

    /// The record of a title (`request`): a series' name with « S01E02 · Title », a movie with its year.
    private func request(_ item: MediaItem) async throws(FlickError) -> NewDownload {
        let catalog = catalog
        let provider: any MediaProvider
        do { provider = try await catalog.provider(item.id.server) } catch {
            throw FlickError.notFound(FlickCode.dlServerGone.tag("The server of this title is no longer in Flick. Add it again in Settings › Servers."))
        }
        let backend: DownloadBackend = switch provider.kind {
        case .jellyfin: .jellyfin
        case .plex: .plex
        }
        return Self.newDownload(item, backend: backend)
    }

    nonisolated static func newDownload(_ item: MediaItem, backend: DownloadBackend) -> NewDownload {
        func two(_ n: Int) -> String { n >= 0 && n < 10 ? "0\(n)" : "\(n)" }
        let title: String, subtitle: String?, kind: DownloadKind
        if item.kind == .episode {
            let e = item.episode
            if let s = e?.seasonNumber, let n = e?.episodeNumber {
                subtitle = "S\(two(s))E\(two(n)) · \(item.title)"
            } else {
                subtitle = item.title
            }
            title = e?.seriesTitle ?? item.title
            kind = .episode
        } else {
            title = item.title
            subtitle = item.year.map { String($0) }
            kind = .movie
        }
        return NewDownload(backend: backend, itemID: item.id.key, itemRef: item.id.description, title: title, subtitle: subtitle, kind: kind)
    }

    private static func flick<T: Sendable>(_ body: () async throws -> T) async throws(FlickError) -> T {
        do { return try await body() } catch { throw (error as? FlickError) ?? HTTPClient.map(error) }
    }

    /// The folder lives with the documents, out of backups, readable by background writes
    /// once the device was unlocked after a restart (D-C5-4).
    private func prepareFolder() {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = directory
        try? url.setResourceValues(values)
        #if os(iOS)
        try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: directory.path(percentEncoded: false))
        #endif
    }

    #if os(iOS)
    /// In the background, a segment is the largest range the server allows (D-C5-3).
    /// Not on the main actor: these observers belong to NotificationCenter.
    private nonisolated static func followActivity(_ manager: DownloadManager, _ names: [(Notification.Name, Bool)]) -> [any NSObjectProtocol] {
        names.map { name, active in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
                Task { await manager.setAppActive(active) }
            }
        }
    }
    #endif

    /// Deletes the snapshot and pictures of a download.
    nonisolated static func forget(_ directory: URL, _ id: String) {
        let fm = FileManager.default
        try? fm.removeItem(at: LocalLibrary.snapshotURL(directory, id: id))
        for (kind, _) in LocalLibrary.imageKinds {
            try? fm.removeItem(at: LocalLibrary.imageFile(directory, id: id, kind: kind))
        }
    }

    /// Keeps each title's details and artwork next to its download, 4 at a time.
    nonisolated static func capture(_ pairs: [(download: String, item: ItemRef)], catalog: Catalog, images: ImageLoader, directory: URL) async {
        await withTaskGroup(of: Void.self) { group in
            for (index, pair) in pairs.enumerated() {
                if index >= captureParallel { _ = await group.next() }
                group.addTask {
                    do {
                        try await captureOne(pair.download, pair.item, catalog: catalog, images: images, directory: directory)
                    } catch {
                        log.warning("could not keep the details of a download: \((error as? FlickError)?.message ?? String(describing: error), privacy: .public)")
                    }
                }
            }
        }
    }

    private nonisolated static func captureOne(_ download: String, _ item: ItemRef, catalog: Catalog, images: ImageLoader, directory: URL) async throws {
        // The detail fetch (the list of a season has no technical sources).
        let media = try await catalog.item(item)
        let saveFailed = { (error: any Error) in
            FlickError.storage(FlickCode.stoFile.tag("Flick could not save the details of a download (\(error.localizedDescription)). Check the disk space."))
        }
        do {
            try FileManager.default.createDirectory(at: LocalLibrary.metaDirectory(directory), withIntermediateDirectories: true)
        } catch { throw saveFailed(error) }
        for (kind, size) in LocalLibrary.imageKinds {
            let reference: ImageRef? = switch kind {
            case .poster: media.images.poster
            case .backdrop: media.images.backdrop
            case .thumb: media.images.thumb
            case .logo: media.images.logo
            case .banner: nil
            }
            guard let reference else { continue }
            do {
                let bytes = try await images.data(reference, size: size)
                try? bytes.write(to: LocalLibrary.imageFile(directory, id: download, kind: kind))
            } catch {
                log.debug("no \(kind.rawValue, privacy: .public) kept: \((error as? FlickError)?.message ?? String(describing: error), privacy: .public)")
            }
        }
        do {
            try JSONEncoder().encode(media).write(to: LocalLibrary.snapshotURL(directory, id: download))
        } catch { throw saveFailed(error) }
    }
}

/// The app side of the manager: the Flick Server link signs in (`AppSource`).
private struct AppSource: DownloadSource {
    let directory: URL
    let signIn: @MainActor @Sendable () -> (link: DownloadLink, jwt: String)?

    func connect() async throws(DownloadFailure) -> (link: DownloadLink, jwt: String) {
        guard let connection = await signIn() else {
            throw .notConfigured("Downloads need a Flick Server invitation link: add one in Settings › Flick Server.")
        }
        return connection
    }
}
#endif
