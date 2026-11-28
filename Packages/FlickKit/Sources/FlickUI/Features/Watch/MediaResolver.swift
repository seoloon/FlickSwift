import FlickCore
import FlickCatalog
import FlickServer

/// A shared title and the person's own servers. Port of `resolve` and
/// `media_ref_for` in `DESK/app/src/flicksync.rs`. On the main actor: its
/// callers and their catalogue lookups are.
@MainActor
enum MediaResolver {
    /// Finds the shared title on one of the person's servers: same provider
    /// **and** same server id, on a connection that is connected and turned
    /// on. Ids are never assumed interchangeable between servers or
    /// providers (#23-24). `item`: whether that server has the title (a
    /// connection of another profile is not loaded, and answers no).
    static func resolve(_ m: MediaRef, servers: [ServerEntry], item: (ItemRef) async -> Bool) async -> ItemRef? {
        let kind: ProviderKind = switch m.provider {
        case .jellyfin: .jellyfin
        case .plex: .plex
        }
        for entry in servers where entry.connected && !entry.server.disabled && entry.server.kind == kind && entry.server.remoteID == m.serverID {
            let ref = ItemRef(server: entry.server.id, key: m.mediaID)
            if await item(ref) { return ref }
        }
        return nil
    }

    /// What the room is told about a title: its identity, nothing else.
    static func mediaRef(for item: MediaItem, server: ServerDescriptor) throws(FlickError) -> MediaRef {
        let type: MediaType
        var season: String?
        var episode: String?
        var title = item.title
        switch item.kind {
        case .movie:
            type = .movie
        case .episode:
            type = .episode
            season = item.episode?.season?.key
            episode = item.id.key
            if let series = item.episode?.seriesTitle { title = "\(series) \u{B7} \(item.title)" }
        default:
            throw .invalid(FlickCode.syncKind.tag("Only movies and episodes can be watched together."))
        }
        let provider: SyncProvider = switch server.kind {
        case .jellyfin: .jellyfin
        case .plex: .plex
        }
        let media = MediaRef(
            provider: provider, serverID: server.remoteID, mediaID: item.id.key, mediaType: type,
            seasonID: season, episodeID: episode,
            // 120 characters as the desktop counts them (Unicode scalars).
            title: String(String.UnicodeScalarView(title.unicodeScalars.prefix(120))),
            durationSecs: item.runtimeMs.map { Double($0) / 1000 }
        )
        do throws(SyncError) {
            try media.validate()
        } catch {
            throw error.flickError
        }
        return media
    }
}

extension UserMessage {
    /// The error a person reads for this message, with its code (`into_error`).
    var flickError: FlickError { .other(code.tag(text)) }
}

extension SyncError {
    /// Never the protocol's text: the sentence of its `UserMessage`.
    var flickError: FlickError { userMessage.flickError }
}
