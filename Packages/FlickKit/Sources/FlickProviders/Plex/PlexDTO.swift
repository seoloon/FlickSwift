import Foundation

// Plex JSON payloads (requested with `Accept: application/json`). Plex wraps
// everything in `MediaContainer`; fields are camelCase and mostly optional.
// Port of `DESK/crates/providers/plex/src/dto.rs` (catalogue and plex.tv part:
// the admin DTOs arrive with their chantier).

/// A list that is an empty one when the key is missing (serde's `#[serde(default)]`).
@propertyWrapper
struct PlexList<Element: Decodable & Sendable>: Decodable, Sendable {
    var wrappedValue: [Element]

    init(wrappedValue: [Element] = []) { self.wrappedValue = wrappedValue }

    init(from decoder: any Decoder) throws {
        wrappedValue = try decoder.singleValueContainer().decode([Element].self)
    }
}

/// A flag that is `false` when the key is missing.
@propertyWrapper
struct PlexFlag: Decodable, Sendable {
    var wrappedValue: Bool

    init(wrappedValue: Bool = false) { self.wrappedValue = wrappedValue }

    init(from decoder: any Decoder) throws {
        wrappedValue = try decoder.singleValueContainer().decode(Bool.self)
    }
}

/// PMS serialises numeric ids as numbers in library responses and as strings
/// in decision responses.
@propertyWrapper
struct PlexNumericID: Decodable, Sendable {
    var wrappedValue: Int

    init(wrappedValue: Int) { self.wrappedValue = wrappedValue }

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let n = try? c.decode(Int.self) {
            wrappedValue = n
        } else {
            let s = try c.decode(String.self)
            guard let n = Int(s) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "invalid id `\(s)`")
            }
            wrappedValue = n
        }
    }
}

/// Like `PlexNumericID`, but an absent, null or non-numeric id is just `nil`.
@propertyWrapper
struct PlexOptionalNumericID: Decodable, Sendable {
    var wrappedValue: Int?

    init(wrappedValue: Int? = nil) { self.wrappedValue = wrappedValue }

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            wrappedValue = nil
        } else if let n = try? c.decode(Int.self) {
            wrappedValue = n
        } else {
            wrappedValue = (try? c.decode(String.self)).flatMap { Int($0) }
        }
    }
}

extension KeyedDecodingContainer {
    func decode<E>(_ type: PlexList<E>.Type, forKey key: Key) throws -> PlexList<E> {
        try decodeIfPresent(type, forKey: key) ?? PlexList()
    }

    func decode(_ type: PlexFlag.Type, forKey key: Key) throws -> PlexFlag {
        try decodeIfPresent(type, forKey: key) ?? PlexFlag()
    }

    func decode(_ type: PlexOptionalNumericID.Type, forKey key: Key) throws -> PlexOptionalNumericID {
        try decodeIfPresent(type, forKey: key) ?? PlexOptionalNumericID()
    }
}

struct PlexEnvelope<T: Decodable & Sendable>: Decodable, Sendable {
    var container: T

    enum CodingKeys: String, CodingKey { case container = "MediaContainer" }
}

struct PlexContainer: Decodable, Sendable {
    var size: Int?
    var totalSize: Int?
    var offset: Int?
    @PlexList var metadata: [PlexMetadata]
    @PlexList var directories: [PlexDirectory]
    @PlexList var hubs: [PlexHub]

    enum CodingKeys: String, CodingKey {
        case size, totalSize, offset
        case metadata = "Metadata", directories = "Directory", hubs = "Hub"
    }
}

struct PlexDirectory: Decodable, Sendable {
    var key: String
    var title: String
    var type: String?
    var thumb: String?
    var composite: String?
}

struct PlexHub: Decodable, Sendable {
    var hubIdentifier: String?
    var title: String
    var type: String?
    @PlexList var metadata: [PlexMetadata]
    /// Tag hubs (actors, genres…) list their entries as directories.
    @PlexList var directories: [PlexHubTag]

    enum CodingKeys: String, CodingKey {
        case hubIdentifier, title, type
        case metadata = "Metadata", directories = "Directory"
    }
}

/// An entry of a tag hub in search results (an actor).
struct PlexHubTag: Decodable, Sendable {
    var tag: String?
    @PlexOptionalNumericID var id: Int?
}

struct PlexTag: Decodable, Sendable {
    var tag: String
    var id: Int?
    var role: String?
}

struct PlexGuid: Decodable, Sendable {
    var id: String
}

struct PlexMarker: Decodable, Sendable {
    var type: String
    var startTimeOffset: Int
    var endTimeOffset: Int
}

struct PlexMetadata: Decodable, Sendable {
    var ratingKey: String
    var type: String
    var title: String
    /// Plex catalogue id (`plex://movie/…`); matches Watchlist entries.
    var guid: String?
    var titleSort: String?
    var originalTitle: String?
    var summary: String?
    var tagline: String?
    var year: Int?
    var originallyAvailableAt: String?
    var addedAt: Int?
    var duration: Int?
    var contentRating: String?
    var rating: Double?
    var audienceRating: Double?
    var studio: String?
    var viewOffset: Int?
    var viewCount: Int?
    var lastViewedAt: Int?
    var leafCount: Int?
    var viewedLeafCount: Int?
    var childCount: Int?
    var index: Int?
    var parentIndex: Int?
    var parentRatingKey: String?
    var parentTitle: String?
    var grandparentRatingKey: String?
    var grandparentTitle: String?
    var thumb: String?
    var art: String?
    var parentThumb: String?
    var grandparentThumb: String?
    var grandparentArt: String?
    @PlexList var genres: [PlexTag]
    @PlexList var countries: [PlexTag]
    @PlexList var directors: [PlexTag]
    @PlexList var writers: [PlexTag]
    @PlexList var roles: [PlexTag]
    @PlexList var guids: [PlexGuid]
    @PlexList var media: [PlexMedia]
    @PlexList var markers: [PlexMarker]

    enum CodingKeys: String, CodingKey {
        case ratingKey, type, title, guid, titleSort, originalTitle, summary, tagline, year, originallyAvailableAt
        case addedAt, duration, contentRating, rating, audienceRating, studio, viewOffset, viewCount, lastViewedAt
        case leafCount, viewedLeafCount, childCount, index, parentIndex, parentRatingKey, parentTitle
        case grandparentRatingKey, grandparentTitle, thumb, art, parentThumb, grandparentThumb, grandparentArt
        case genres = "Genre", countries = "Country", directors = "Director", writers = "Writer", roles = "Role"
        case guids = "Guid", media = "Media", markers = "Marker"
    }
}

struct PlexMedia: Decodable, Sendable {
    @PlexNumericID var id: Int
    var duration: Int?
    var bitrate: Int?
    var container: String?
    var title: String?
    @PlexList var parts: [PlexPart]

    enum CodingKeys: String, CodingKey {
        case id, duration, bitrate, container, title
        case parts = "Part"
    }
}

struct PlexPart: Decodable, Sendable {
    @PlexNumericID var id: Int
    var key: String
    var size: Int?
    var container: String?
    var duration: Int?
    @PlexList var streams: [PlexStream]

    enum CodingKeys: String, CodingKey {
        case id, key, size, container, duration
        case streams = "Stream"
    }
}

struct PlexStream: Decodable, Sendable {
    @PlexNumericID var id: Int
    var streamType: Int
    var index: Int?
    var codec: String?
    var profile: String?
    var level: Double?
    var bitrate: Int?
    var bitDepth: Int?
    var width: Int?
    var height: Int?
    var frameRate: Double?
    var scanType: String?
    var colorTrc: String?
    var doviPresent: Bool?
    var doviProfile: Int?
    var doviBLCompatID: Int?
    var doviELPresent: Bool?
    var channels: Int?
    var audioChannelLayout: String?
    var samplingRate: Int?
    var languageCode: String?
    var languageTag: String?
    var title: String?
    var displayTitle: String?
    var extendedDisplayTitle: String?
    var isDefault: Bool?
    var forced: Bool?
    var hearingImpaired: Bool?
    var selected: Bool?
    /// Present for sidecar subtitles: `/library/streams/{id}`.
    var key: String?

    enum CodingKeys: String, CodingKey {
        case id, streamType, index, codec, profile, level, bitrate, bitDepth, width, height, frameRate
        case scanType, colorTrc, channels, audioChannelLayout, samplingRate, languageCode, languageTag
        case title, displayTitle, extendedDisplayTitle, forced, hearingImpaired, selected, key
        case doviPresent = "DOVIPresent", doviProfile = "DOVIProfile", doviBLCompatID = "DOVIBLCompatID"
        case doviELPresent = "DOVIELPresent", isDefault = "default"
    }
}

// MARK: Playback decision

/// `video/:/transcode/universal/decision` payload. PMS 1.40 and later answer
/// through the media decision engine (`mdeDecisionCode` and the per-part
/// `decision`), older servers through `directPlayDecisionCode`; both are read.
struct PlexDecision: Decodable, Sendable {
    var generalDecisionCode: Int?
    var generalDecisionText: String?
    var directPlayDecisionCode: Int?
    var directPlayDecisionText: String?
    var transcodeDecisionText: String?
    var mdeDecisionCode: Int?
    var mdeDecisionText: String?
    @PlexList var metadata: [PlexDecisionMetadata]

    enum CodingKeys: String, CodingKey {
        case generalDecisionCode, generalDecisionText, directPlayDecisionCode, directPlayDecisionText
        case transcodeDecisionText, mdeDecisionCode, mdeDecisionText
        case metadata = "Metadata"
    }

    var partDecision: String? { metadata.first?.media.first?.parts.first?.decision }

    var directPlay: Bool {
        partDecision == "directplay" || directPlayDecisionCode == 1000 || (partDecision == nil && mdeDecisionCode == 1000)
    }
}

struct PlexDecisionMetadata: Decodable, Sendable {
    @PlexList var media: [PlexDecisionMedia]

    enum CodingKeys: String, CodingKey { case media = "Media" }
}

struct PlexDecisionMedia: Decodable, Sendable {
    @PlexList var parts: [PlexDecisionPart]

    enum CodingKeys: String, CodingKey { case parts = "Part" }
}

struct PlexDecisionPart: Decodable, Sendable {
    var decision: String?
}

// MARK: plex.tv

struct PlexPin: Decodable, Sendable {
    var id: Int
    var code: String
    var authToken: String?
}

struct PlexUser: Decodable, Sendable {
    var id: Int
    var uuid: String
    var username: String?
    var title: String?
    var thumb: String?
}

/// `GET plex.tv/api/v2/home/users`.
struct PlexHomeUsers: Decodable, Sendable {
    @PlexList var users: [PlexHomeUser]
}

struct PlexHomeUser: Decodable, Sendable {
    var id: Int
    var uuid: String
    var title: String?
    var username: String?
    var thumb: String?
    @PlexFlag var admin: Bool
    @PlexFlag var protected: Bool
}

/// `POST plex.tv/api/v2/home/users/{uuid}/switch`.
struct PlexSwitchedUser: Decodable, Sendable {
    var authToken: String
}

struct PlexResource: Decodable, Sendable {
    var name: String
    var productVersion: String?
    var provides: String
    var clientIdentifier: String
    var accessToken: String?
    @PlexFlag var owned: Bool
    @PlexList var connections: [PlexConnection]
}

struct PlexConnection: Decodable, Sendable {
    var uri: String
    @PlexFlag var local: Bool
    @PlexFlag var relay: Bool
    @PlexFlag var ipv6: Bool

    enum CodingKeys: String, CodingKey {
        case uri, local, relay
        case ipv6 = "IPv6"
    }
}

/// A Plex URL as `Url::parse` reads it: absolute http(s), default port dropped, `/`
/// for an empty path. `nil` for anything else (relative, other scheme, malformed).
func plexAbsoluteURL(_ text: String?) -> URL? {
    guard let text, var parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(),
          scheme == "http" || scheme == "https", let host = parts.host, !host.isEmpty else { return nil }
    if (scheme == "http" && parts.port == 80) || (scheme == "https" && parts.port == 443) { parts.port = nil }
    if parts.path.isEmpty { parts.path = "/" }
    return parts.url
}
