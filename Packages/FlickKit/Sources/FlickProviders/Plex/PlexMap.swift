import Foundation
import FlickCore

/// Plex payloads → Flick domain model. Port of `DESK/crates/providers/plex/src/map.rs`.
enum PlexMap {
    static func kind(_ type: String) -> ItemKind {
        switch type {
        case "movie": .movie
        case "show": .series
        case "season": .season
        case "episode": .episode
        case "collection": .collection
        case "playlist": .playlist
        case "clip": .video
        default: .other
        }
    }

    /// Plex numeric `type` used by `/library/sections/{id}/all?type=`.
    static func typeNumber(_ kind: ItemKind) -> Int? {
        switch kind {
        case .movie: 1
        case .series: 2
        case .season: 3
        case .episode: 4
        case .collection: 18
        default: nil
        }
    }

    private static func image(_ server: ServerID, _ ratingKey: String, _ kind: ImageKind, _ path: String?) -> ImageRef? {
        // Plex image paths are server-relative and already cache-busted
        // (`/library/metadata/1/thumb/1712345678`): the path *is* the tag.
        guard let path, !path.isEmpty else { return nil }
        return ImageRef(item: ItemRef(server: server, key: ratingKey), kind: kind, tag: path, blurhash: nil)
    }

    static func images(server: ServerID, _ m: PlexMetadata) -> ImageSet {
        let key = m.ratingKey
        switch kind(m.type) {
        case .episode:
            return ImageSet(
                poster: image(server, key, .poster, m.grandparentThumb ?? m.parentThumb),
                backdrop: image(server, key, .backdrop, m.grandparentArt ?? m.art),
                thumb: image(server, key, .thumb, m.thumb)
            )
        case .season:
            return ImageSet(
                poster: image(server, key, .poster, m.thumb ?? m.parentThumb),
                backdrop: image(server, key, .backdrop, m.art)
            )
        default:
            return ImageSet(poster: image(server, key, .poster, m.thumb), backdrop: image(server, key, .backdrop, m.art))
        }
    }

    private static func fromUnix(_ timestamp: Int?) -> Date? {
        timestamp.map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }

    private static func externalIds(_ m: PlexMetadata) -> ExternalIds {
        func pick(_ scheme: String) -> String? {
            m.guids.lazy.compactMap { $0.id.hasPrefix(scheme) ? String($0.id.dropFirst(scheme.count)) : nil }.first
        }
        return ExternalIds(imdb: pick("imdb://"), tmdb: pick("tmdb://"), tvdb: pick("tvdb://"))
    }

    private static func credits(_ server: ServerID, _ tags: [PlexTag], _ role: PersonRole) -> [Credit] {
        tags.map { t in
            Credit(
                person: ItemRef(server: server, key: t.id.map(String.init) ?? "tag:\(t.tag)"),
                name: t.tag, role: role, character: t.role, image: nil
            )
        }
    }

    static func item(server: ServerID, _ m: PlexMetadata) -> MediaItem {
        let k = kind(m.type)
        var item = MediaItem(id: ItemRef(server: server, key: m.ratingKey), kind: k, title: m.title)
        item.readAt = Date()
        item.sortTitle = m.titleSort
        item.originalTitle = m.originalTitle
        item.originalLanguage = TextRules.guessOriginalLanguage(m.originalTitle, countries: m.countries.map(\.tag))
        item.tagline = m.tagline
        item.overview = m.summary.flatMap { $0.isEmpty ? nil : $0 }
        item.year = m.year
        item.premiereDate = m.originallyAvailableAt.flatMap { CalendarDate($0) }
        item.runtimeMs = m.duration
        item.officialRating = m.contentRating
        item.communityRating = m.audienceRating
        item.criticRating = m.rating
        item.genres = m.genres.map(\.tag)
        item.studios = m.studio.map { [$0] } ?? []
        item.credits = credits(server, m.roles, .actor) + credits(server, m.directors, .director) + credits(server, m.writers, .writer)
        item.images = images(server: server, m)
        let unplayed = m.leafCount.map { max($0 - (m.viewedLeafCount ?? 0), 0) }
        item.user = UserState(
            played: k == .series || k == .season ? unplayed == 0 : (m.viewCount ?? 0) > 0,
            playCount: m.viewCount ?? 0,
            positionMs: m.viewOffset ?? 0,
            // Plex has no favourites on library items; the provider marks
            // Watchlist titles (see `PlexWatchlist`).
            favorite: false,
            lastPlayed: fromUnix(m.lastViewedAt),
            unplayedCount: unplayed
        )
        item.externalIds = externalIds(m)
        item.childCount = m.childCount ?? m.leafCount
        item.addedAt = fromUnix(m.addedAt)
        if k == .episode || k == .season {
            let series = k == .episode ? m.grandparentRatingKey : m.parentRatingKey
            let season = k == .episode ? m.parentRatingKey : nil
            item.episode = EpisodeInfo(
                series: series.map { ItemRef(server: server, key: $0) },
                seriesTitle: k == .episode ? m.grandparentTitle : m.parentTitle,
                season: season.map { ItemRef(server: server, key: $0) },
                seasonNumber: k == .season ? m.index : m.parentIndex,
                episodeNumber: k == .episode ? m.index : nil,
                episodeNumberEnd: nil
            )
        }
        item.sources = m.media.map(source)
        return item
    }

    static func library(server: ServerID, _ d: PlexDirectory) -> Library {
        let kind: LibraryKind = switch d.type {
        case "movie": .movies
        case "show": .shows
        case "artist": .music
        case "photo": .photos
        default: .other
        }
        let id = ItemRef(server: server, key: "section:\(d.key)")
        return Library(
            id: id, name: d.title, kind: kind, itemCount: nil,
            image: (d.thumb ?? d.composite).map { ImageRef(item: id, kind: .poster, tag: $0, blurhash: nil) }
        )
    }

    static func range(_ s: PlexStream) -> DynamicRange {
        if s.doviPresent == true || s.doviProfile != nil {
            let compat: DolbyVisionCompat = switch s.doviBLCompatID {
            case 0: .none
            case 2: .sdr
            case 4: .hlg
            default: .hdr10
            }
            return .dolbyVision(profile: s.doviProfile, compat: compat, enhancementLayer: s.doviELPresent == true)
        }
        let title = s.extendedDisplayTitle ?? s.displayTitle ?? ""
        switch s.colorTrc {
        case "smpte2084"? where title.contains("HDR10+"): return .hdr10Plus
        case "smpte2084"?: return .hdr10
        case "arib-std-b67"?: return .hlg
        case _?: return .sdr
        // Untagged 8-bit video is SDR in practice; untagged 10-bit stays
        // unknown and is resolved at runtime from the player's video params.
        case nil: return (s.bitDepth ?? 8) <= 8 ? .sdr : .unknown
        }
    }

    private static func spatial(_ s: PlexStream) -> SpatialAudio? {
        let text = "\(s.profile ?? "") \(s.displayTitle ?? "") \(s.extendedDisplayTitle ?? "")".lowercased()
        if text.contains("atmos") { return .dolbyAtmos }
        if text.contains("dts:x") || text.contains("dts-x") { return .dtsX }
        return nil
    }

    /// One `Media` = one version. Multi-part media (CD1/CD2) exposes its first
    /// part; stacked files are rare in modern libraries.
    static func source(_ media: PlexMedia) -> MediaSource {
        let part = media.parts.first
        var out = MediaSource(
            id: String(media.id), name: media.title, container: part?.container ?? media.container,
            sizeBytes: part?.size, bitrate: media.bitrate.map { $0 * 1000 },
            durationMs: media.duration ?? part?.duration
        )
        guard let part else { return out }
        for (position, s) in part.streams.enumerated() {
            // Plex stream ids are global; the player needs per-type ordering,
            // which it derives from `index`. Fall back to position when absent.
            let index = s.index ?? position
            let codec = s.codec ?? ""
            let lang = s.languageTag ?? s.languageCode
            switch s.streamType {
            case 1:
                out.video.append(VideoStream(
                    index: index, codec: .parse(codec), profile: s.profile, level: s.level,
                    width: s.width ?? 0, height: s.height ?? 0, bitDepth: s.bitDepth, frameRate: s.frameRate,
                    bitrate: s.bitrate.map { $0 * 1000 }, range: range(s), interlaced: s.scanType == "interlaced",
                    title: s.title, isDefault: (s.isDefault ?? false) || (s.selected ?? false)
                ))
            case 2:
                out.audio.append(AudioStream(
                    index: index, codec: .parse(codec, profile: s.profile), profile: s.profile,
                    channels: s.channels ?? 2, channelLayout: s.audioChannelLayout, sampleRate: s.samplingRate,
                    bitrate: s.bitrate.map { $0 * 1000 }, spatial: spatial(s), language: lang,
                    title: s.title ?? s.displayTitle, isDefault: (s.selected ?? false) || (s.isDefault ?? false),
                    isCommentary: s.title.map { $0.lowercased().contains("comment") } ?? false
                ))
            case 3:
                out.subtitles.append(SubtitleStream(
                    index: s.index ?? 10_000 + s.id, format: .parse(codec), language: lang, title: s.title ?? s.displayTitle,
                    forced: s.forced ?? false, hearingImpaired: s.hearingImpaired ?? false, isDefault: s.selected ?? false,
                    external: s.key != nil, deliveryPath: s.key
                ))
            default:
                break
            }
        }
        return out
    }

    static func markers(_ m: PlexMetadata) -> [Marker] {
        m.markers.compactMap { mk in
            let kind: MarkerKind
            switch mk.type {
            case "intro": kind = .intro
            case "credits": kind = .credits
            case "commercial": kind = .commercial
            default: return nil
            }
            return Marker(kind: kind, startMs: mk.startTimeOffset, endMs: mk.endTimeOffset)
        }
    }
}
