import Foundation

public enum ProviderKind: String, Hashable, Codable, Sendable, CaseIterable {
    case jellyfin, plex

    public var label: String {
        switch self {
        case .jellyfin: "Jellyfin"
        case .plex: "Plex"
        }
    }
}

/// A configured server connection, as persisted (without secrets: tokens
/// live in the Keychain, keyed by `id`).
public struct ServerDescriptor: Hashable, Codable, Sendable {
    public var id: ServerID
    public var kind: ProviderKind
    /// Display name reported by the server (user-renamable).
    public var name: String
    /// Server's own unique id (Jellyfin `Id`, Plex `machineIdentifier`).
    public var remoteID: String
    public var baseURL: URL
    /// Alternative addresses (Plex exposes local, remote and relay ones).
    public var alternateURLs: [URL]
    public var version: String?
    public var user: UserProfile
    /// Turned off by the user: kept, with its token, but left out of the
    /// catalogue (home, libraries, search) until turned back on.
    public var disabled: Bool
    /// Connected by switching to a Plex Home member (not the signed-in
    /// account itself); when that member is PIN-protected it only loads
    /// after plex.tv checked the PIN in this run.
    public var homeMember: Bool

    public init(id: ServerID, kind: ProviderKind, name: String, remoteID: String, baseURL: URL, alternateURLs: [URL] = [], version: String? = nil, user: UserProfile, disabled: Bool = false, homeMember: Bool = false) {
        self.id = id
        self.kind = kind
        self.name = name
        self.remoteID = remoteID
        self.baseURL = baseURL
        self.alternateURLs = alternateURLs
        self.version = version
        self.user = user
        self.disabled = disabled
        self.homeMember = homeMember
    }

    /// Re-signing in keeps the stored connection's identity and the user's choices.
    public func merged(with existing: ServerDescriptor) -> ServerDescriptor {
        var merged = self
        merged.id = existing.id
        merged.disabled = existing.disabled
        // A Home admin re-signed in via a Home switch stays the owner.
        merged.homeMember = homeMember && existing.homeMember
        return merged
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, name, version, user, disabled, homeMember
        case remoteID = "remoteId"
        case baseURL = "baseUrl"
        case alternateURLs = "alternateUrls"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(ServerID.self, forKey: .id),
            kind: try c.decode(ProviderKind.self, forKey: .kind),
            name: try c.decode(String.self, forKey: .name),
            remoteID: try c.decode(String.self, forKey: .remoteID),
            baseURL: try c.decode(URL.self, forKey: .baseURL),
            alternateURLs: try c.decode([URL].self, forKey: .alternateURLs),
            version: try c.decodeIfPresent(String.self, forKey: .version),
            user: try c.decode(UserProfile.self, forKey: .user),
            disabled: try c.decodeIfPresent(Bool.self, forKey: .disabled) ?? false,
            homeMember: try c.decodeIfPresent(Bool.self, forKey: .homeMember) ?? false
        )
    }
}

public struct UserProfile: Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var avatar: URL?
    /// Server-side administrator. Only used to *show* admin entry points; the
    /// server still enforces every permission.
    public var isAdmin: Bool

    public init(id: String, name: String, avatar: URL? = nil, isAdmin: Bool = false) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.isAdmin = isAdmin
    }
}

public enum LibraryKind: String, Hashable, Codable, Sendable, CaseIterable {
    case movies, shows, music, photos, musicVideos, homeVideos, mixed
    case liveTV = "liveTv"
    case other
}

public struct Library: Hashable, Codable, Sendable {
    public var id: ItemRef
    public var name: String
    public var kind: LibraryKind
    public var itemCount: Int?
    public var image: ImageRef?

    public init(id: ItemRef, name: String, kind: LibraryKind, itemCount: Int? = nil, image: ImageRef? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.itemCount = itemCount
        self.image = image
    }
}

/// Connection health, surfaced in the Servers screen and diagnostics.
/// Tagged by `state`: `{"state":"online","latencyMs":12,"url":"…"}`.
public enum ServerStatus: Hashable, Codable, Sendable {
    case online(latencyMs: Int, url: URL)
    case unauthorized
    case unreachable(error: String)

    private enum CodingKeys: String, CodingKey { case state, latencyMs, url, error }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .state) {
        case "online":
            self = .online(latencyMs: try c.decode(Int.self, forKey: .latencyMs), url: try c.decode(URL.self, forKey: .url))
        case "unauthorized":
            self = .unauthorized
        case "unreachable":
            self = .unreachable(error: try c.decode(String.self, forKey: .error))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .state, in: c, debugDescription: "unknown server state `\(other)`")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .online(latencyMs, url):
            try c.encode("online", forKey: .state)
            try c.encode(latencyMs, forKey: .latencyMs)
            try c.encode(url, forKey: .url)
        case .unauthorized:
            try c.encode("unauthorized", forKey: .state)
        case let .unreachable(error):
            try c.encode("unreachable", forKey: .state)
            try c.encode(error, forKey: .error)
        }
    }
}
