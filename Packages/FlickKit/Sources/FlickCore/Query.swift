import Foundation

public enum SortBy: String, Hashable, Codable, Sendable, CaseIterable {
    case title, dateAdded, releaseDate, rating, lastPlayed, random
}

public enum SortOrder: String, Hashable, Codable, Sendable, CaseIterable {
    case ascending, descending
}

/// Every field optional in JSON, like the desktop's `#[serde(default)]`.
public struct ItemFilter: Hashable, Codable, Sendable {
    public var genres: [String]
    public var years: [Int]
    public var person: ItemRef?
    public var unplayedOnly: Bool
    public var favoritesOnly: Bool

    public init(genres: [String] = [], years: [Int] = [], person: ItemRef? = nil, unplayedOnly: Bool = false, favoritesOnly: Bool = false) {
        self.genres = genres
        self.years = years
        self.person = person
        self.unplayedOnly = unplayedOnly
        self.favoritesOnly = favoritesOnly
    }

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&genres, .genres)
        try c.fill(&years, .years)
        try c.fill(&person, .person)
        try c.fill(&unplayedOnly, .unplayedOnly)
        try c.fill(&favoritesOnly, .favoritesOnly)
    }
}

/// Titles of one kind in one genre, across every library of a server. Paged
/// per server: each server answers `start`/`limit` on its own.
public struct GenreQuery: Hashable, Codable, Sendable {
    /// `movie` or `series`: they are browsed separately.
    public var kind: ItemKind
    public var genre: String
    public var sort: SortBy
    public var order: SortOrder
    public var start: Int
    public var limit: Int

    public init(kind: ItemKind, genre: String, sort: SortBy = .title, order: SortOrder = .ascending, start: Int = 0, limit: Int) {
        self.kind = kind
        self.genre = genre
        self.sort = sort
        self.order = order
        self.start = start
        self.limit = limit
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: try c.decode(ItemKind.self, forKey: .kind), genre: try c.decode(String.self, forKey: .genre), limit: try c.decode(Int.self, forKey: .limit))
        try c.fill(&sort, .sort)
        try c.fill(&order, .order)
        try c.fill(&start, .start)
    }
}

/// Paged catalogue query. `parent` is a library, collection, playlist, etc.
public struct ItemQuery: Hashable, Codable, Sendable {
    public var parent: ItemRef?
    public var kinds: [ItemKind]
    public var filter: ItemFilter
    public var sort: SortBy
    public var order: SortOrder
    public var start: Int
    public var limit: Int

    public init(parent: ItemRef? = nil, kinds: [ItemKind], filter: ItemFilter = ItemFilter(), sort: SortBy = .title, order: SortOrder = .ascending, start: Int = 0, limit: Int) {
        self.parent = parent
        self.kinds = kinds
        self.filter = filter
        self.sort = sort
        self.order = order
        self.start = start
        self.limit = limit
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            parent: try c.decodeIfPresent(ItemRef.self, forKey: .parent),
            kinds: try c.decode([ItemKind].self, forKey: .kinds),
            limit: try c.decode(Int.self, forKey: .limit)
        )
        try c.fill(&filter, .filter)
        try c.fill(&sort, .sort)
        try c.fill(&order, .order)
        try c.fill(&start, .start)
    }
}

public struct Page<T> {
    public var items: [T]
    public var start: Int
    public var total: Int?

    public init(items: [T], start: Int, total: Int?) {
        self.items = items
        self.start = start
        self.total = total
    }

    public static var empty: Page<T> {
        Page(items: [], start: 0, total: 0)
    }
}

extension Page: Equatable where T: Equatable {}
extension Page: Hashable where T: Hashable {}
extension Page: Sendable where T: Sendable {}
extension Page: Encodable where T: Encodable {}
extension Page: Decodable where T: Decodable {}

/// Semantic home rows. Providers only return the rows they can back with real
/// data; the aggregator merges rows of the same kind across servers.
/// Tagged by `type`: `{"type":"recentlyAdded","library":null}`.
public enum HomeRowKind: Hashable, Codable, Sendable {
    case continueWatching
    case nextUp
    case recentlyAdded(library: ItemRef?)
    case recommended
    case popular
    case collections
    case playlists
    case liveTVOnNow
    /// Provider-curated hub without a common equivalent (Plex hubs).
    case custom(key: String)

    private enum CodingKeys: String, CodingKey { case type, library, key }

    private var tag: String {
        switch self {
        case .continueWatching: "continueWatching"
        case .nextUp: "nextUp"
        case .recentlyAdded: "recentlyAdded"
        case .recommended: "recommended"
        case .popular: "popular"
        case .collections: "collections"
        case .playlists: "playlists"
        case .liveTVOnNow: "liveTvOnNow"
        case .custom: "custom"
        }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "continueWatching": self = .continueWatching
        case "nextUp": self = .nextUp
        case "recentlyAdded": self = .recentlyAdded(library: try c.decodeIfPresent(ItemRef.self, forKey: .library))
        case "recommended": self = .recommended
        case "popular": self = .popular
        case "collections": self = .collections
        case "playlists": self = .playlists
        case "liveTvOnNow": self = .liveTVOnNow
        case "custom": self = .custom(key: try c.decode(String.self, forKey: .key))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown home row `\(other)`")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(tag, forKey: .type)
        switch self {
        case .recentlyAdded(let library): try c.encode(library, forKey: .library)
        case .custom(let key): try c.encode(key, forKey: .key)
        default: break
        }
    }
}

public struct HomeRow: Hashable, Codable, Sendable {
    public var kind: HomeRowKind
    public var title: String
    public var items: [MediaItem]

    public init(kind: HomeRowKind, title: String, items: [MediaItem]) {
        self.kind = kind
        self.title = title
        self.items = items
    }
}

extension KeyedDecodingContainer {
    /// Overwrites `value` with the key's value when present and not null;
    /// otherwise leaves the default in place (serde's `#[serde(default)]`).
    func fill<T: Decodable>(_ value: inout T, _ key: Key) throws {
        if let decoded = try decodeIfPresent(T.self, forKey: key) {
            value = decoded
        }
    }
}
