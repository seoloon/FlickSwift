#if !os(tvOS)
import Foundation
import FlickCore

// The downloaded titles as a library of their own. Port of
// `DESK/app/src/offline.rs` (D-C5-7).
//
// A download opens like any title of a Jellyfin or Plex server: this is a
// `PlaybackProvider` whose items are the finished downloads, so the detail
// page, the player and its episode panel work unchanged. Each download keeps
// a snapshot of the title's metadata and artwork taken when it was queued
// (`meta/<id>.json`, `meta/<id>.poster`…), so it looks the same without the
// server. Its items are `LocalLibrary.serverID:<download id>`. The catalogue
// browses it only in offline mode, and finds it by id whatever the mode.
// The file plays directly (`file://`): the decision engine picks the engine.

public struct LocalLibrary: PlaybackProvider {
    /// Id of the library of downloads (fixed: its items are kept in history and bookmarks).
    public static let serverID = ServerID(uuid: UUID(uuidString: "00000000-0000-4000-8000-00000000F11C")!)

    /// The artwork kept with a download, and the size each one is fetched at.
    public static let imageKinds: [(kind: ImageKind, size: ImageSize)] = [(.poster, .large), (.backdrop, .hero), (.thumb, .large), (.logo, .large)]

    #if os(macOS)
    static let gone = "This download is no longer on this computer. Download it again."
    #else
    // Adapted: an iPhone or iPad is not a computer.
    static let gone = "This download is no longer on this device. Download it again."
    #endif

    public let kind = ProviderKind.jellyfin
    public let descriptor: ServerDescriptor
    private let manager: DownloadManager
    private let directory: URL

    public init(manager: DownloadManager, directory: URL) {
        self.manager = manager
        self.directory = directory
        descriptor = ServerDescriptor(
            id: Self.serverID,
            // There is no local kind: this only labels where an id comes from.
            kind: .jellyfin,
            name: "Local",
            remoteID: "local",
            baseURL: URL(string: "file:///")!,
            user: UserProfile(id: "local", name: "Downloads")
        )
    }

    // MARK: Files

    static func kindName(_ kind: ImageKind) -> String {
        imageKinds.contains { $0.kind == kind } ? kind.rawValue : "poster"
    }

    /// Where the snapshots live.
    public static func metaDirectory(_ downloads: URL) -> URL {
        downloads.appending(component: "meta", directoryHint: .isDirectory)
    }

    public static func snapshotURL(_ downloads: URL, id: String) -> URL {
        metaDirectory(downloads).appending(component: "\(id).json")
    }

    public static func imageFile(_ downloads: URL, id: String, kind: ImageKind) -> URL {
        metaDirectory(downloads).appending(component: "\(id).\(kindName(kind))")
    }

    /// Download ids are made by Flick: nothing else may reach the file system through an item or image id.
    static func safeID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 64 && id.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) }
    }

    private static func me(_ id: String) -> ItemRef {
        ItemRef(server: serverID, key: id)
    }

    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    // MARK: Entries

    /// A finished download with its title.
    private struct Entry {
        var file: URL
        var media: MediaItem
    }

    /// The title as the library shows it: its own ids, its own artwork, nothing that needs a server.
    private func localize(_ media: MediaItem, _ id: String) -> MediaItem {
        var m = media
        let me = Self.me(id)
        m.id = me
        m.credits = []
        m.alternates = []
        m.childCount = nil
        m.episode?.series = nil
        m.episode?.season = nil
        func image(_ kind: ImageKind) -> ImageRef? {
            Self.exists(Self.imageFile(directory, id: id, kind: kind)) ? ImageRef(item: me, kind: kind, tag: Self.kindName(kind)) : nil
        }
        m.images = ImageSet(poster: image(.poster), backdrop: image(.backdrop), thumb: image(.thumb), logo: image(.logo))
        return m
    }

    private func entry(_ id: String) async -> Entry? {
        guard Self.safeID(id), let file = await manager.fileURL(id),
              let raw = try? Data(contentsOf: Self.snapshotURL(directory, id: id)),
              let media = try? JSONDecoder().decode(MediaItem.self, from: raw)
        else { return nil }
        return Entry(file: file, media: localize(media, id))
    }

    /// Every title available offline, movies by title then series by episode.
    private func entries() async -> [MediaItem] {
        var out: [MediaItem] = []
        for d in await manager.list() where d.state == .done && !d.missing {
            if let e = await entry(d.id) { out.append(e.media) }
        }
        return out.sorted(by: Self.inOrder)
    }

    /// Movies by title first, then series by name, season and episode.
    static func inOrder(_ a: MediaItem, _ b: MediaItem) -> Bool {
        func key(_ m: MediaItem) -> (Int, String, Int, Int) {
            if m.kind == .episode, let e = m.episode {
                return (1, (e.seriesTitle ?? "").lowercased(), e.seasonNumber ?? 0, e.episodeNumber ?? 0)
            }
            return (0, m.title.lowercased(), 0, 0)
        }
        return key(a) < key(b)
    }

    private static func series(_ m: MediaItem) -> String? {
        m.episode?.seriesTitle
    }

    private func found(_ id: ItemRef) async throws -> Entry {
        guard let e = await entry(id.key) else { throw FlickError.notFound(FlickCode.dlGone.tag(Self.gone)) }
        return e
    }

    // MARK: MediaProvider

    public func status() async -> ServerStatus {
        .online(latencyMs: 0, url: descriptor.baseURL)
    }

    public func libraries() async throws -> [Library] {
        let count = await entries().count
        guard count > 0 else { return [] }
        return [Library(id: Self.me("all"), name: "Downloads", kind: .mixed, itemCount: count)]
    }

    public func home() async throws -> [HomeRow] {
        let entries = await entries()
        var rows: [HomeRow] = []
        let movies = entries.filter { $0.kind != .episode }
        if !movies.isEmpty {
            rows.append(HomeRow(kind: .custom(key: "downloads-movies"), title: "Downloaded movies", items: movies))
        }
        // One row per series, episodes in order.
        let episodes = entries.filter { $0.kind == .episode }
        var names: [String] = []
        for e in episodes {
            let name = Self.series(e) ?? "Episodes"
            if !names.contains(name) { names.append(name) }
        }
        for name in names {
            let items = episodes.filter { (Self.series($0) ?? "Episodes") == name }
            rows.append(HomeRow(kind: .custom(key: "downloads-series-\(name)"), title: name, items: items))
        }
        return rows
    }

    public func items(_ query: ItemQuery) async throws -> Page<MediaItem> {
        let all = await entries().filter { query.kinds.isEmpty || query.kinds.contains($0.kind) }
        let start = min(max(query.start, 0), all.count)
        return Page(items: Array(all[start...].prefix(max(query.limit, 0))), start: query.start, total: all.count)
    }

    public func item(_ id: ItemRef) async throws -> MediaItem {
        try await found(id).media
    }

    public func children(_ id: ItemRef, kind: ItemKind) async throws -> [MediaItem] { [] }

    public func search(_ term: String, limit: Int) async throws -> [MediaItem] {
        let needle = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hits = await entries().filter { m in
            m.title.lowercased().contains(needle) || (Self.series(m)?.lowercased().contains(needle) ?? false)
        }
        return Array(hits.prefix(max(limit, 0)))
    }

    public func similar(_ id: ItemRef, limit: Int) async throws -> [MediaItem] { [] }

    /// The downloaded episodes just before and after this one, in the same series.
    public func adjacentEpisodes(_ id: ItemRef) async throws -> Adjacent {
        let entries = await entries()
        guard let pos = entries.firstIndex(where: { $0.id == id }), entries[pos].kind == .episode else { return Adjacent() }
        let here = entries[pos]
        let sameSeries = { (m: MediaItem) in m.kind == .episode && Self.series(m) == Self.series(here) }
        return Adjacent(previous: entries[..<pos].last(where: sameSeries), next: entries[(pos + 1)...].first(where: sameSeries))
    }

    public func setPlayed(_ id: ItemRef, _ played: Bool) async throws {
        throw FlickError.unsupported(FlickCode.srvUnsupported.tag("Downloads cannot be marked as watched."))
    }

    public func setFavorite(_ id: ItemRef, _ favorite: Bool) async throws {
        throw FlickError.unsupported(FlickCode.srvUnsupported.tag("Downloads cannot be favourited."))
    }

    /// The stored picture of a download.
    public func imageURL(_ image: ImageRef, size: ImageSize) throws -> URL {
        let id = image.item.key
        guard image.item.server == Self.serverID, Self.safeID(id) else {
            throw FlickError.invalid(FlickCode.dlBadID.tag("This download id is not valid."))
        }
        let file = Self.imageFile(directory, id: id, kind: image.kind)
        guard Self.exists(file) else { throw FlickError.notFound(FlickCode.imgOffline.tag("The picture of this download is not stored.")) }
        return file
    }

    public func authHeaders() -> [String: String] { [:] }

    // MARK: PlaybackProvider

    public func playbackInfo(_ id: ItemRef, profile: ClientProfile) async throws -> PlaybackInfo {
        let e = try await found(id)
        guard let source = e.media.sources.first else {
            throw FlickError.playback(FlickCode.dlNoDetails.tag("The details of this download are missing. Remove it and download it again."))
        }
        // The file is here, untouched: only direct play makes sense.
        let policy = ServerPolicy(directPlayAllowed: true, directStreamAllowed: false, transcodeAllowed: false)
        return PlaybackInfo(item: id, offers: [SourceOffer(source: source, policy: policy)])
    }

    public func stream(_ request: StreamRequest) async throws -> StreamTarget {
        StreamTarget(url: try await found(request.item).file)
    }

    /// Nothing to tell: there is no server. (Resume points of downloads are not kept.)
    public func report(_ report: PlaybackReport) async throws {}

    public func markers(_ id: ItemRef) async throws -> [Marker] { [] }
}
#endif
