import Foundation

// Provider-agnostic catalogue entities. The UI only ever sees these types.

public enum ItemKind: String, Hashable, Codable, Sendable, CaseIterable {
    case movie, series, season, episode, collection, playlist, person, folder, musicVideo, video, tvChannel, other

    public var isPlayable: Bool {
        switch self {
        case .movie, .episode, .musicVideo, .video, .tvChannel: true
        default: false
        }
    }
}

/// Artwork role. Providers map their own naming onto these.
public enum ImageKind: String, Hashable, Codable, Sendable, CaseIterable {
    case poster, backdrop, thumb, logo, banner
}

/// Opaque handle to a server-side image, resolved to an authenticated URL by
/// its provider so credentials never leave the provider.
public struct ImageRef: Hashable, Codable, Sendable {
    public var item: ItemRef
    public var kind: ImageKind
    /// Provider-specific locator (Jellyfin image tag, Plex relative path).
    public var tag: String
    /// Optional blurhash (Jellyfin) for instant low-res placeholders.
    public var blurhash: String?

    public init(item: ItemRef, kind: ImageKind, tag: String, blurhash: String? = nil) {
        self.item = item
        self.kind = kind
        self.tag = tag
        self.blurhash = blurhash
    }
}

public struct ImageSet: Hashable, Codable, Sendable {
    public var poster: ImageRef?
    public var backdrop: ImageRef?
    public var thumb: ImageRef?
    public var logo: ImageRef?
    public var banner: ImageRef?

    public init(poster: ImageRef? = nil, backdrop: ImageRef? = nil, thumb: ImageRef? = nil, logo: ImageRef? = nil, banner: ImageRef? = nil) {
        self.poster = poster
        self.backdrop = backdrop
        self.thumb = thumb
        self.logo = logo
        self.banner = banner
    }
}

/// Size buckets used everywhere artwork is requested: bounded set so the
/// on-disk cache has a high hit rate and the server can cache its resizes.
public enum ImageSize: String, Hashable, Codable, Sendable, CaseIterable {
    /// ~160 px wide: list thumbnails, blurred background source.
    case tiny
    /// ~360 px: poster cards.
    case card
    /// ~720 px: large cards, detail posters.
    case large
    /// ~1920 px: hero backdrops.
    case hero
    /// Original resolution (4K TVs in Flick Frame).
    case original

    public var maxWidth: Int? {
        switch self {
        case .tiny: 160
        case .card: 360
        case .large: 720
        case .hero: 1920
        case .original: nil
        }
    }
}

/// A day without time or zone (Rust's `NaiveDate`), encoded `"YYYY-MM-DD"`.
public struct CalendarDate: Hashable, Comparable, Codable, Sendable, LosslessStringConvertible {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Parses exactly `YYYY-MM-DD` with a valid month and day.
    public init?(_ description: String) {
        let parts = description.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...Self.daysIn(month: month, year: year)).contains(day)
        else { return nil }
        self.init(year: year, month: month, day: day)
    }

    public var description: String {
        func pad(_ n: Int, _ width: Int) -> String {
            let digits = String(n)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        return "\(pad(year, 4))-\(pad(month, 2))-\(pad(day, 2))"
    }

    public static func < (lhs: CalendarDate, rhs: CalendarDate) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    private static func daysIn(month: Int, year: Int) -> Int {
        switch month {
        case 2: (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let date = CalendarDate(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "invalid date `\(text)`")
        }
        self = date
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// Per-user state of an item, owned by the server.
public struct UserState: Hashable, Codable, Sendable {
    public var played: Bool
    public var playCount: Int
    public var positionMs: Int
    public var favorite: Bool
    public var lastPlayed: Date?
    /// Unplayed children (series/season).
    public var unplayedCount: Int?

    public init(played: Bool = false, playCount: Int = 0, positionMs: Int = 0, favorite: Bool = false, lastPlayed: Date? = nil, unplayedCount: Int? = nil) {
        self.played = played
        self.playCount = playCount
        self.positionMs = positionMs
        self.favorite = favorite
        self.lastPlayed = lastPlayed
        self.unplayedCount = unplayedCount
    }

    /// Fraction watched in `[0, 1]`, if a runtime is known.
    public func progress(runtimeMs: Int?) -> Double? {
        guard let runtime = runtimeMs, runtime > 0, positionMs > 0 else { return nil }
        return min(max(Double(positionMs) / Double(runtime), 0), 1)
    }
}

public enum PersonRole: String, Hashable, Codable, Sendable, CaseIterable {
    case actor, director, writer, producer, composer, guestStar, other
}

public struct Credit: Hashable, Codable, Sendable {
    public var person: ItemRef
    public var name: String
    public var role: PersonRole
    /// Character name for actors, job title otherwise.
    public var character: String?
    public var image: ImageRef?

    public init(person: ItemRef, name: String, role: PersonRole, character: String? = nil, image: ImageRef? = nil) {
        self.person = person
        self.name = name
        self.role = role
        self.character = character
        self.image = image
    }
}

/// External database identifiers; used to merge the same title found on
/// several servers into one card.
public struct ExternalIds: Hashable, Codable, Sendable {
    public var imdb: String?
    public var tmdb: String?
    public var tvdb: String?

    public init(imdb: String? = nil, tmdb: String? = nil, tvdb: String? = nil) {
        self.imdb = imdb
        self.tmdb = tmdb
        self.tvdb = tvdb
    }

    public var isEmpty: Bool {
        imdb == nil && tmdb == nil && tvdb == nil
    }

    /// True when both sides share at least one identical external id (ASCII case ignored).
    public func matches(_ other: ExternalIds) -> Bool {
        func eq(_ a: String?, _ b: String?) -> Bool {
            guard let a, let b else { return false }
            return a.asciiLowercased() == b.asciiLowercased()
        }
        return eq(imdb, other.imdb) || eq(tmdb, other.tmdb) || eq(tvdb, other.tvdb)
    }
}

extension String {
    /// Rust's `to_ascii_lowercase`: only A–Z change.
    func asciiLowercased() -> String {
        String(decoding: utf8.map { (65...90).contains($0) ? $0 + 32 : $0 }, as: UTF8.self)
    }
}

/// Episode/season placement inside a series.
public struct EpisodeInfo: Hashable, Codable, Sendable {
    public var series: ItemRef?
    public var seriesTitle: String?
    public var season: ItemRef?
    public var seasonNumber: Int?
    public var episodeNumber: Int?
    public var episodeNumberEnd: Int?

    public init(series: ItemRef? = nil, seriesTitle: String? = nil, season: ItemRef? = nil, seasonNumber: Int? = nil, episodeNumber: Int? = nil, episodeNumberEnd: Int? = nil) {
        self.series = series
        self.seriesTitle = seriesTitle
        self.season = season
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.episodeNumberEnd = episodeNumberEnd
    }
}

public struct MediaItem: Hashable, Codable, Sendable {
    public var id: ItemRef
    public var kind: ItemKind
    public var title: String
    public var sortTitle: String?
    public var originalTitle: String?
    /// Language the title was made in (ISO 639-1), when the server's metadata says.
    public var originalLanguage: String?
    public var tagline: String?
    public var overview: String?
    public var year: Int?
    public var premiereDate: CalendarDate?
    public var runtimeMs: Int?
    public var officialRating: String?
    public var communityRating: Double?
    public var criticRating: Double?
    public var genres: [String]
    public var studios: [String]
    public var credits: [Credit]
    public var images: ImageSet
    public var user: UserState
    public var episode: EpisodeInfo?
    public var externalIds: ExternalIds
    public var childCount: Int?
    public var addedAt: Date?
    /// Technical sources; only populated on detail fetches.
    public var sources: [MediaSource]
    /// The same title on other servers (merged by external ids).
    public var alternates: [ItemRef]
    /// When the app read this copy from its server (stamped by the providers,
    /// kept by the caches). `AppModel` lets a playback override yield only to a
    /// copy read after the Stop answer. Not part of the public initialiser.
    public var readAt: Date?

    /// Every field but the first three is optional, as providers fill them in later.
    public init(
        id: ItemRef,
        kind: ItemKind,
        title: String,
        sortTitle: String? = nil,
        originalTitle: String? = nil,
        originalLanguage: String? = nil,
        tagline: String? = nil,
        overview: String? = nil,
        year: Int? = nil,
        premiereDate: CalendarDate? = nil,
        runtimeMs: Int? = nil,
        officialRating: String? = nil,
        communityRating: Double? = nil,
        criticRating: Double? = nil,
        genres: [String] = [],
        studios: [String] = [],
        credits: [Credit] = [],
        images: ImageSet = ImageSet(),
        user: UserState = UserState(),
        episode: EpisodeInfo? = nil,
        externalIds: ExternalIds = ExternalIds(),
        childCount: Int? = nil,
        addedAt: Date? = nil,
        sources: [MediaSource] = [],
        alternates: [ItemRef] = []
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.sortTitle = sortTitle
        self.originalTitle = originalTitle
        self.originalLanguage = originalLanguage
        self.tagline = tagline
        self.overview = overview
        self.year = year
        self.premiereDate = premiereDate
        self.runtimeMs = runtimeMs
        self.officialRating = officialRating
        self.communityRating = communityRating
        self.criticRating = criticRating
        self.genres = genres
        self.studios = studios
        self.credits = credits
        self.images = images
        self.user = user
        self.episode = episode
        self.externalIds = externalIds
        self.childCount = childCount
        self.addedAt = addedAt
        self.sources = sources
        self.alternates = alternates
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, title, sortTitle, originalTitle, originalLanguage, tagline, overview, year, premiereDate
        case runtimeMs, officialRating, communityRating, criticRating, genres, studios, credits, images, user
        case episode, externalIds, childCount, addedAt, sources, alternates, readAt
    }

    /// Like the desktop: `alternates` may be missing (older caches) and is left out when empty.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(ItemRef.self, forKey: .id),
            kind: try c.decode(ItemKind.self, forKey: .kind),
            title: try c.decode(String.self, forKey: .title),
            sortTitle: try c.decodeIfPresent(String.self, forKey: .sortTitle),
            originalTitle: try c.decodeIfPresent(String.self, forKey: .originalTitle),
            originalLanguage: try c.decodeIfPresent(String.self, forKey: .originalLanguage),
            tagline: try c.decodeIfPresent(String.self, forKey: .tagline),
            overview: try c.decodeIfPresent(String.self, forKey: .overview),
            year: try c.decodeIfPresent(Int.self, forKey: .year),
            premiereDate: try c.decodeIfPresent(CalendarDate.self, forKey: .premiereDate),
            runtimeMs: try c.decodeIfPresent(Int.self, forKey: .runtimeMs),
            officialRating: try c.decodeIfPresent(String.self, forKey: .officialRating),
            communityRating: try c.decodeIfPresent(Double.self, forKey: .communityRating),
            criticRating: try c.decodeIfPresent(Double.self, forKey: .criticRating),
            genres: try c.decode([String].self, forKey: .genres),
            studios: try c.decode([String].self, forKey: .studios),
            credits: try c.decode([Credit].self, forKey: .credits),
            images: try c.decode(ImageSet.self, forKey: .images),
            user: try c.decode(UserState.self, forKey: .user),
            episode: try c.decodeIfPresent(EpisodeInfo.self, forKey: .episode),
            externalIds: try c.decode(ExternalIds.self, forKey: .externalIds),
            childCount: try c.decodeIfPresent(Int.self, forKey: .childCount),
            addedAt: try c.decodeIfPresent(Date.self, forKey: .addedAt),
            sources: try c.decode([MediaSource].self, forKey: .sources),
            alternates: try c.decodeIfPresent([ItemRef].self, forKey: .alternates) ?? []
        )
        readAt = try c.decodeIfPresent(Date.self, forKey: .readAt)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(sortTitle, forKey: .sortTitle)
        try c.encodeIfPresent(originalTitle, forKey: .originalTitle)
        try c.encodeIfPresent(originalLanguage, forKey: .originalLanguage)
        try c.encodeIfPresent(tagline, forKey: .tagline)
        try c.encodeIfPresent(overview, forKey: .overview)
        try c.encodeIfPresent(year, forKey: .year)
        try c.encodeIfPresent(premiereDate, forKey: .premiereDate)
        try c.encodeIfPresent(runtimeMs, forKey: .runtimeMs)
        try c.encodeIfPresent(officialRating, forKey: .officialRating)
        try c.encodeIfPresent(communityRating, forKey: .communityRating)
        try c.encodeIfPresent(criticRating, forKey: .criticRating)
        try c.encode(genres, forKey: .genres)
        try c.encode(studios, forKey: .studios)
        try c.encode(credits, forKey: .credits)
        try c.encode(images, forKey: .images)
        try c.encode(user, forKey: .user)
        try c.encodeIfPresent(episode, forKey: .episode)
        try c.encode(externalIds, forKey: .externalIds)
        try c.encodeIfPresent(childCount, forKey: .childCount)
        try c.encodeIfPresent(addedAt, forKey: .addedAt)
        try c.encode(sources, forKey: .sources)
        if !alternates.isEmpty { try c.encode(alternates, forKey: .alternates) }
        try c.encodeIfPresent(readAt, forKey: .readAt)
    }
}

/// Intro/credits/recap markers used by "Skip intro".
public struct Marker: Hashable, Codable, Sendable {
    public var kind: MarkerKind
    public var startMs: Int
    public var endMs: Int

    public init(kind: MarkerKind, startMs: Int, endMs: Int) {
        self.kind = kind
        self.startMs = startMs
        self.endMs = endMs
    }
}

public enum MarkerKind: String, Hashable, Codable, Sendable, CaseIterable {
    case intro, credits, recap, preview, commercial
}
