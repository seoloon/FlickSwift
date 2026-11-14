import Foundation

// People (actors, directors…): what a server knows, and the page the UI
// shows (server data completed by TMDB).

/// A person as a media server describes them.
public struct PersonInfo: Hashable, Codable, Sendable {
    public var id: ItemRef
    public var name: String
    public var overview: String?
    public var birth: CalendarDate?
    public var death: CalendarDate?
    public var birthplace: String?
    public var image: ImageRef?
    public var externalIds: ExternalIds

    public init(id: ItemRef, name: String, overview: String? = nil, birth: CalendarDate? = nil, death: CalendarDate? = nil, birthplace: String? = nil, image: ImageRef? = nil, externalIds: ExternalIds = ExternalIds()) {
        self.id = id
        self.name = name
        self.overview = overview
        self.birth = birth
        self.death = death
        self.birthplace = birthplace
        self.image = image
        self.externalIds = externalIds
    }
}

/// Tagged by `kind`: `{"kind":"server","image":…}` or `{"kind":"tmdb","path":"/abc.jpg"}`.
public enum PersonPhoto: Hashable, Codable, Sendable {
    /// From the person's server.
    case server(image: ImageRef)
    /// A TMDB file name (`/abc.jpg`).
    case tmdb(path: String)

    private enum CodingKeys: String, CodingKey { case kind, image, path }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "server": self = .server(image: try c.decode(ImageRef.self, forKey: .image))
        case "tmdb": self = .tmdb(path: try c.decode(String.self, forKey: .path))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown person photo `\(other)`")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .server(let image):
            try c.encode("server", forKey: .kind)
            try c.encode(image, forKey: .image)
        case .tmdb(let path):
            try c.encode("tmdb", forKey: .kind)
            try c.encode(path, forKey: .path)
        }
    }
}

/// A title of the person's TMDB filmography.
public struct KnownFor: Hashable, Codable, Sendable {
    /// `movie` or `series`.
    public var kind: ItemKind
    public var title: String
    public var year: Int?
    /// Character played, or job for crew.
    public var role: String?
    /// TMDB poster file (`/abc.jpg`).
    public var poster: String?
    public var tmdbID: String
    public var voteCount: Int

    enum CodingKeys: String, CodingKey {
        case kind, title, year, role, poster, voteCount
        case tmdbID = "tmdbId"
    }

    public init(kind: ItemKind, title: String, year: Int? = nil, role: String? = nil, poster: String? = nil, tmdbID: String, voteCount: Int) {
        self.kind = kind
        self.title = title
        self.year = year
        self.role = role
        self.poster = poster
        self.tmdbID = tmdbID
        self.voteCount = voteCount
    }
}

/// Whether TMDB contributed to the page, and if not, why.
public enum TMDBUse: String, Hashable, Codable, Sendable {
    case used, noKey, notFound, unavailable
}

public struct PersonDetails: Hashable, Codable, Sendable {
    public var name: String
    public var department: String?
    public var biography: String?
    public var birth: CalendarDate?
    public var death: CalendarDate?
    public var birthplace: String?
    public var photo: PersonPhoto?
    /// TMDB filmography, most voted first (the UI removes titles on the servers).
    public var knownFor: [KnownFor]
    public var tmdb: TMDBUse

    public init(name: String, department: String? = nil, biography: String? = nil, birth: CalendarDate? = nil, death: CalendarDate? = nil, birthplace: String? = nil, photo: PersonPhoto? = nil, knownFor: [KnownFor] = [], tmdb: TMDBUse) {
        self.name = name
        self.department = department
        self.biography = biography
        self.birth = birth
        self.death = death
        self.birthplace = birthplace
        self.photo = photo
        self.knownFor = knownFor
        self.tmdb = tmdb
    }
}
