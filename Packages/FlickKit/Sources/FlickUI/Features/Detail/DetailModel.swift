import Foundation
import Observation
import FlickCore
import FlickCatalog

/// What a title's page shows. Port of the data side of `Detail.tsx`: the
/// item (the cached copy first, then the server's), its seasons and the
/// episodes of the open one, or its children, and similar titles. Watched and
/// favourite change at once and are undone, with a notice, when the server
/// refuses.
@MainActor @Observable
final class DetailModel {
    nonisolated static let similarLimit = 24

    let id: ItemRef
    private(set) var item: MediaItem?
    /// Seasons of a series.
    private(set) var seasons: [MediaItem] = []
    /// Episodes of a season, titles of a collection or playlist.
    private(set) var children: [MediaItem]?
    private(set) var similar: [MediaItem] = []
    /// True once the seasons or children were asked for, whatever the answer.
    private(set) var childrenLoaded = false
    /// Why the title could not be read; only set while there is nothing to show.
    private(set) var loadError: String?
    /// The last toggle the server refused; the page shows it until the next try.
    var notice: String?

    /// The season the person picked; until then the next one to watch.
    var selectedSeason: ItemRef?

    /// Observed: the episodes row reads them through `episodes(season:)` and
    /// `episodesFailed(season:)`, and nothing else tells it they arrived (it
    /// span forever on a page loaded from a server).
    private var episodesBySeason: [ItemRef: [MediaItem]] = [:]
    private var failedSeasons: Set<ItemRef> = []
    @ObservationIgnored private var inFlight: Set<ItemFlag> = []
    @ObservationIgnored private var loadingSeasons: Set<ItemRef> = []
    /// What the server has: the latest copy read (as the person last left
    /// it), with the flags it confirmed since. A refused toggle goes back to it.
    @ObservationIgnored private var confirmed: UserState?
    @ObservationIgnored private let catalog: Catalog?
    @ObservationIgnored private let servers: @MainActor () -> [ServerDescriptor]
    @ObservationIgnored private let overlay: @MainActor (MediaItem) -> MediaItem
    @ObservationIgnored private let commit: @MainActor (ItemRef, FlagOverride) -> Void

    /// - `servers`: the connected, enabled servers (read in the view's body, so the page follows them).
    /// - `overlay`: the item as the person last left it (`AppModel.overridden`).
    /// - `commit`: tells the app what the server now has (only the flag that changed), so every card follows.
    init(id: ItemRef, catalog: Catalog,
         servers: @escaping @MainActor () -> [ServerDescriptor] = { [] },
         overlay: @escaping @MainActor (MediaItem) -> MediaItem = { $0 },
         commit: @escaping @MainActor (ItemRef, FlagOverride) -> Void = { _, _ in }) {
        self.id = id
        self.catalog = catalog
        self.servers = servers
        self.overlay = overlay
        self.commit = commit
    }

    /// Fixed content (debug demo, previews): `load()` does nothing.
    init(item: MediaItem, seasons: [MediaItem] = [], episodes: [ItemRef: [MediaItem]] = [:], children: [MediaItem]? = nil,
         similar: [MediaItem] = [], servers: @escaping @MainActor () -> [ServerDescriptor] = { [] }) {
        self.id = item.id
        self.catalog = nil
        self.item = item
        self.confirmed = item.user
        self.seasons = seasons
        self.episodesBySeason = episodes
        self.children = children
        self.similar = similar
        self.childrenLoaded = true
        self.servers = servers
        self.overlay = { $0 }
        self.commit = { _, _ in }
    }

    // MARK: Loading

    /// Paints the cached copy, replaces it with the server's, then reads
    /// what hangs off it. A failure to read similar titles is not one.
    /// Called again once the person changed something from the app (a
    /// playback left, a toggle): the open season's episodes are read again too.
    func load(refreshing: Bool = false) async {
        guard let catalog else { return }
        let reloading = childrenLoaded
        if item == nil, let cached = await catalog.cachedItem(id) { adopt(cached) }
        do {
            adopt(try await catalog.item(id))
            loadError = nil
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            if item == nil { loadError = errorText(error) }
            // Pull to refresh: the page stays as it was, with the reason.
            else if refreshing { notice = errorText(error) }
        }
        guard let kind = item?.kind else { return }
        let id = id
        async let found: [MediaItem] = (try? await catalog.similar(id, limit: Self.similarLimit)) ?? []
        switch kind {
        case .series:
            seasons = (try? await catalog.children(id, kind: .series)) ?? seasons
            await loadEpisodes(force: reloading)
        case .season, .collection, .playlist:
            if let list = try? await catalog.children(id, kind: kind) { children = list }
        default: break
        }
        childrenLoaded = true
        let similar = await found
        guard !Task.isCancelled else { return }
        self.similar = similar
    }

    /// Pull to refresh: forgets the cached copy so the server is read again.
    /// A failure keeps the page and says why (`notice`).
    func refresh() async {
        guard let catalog else { return }
        notice = nil
        await catalog.invalidateItem(id)
        await load(refreshing: true)
    }

    /// Takes a newer copy of the title, as the person last left it: it is
    /// what the server has. Flags still being sent keep their optimistic value.
    private func adopt(_ listed: MediaItem) {
        var next = overlay(listed)
        confirmed = next.user
        if let current = item?.user {
            for flag in inFlight { next.user = Self.copy(flag, from: current, to: next.user) }
        }
        item = next
    }

    /// `to` with the fields of `flag` taken from `from`.
    private static func copy(_ flag: ItemFlag, from: UserState, to: UserState) -> UserState {
        var user = to
        switch flag {
        case .played:
            user.played = from.played
            user.positionMs = from.positionMs
        case .favorite:
            user.favorite = from.favorite
        }
        return user
    }

    /// The open season: the one picked, else the first with something left
    /// to watch, else the first.
    var currentSeason: ItemRef? {
        if let selectedSeason { return selectedSeason }
        return (seasons.first { ($0.user.unplayedCount ?? 1) > 0 } ?? seasons.first)?.id
    }

    /// The episodes of `season` once they are loaded.
    func episodes(season: ItemRef) -> [MediaItem]? { episodesBySeason[season] }

    /// Whether the open season's episodes could not be read.
    func episodesFailed(season: ItemRef) -> Bool { failedSeasons.contains(season) }

    /// Reads the open season's episodes (once; `force` after a failure).
    func loadEpisodes(force: Bool = false) async {
        guard let catalog, let season = currentSeason else { return }
        if !force, episodesBySeason[season] != nil { return }
        guard loadingSeasons.insert(season).inserted else { return }
        defer { loadingSeasons.remove(season) }
        failedSeasons.remove(season)
        do {
            episodesBySeason[season] = try await catalog.children(season, kind: .season)
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            failedSeasons.insert(season)
        }
    }

    // MARK: Servers

    /// The title's servers, its own first; empty unless there is a choice.
    var sources: [ServerDescriptor] {
        guard let item else { return [] }
        return ServerSources.resolve([item.id] + item.alternates, servers: servers())
    }

    /// The other servers that have this title (the desktop's "Also on").
    var alsoOn: [ServerDescriptor] {
        guard let item else { return [] }
        return sources.filter { $0.id != item.id.server }
    }

    // MARK: Flags

    func toggleFavorite() async { await flip(.favorite) }
    func togglePlayed() async { await flip(.played) }

    /// Applies the change at once, asks the server, and undoes it (saying
    /// so) when the server refuses.
    private func flip(_ flag: ItemFlag) async {
        guard let shown = item?.user, inFlight.insert(flag).inserted else { return }
        defer { inFlight.remove(flag) }
        let patch = FlagOverride.toggling(flag, of: shown)
        item?.user = patch.applied(to: shown)
        notice = nil
        do {
            if let catalog {
                switch flag {
                case .played: try await catalog.setPlayed(id, patch.played ?? false)
                case .favorite: try await catalog.setFavorite(id, patch.favorite ?? false)
                }
            }
            confirmed = patch.applied(to: confirmed ?? shown)
            commit(id, patch)
        } catch {
            // Only what this toggle changed goes back, to what the server has
            // now (a newer copy may have been read meanwhile).
            if let current = item?.user { item?.user = Self.copy(flag, from: confirmed ?? shown, to: current) }
            notice = (error as? FlickError)?.message ?? error.localizedDescription
        }
    }
}
