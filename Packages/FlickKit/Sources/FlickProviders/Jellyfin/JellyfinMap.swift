import Foundation
import FlickCore

/// Jellyfin DTOs → Flick domain model. Port of `DESK/crates/providers/jellyfin/src/map.rs`.
enum JellyfinMap {
    static let ticksPerMs = 10_000

    static func ticksToMs(_ ticks: Int) -> Int { max(ticks, 0) / ticksPerMs }

    static func kind(_ type: String) -> ItemKind {
        switch type {
        case "Movie": .movie
        case "Series": .series
        case "Season": .season
        case "Episode": .episode
        case "BoxSet": .collection
        case "Playlist": .playlist
        case "Person": .person
        case "Folder", "CollectionFolder", "UserView": .folder
        case "MusicVideo": .musicVideo
        case "Video": .video
        case "TvChannel": .tvChannel
        default: .other
        }
    }

    static func itemTypeName(_ kind: ItemKind) -> String? {
        switch kind {
        case .movie: "Movie"
        case .series: "Series"
        case .season: "Season"
        case .episode: "Episode"
        case .collection: "BoxSet"
        case .playlist: "Playlist"
        case .person: "Person"
        case .musicVideo: "MusicVideo"
        case .video: "Video"
        case .tvChannel: "TvChannel"
        case .folder: "Folder"
        case .other: nil
        }
    }

    /// One parser for every date (two per item): configured once, then only
    /// read, which `ISO8601DateFormatter` allows from any thread.
    nonisolated(unsafe) private static let internetDateTime: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// RFC 3339 with any number of fraction digits (Jellyfin sends seven).
    static func parseDateTime(_ text: String?) -> Date? {
        guard var text else { return nil }
        var fraction = 0.0
        if let dot = text.firstIndex(of: "."), text[..<dot].contains("T") {
            let digits = text[text.index(after: dot)...].prefix { $0.isASCII && $0.isNumber }
            fraction = Double("0." + digits) ?? 0
            text.removeSubrange(dot..<text.index(dot, offsetBy: 1 + digits.count))
        }
        return internetDateTime.date(from: text).map { $0.addingTimeInterval(fraction) }
    }

    /// The date part of a Jellyfin date-time.
    static func parseDate(_ text: String?) -> CalendarDate? {
        text.flatMap { $0.count >= 10 ? CalendarDate(String($0.prefix(10))) : nil }
    }

    private static func image(_ server: ServerID, owner: String, kind: ImageKind, type: String, tag: String, dto: BaseItemDto) -> ImageRef {
        let blurhash = dto.imageBlurHashes[type]?[tag]
        // The tag keeps Jellyfin's image type: an episode's "Primary" still is
        // exposed as our Thumb, so the kind alone cannot rebuild the URL.
        return ImageRef(item: ItemRef(server: server, key: owner), kind: kind, tag: "\(type)/\(tag)", blurhash: blurhash)
    }

    static func images(server: ServerID, _ dto: BaseItemDto) -> ImageSet {
        func own(_ type: String, _ kind: ImageKind) -> ImageRef? {
            dto.imageTags[type].map { image(server, owner: dto.id, kind: kind, type: type, tag: $0, dto: dto) }
        }
        var set = ImageSet(
            poster: own("Primary", .poster),
            backdrop: dto.backdropImageTags.first.map { image(server, owner: dto.id, kind: .backdrop, type: "Backdrop", tag: $0, dto: dto) },
            thumb: own("Thumb", .thumb),
            logo: own("Logo", .logo),
            banner: own("Banner", .banner)
        )
        // Episodes and seasons inherit artwork from their series.
        if set.backdrop == nil, let id = dto.parentBackdropItemId, let tag = dto.parentBackdropImageTags.first {
            set.backdrop = image(server, owner: id, kind: .backdrop, type: "Backdrop", tag: tag, dto: dto)
        }
        if set.logo == nil, let id = dto.parentLogoItemId, let tag = dto.parentLogoImageTag {
            set.logo = image(server, owner: id, kind: .logo, type: "Logo", tag: tag, dto: dto)
        }
        if set.thumb == nil, let id = dto.parentThumbItemId, let tag = dto.parentThumbImageTag {
            set.thumb = image(server, owner: id, kind: .thumb, type: "Thumb", tag: tag, dto: dto)
        }
        if kind(dto.type) == .episode {
            // The episode "Primary" is a 16:9 still: use it as thumb, and the
            // series poster as poster so grids stay uniform.
            if set.thumb == nil, var still = set.poster {
                set.poster = nil
                still.kind = .thumb
                set.thumb = still
            }
            if let id = dto.seriesId, let tag = dto.seriesPrimaryImageTag {
                set.poster = image(server, owner: id, kind: .poster, type: "Primary", tag: tag, dto: dto)
            }
        }
        return set
    }

    private static func userState(_ u: UserItemData?) -> UserState {
        guard let u else { return UserState() }
        return UserState(
            played: u.played, playCount: u.playCount, positionMs: ticksToMs(u.playbackPositionTicks),
            favorite: u.isFavorite, lastPlayed: parseDateTime(u.lastPlayedDate), unplayedCount: u.unplayedItemCount
        )
    }

    private static func role(_ type: String?) -> PersonRole {
        switch type {
        case "Actor": .actor
        case "Director": .director
        case "Writer": .writer
        case "Producer": .producer
        case "Composer": .composer
        case "GuestStar": .guestStar
        default: .other
        }
    }

    static func item(server: ServerID, _ dto: BaseItemDto) -> MediaItem {
        let k = kind(dto.type)
        var item = MediaItem(id: ItemRef(server: server, key: dto.id), kind: k, title: dto.name ?? "")
        item.readAt = Date()
        item.sortTitle = dto.sortName
        item.originalTitle = dto.originalTitle.flatMap { $0 == dto.name ? nil : $0 }
        item.originalLanguage = TextRules.guessOriginalLanguage(dto.originalTitle, countries: dto.productionLocations)
        item.tagline = dto.taglines.first
        item.overview = dto.overview
        item.year = dto.productionYear
        item.premiereDate = parseDate(dto.premiereDate)
        item.runtimeMs = dto.runTimeTicks.map(ticksToMs)
        item.officialRating = dto.officialRating
        item.communityRating = dto.communityRating
        item.criticRating = dto.criticRating
        item.genres = dto.genres
        item.studios = dto.studios.map(\.name)
        item.credits = dto.people.map { p in
            Credit(
                person: ItemRef(server: server, key: p.id),
                name: p.name,
                role: role(p.type),
                character: p.role.flatMap { $0.isEmpty ? nil : $0 },
                image: p.primaryImageTag.map {
                    ImageRef(item: ItemRef(server: server, key: p.id), kind: .poster, tag: "Primary/\($0)", blurhash: nil)
                }
            )
        }
        item.images = images(server: server, dto)
        item.user = userState(dto.userData)
        item.externalIds = externalIds(dto)
        item.childCount = dto.childCount ?? dto.recursiveItemCount
        item.addedAt = parseDateTime(dto.dateCreated)
        if k == .episode || k == .season {
            item.episode = EpisodeInfo(
                series: dto.seriesId.map { ItemRef(server: server, key: $0) },
                seriesTitle: dto.seriesName,
                season: dto.seasonId.map { ItemRef(server: server, key: $0) },
                seasonNumber: k == .season ? dto.indexNumber : dto.parentIndexNumber,
                episodeNumber: k == .episode ? dto.indexNumber : nil,
                episodeNumberEnd: dto.indexNumberEnd
            )
        }
        item.sources = dto.mediaSources.map(source)
        return item
    }

    static func library(server: ServerID, _ dto: BaseItemDto) -> Library {
        let kind: LibraryKind = switch dto.collectionType {
        case "movies": .movies
        case "tvshows": .shows
        case "music": .music
        case "photos": .photos
        case "musicvideos": .musicVideos
        case "homevideos": .homeVideos
        case "livetv": .liveTV
        case nil, "mixed": .mixed
        default: .other
        }
        return Library(
            id: ItemRef(server: server, key: dto.id),
            name: dto.name ?? "",
            kind: kind,
            // `ChildCount` is the top-level folders, not the titles: the
            // provider counts those separately.
            itemCount: nil,
            image: images(server: server, dto).poster
        )
    }

    private static func range(_ s: MediaStream) -> DynamicRange {
        let base = s.videoRangeType.map(DynamicRange.fromJellyfinRangeType) ?? .unknown
        guard case .dolbyVision(_, let compat, let enhancementLayer) = base else { return base }
        let resolved: DolbyVisionCompat = switch s.dvBlSignalCompatibilityId {
        case 0: .none
        case 1, 6: .hdr10
        case 2: .sdr
        case 4: .hlg
        default: compat
        }
        return .dolbyVision(profile: s.dvProfile, compat: resolved, enhancementLayer: enhancementLayer || s.elPresentFlag == 1)
    }

    private static func spatial(_ s: MediaStream) -> SpatialAudio? {
        let hay = "\(s.profile ?? "") \(s.displayTitle ?? "")".lowercased()
        if hay.contains("atmos") { return .dolbyAtmos }
        if hay.contains("dts:x") || hay.contains("dts-x") { return .dtsX }
        return nil
    }

    static func source(_ src: MediaSourceInfo) -> MediaSource {
        var out = MediaSource(
            id: src.id, name: src.name, container: src.container,
            sizeBytes: src.size.map { max($0, 0) }, bitrate: src.bitrate.map { max($0, 0) },
            durationMs: src.runTimeTicks.map(ticksToMs)
        )
        for s in src.mediaStreams {
            let codec = s.codec ?? ""
            switch s.type {
            case "Video":
                out.video.append(VideoStream(
                    index: s.index, codec: .parse(codec), profile: s.profile, level: s.level,
                    width: s.width ?? 0, height: s.height ?? 0, bitDepth: s.bitDepth,
                    frameRate: s.realFrameRate ?? s.averageFrameRate, bitrate: s.bitRate.map { max($0, 0) },
                    range: range(s), interlaced: s.isInterlaced, title: s.title, isDefault: s.isDefault
                ))
            case "Audio":
                out.audio.append(AudioStream(
                    index: s.index, codec: .parse(codec, profile: s.profile), profile: s.profile,
                    channels: s.channels ?? 2, channelLayout: s.channelLayout, sampleRate: s.sampleRate,
                    bitrate: s.bitRate.map { max($0, 0) }, spatial: spatial(s), language: s.language,
                    title: s.title ?? s.displayTitle, isDefault: s.isDefault,
                    isCommentary: s.title.map { $0.lowercased().contains("comment") } ?? false
                ))
            case "Subtitle":
                out.subtitles.append(SubtitleStream(
                    index: s.index, format: .parse(codec), language: s.language, title: s.title ?? s.displayTitle,
                    forced: s.isForced, hearingImpaired: s.isHearingImpaired, isDefault: s.isDefault,
                    external: s.isExternal, deliveryPath: s.deliveryUrl
                ))
            default:
                break
            }
        }
        return out
    }

    static func marker(_ seg: MediaSegmentDto) -> Marker? {
        let kind: MarkerKind
        switch seg.type {
        case "Intro": kind = .intro
        case "Outro": kind = .credits
        case "Recap": kind = .recap
        case "Preview": kind = .preview
        case "Commercial": kind = .commercial
        default: return nil
        }
        return Marker(kind: kind, startMs: ticksToMs(seg.startTicks), endMs: ticksToMs(seg.endTicks))
    }

    static func externalIds(_ dto: BaseItemDto) -> ExternalIds {
        ExternalIds(imdb: dto.providerIds["Imdb"], tmdb: dto.providerIds["Tmdb"], tvdb: dto.providerIds["Tvdb"])
    }
}
