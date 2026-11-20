import Foundation

// Multi-user profiles (port of DESK `core/src/profile.rs`). `ProfilesConfig` is
// persisted by FlickStorage; the `*Card` / `*State` types are what the UI sees
// (no PIN hash, no token, ever). JSON keys are the desktop's (serde camelCase).

/// Identifier of a profile. Encoded as the bare UUID string, lowercase.
public struct ProfileID: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let uuid: UUID

    public init(uuid: UUID) {
        self.uuid = uuid
    }

    /// A fresh random identifier.
    public init() {
        self.uuid = UUID()
    }

    /// Parses a UUID string; `nil` when it is not one.
    public init?(_ string: String) {
        guard let uuid = UUID(uuidString: string) else { return nil }
        self.uuid = uuid
    }

    public var description: String {
        uuid.uuidString.lowercased()
    }

    public static func < (lhs: ProfileID, rhs: ProfileID) -> Bool {
        lhs.description < rhs.description
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let id = ProfileID(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "invalid profile id `\(text)`")
        }
        self = id
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// Where profiles come from.
public enum ProfileMode: String, Hashable, Codable, Sendable {
    /// B: the servers' own users, grouped by name.
    case serverUsers
    /// A: local profiles, each signing in to its own servers.
    case local
    /// C: local profiles linked to existing connections.
    case linked
}

public enum AvatarStyle: String, Hashable, Codable, Sendable {
    /// The picture of the first account that has one, else initials.
    case server
    case initials
}

/// Tagged JSON: `{"kind":"manual"}` / `{"kind":"derived","key":…}`.
public enum ProfileOrigin: Hashable, Codable, Sendable {
    /// Created by hand (modes A and C).
    case manual
    /// Grouped from server users (mode B); `key` is the normalised name.
    case derived(key: String)

    private enum CodingKeys: String, CodingKey { case kind, key }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "manual":
            self = .manual
        case "derived":
            self = .derived(key: try c.decode(String.self, forKey: .key))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown origin kind `\(other)`")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .manual:
            try c.encode("manual", forKey: .kind)
        case let .derived(key):
            try c.encode("derived", forKey: .kind)
            try c.encode(key, forKey: .key)
        }
    }
}

public struct Profile: Hashable, Codable, Sendable {
    public var id: ProfileID
    public var name: String
    public var avatar: AvatarStyle
    /// `#rrggbb`, one of the profile palette.
    public var color: String
    /// argon2id PHC string; never the PIN itself.
    public var pin: String?
    /// Modes A/C: the connections this profile uses. Ignored in B.
    public var connections: [ServerID]
    public var prefs: PersonalSettings
    public var origin: ProfileOrigin
    /// Mode B: left off the picker.
    public var hidden: Bool
    /// Mode B: connections taken out of this group (they form their own).
    public var detached: [ServerID]
    /// Mode B: group keys of other people folded into this one by hand.
    public var merged: [String]

    public init(
        name: String = "",
        color: String = "#a3a3a3",
        origin: ProfileOrigin = .manual,
        prefs: PersonalSettings = PersonalSettings()
    ) {
        id = ProfileID()
        self.name = name
        avatar = .server
        self.color = color
        pin = nil
        connections = []
        self.prefs = prefs
        self.origin = origin
        hidden = false
        detached = []
        merged = []
    }

    enum CodingKeys: String, CodingKey {
        case id, name, avatar, color, pin, connections, prefs, origin, hidden, detached, merged
    }

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&id, .id)
        try c.fill(&name, .name)
        try c.fill(&avatar, .avatar)
        try c.fill(&color, .color)
        try c.fill(&pin, .pin)
        try c.fill(&connections, .connections)
        try c.fill(&prefs, .prefs)
        try c.fill(&origin, .origin)
        try c.fill(&hidden, .hidden)
        try c.fill(&detached, .detached)
        try c.fill(&merged, .merged)
    }
}

/// A user seen on a configured server (mode B), signed in here or not.
public struct DiscoveredUser: Hashable, Codable, Sendable {
    /// A connection to the physical server this user lives on.
    public var server: ServerID
    public var kind: ProviderKind
    /// Equals `UserProfile::id` once signed in (Jellyfin user id, Plex account id).
    public var remoteUserID: String
    /// Plex Home member uuid (for `switch`).
    public var switchID: String?
    public var name: String
    public var avatar: URL?
    /// Jellyfin: a password is needed to sign in.
    public var hasPassword: Bool
    /// Plex Home: plex.tv asks this member's PIN.
    public var protected: Bool

    public init(
        server: ServerID, kind: ProviderKind, remoteUserID: String, switchID: String? = nil,
        name: String, avatar: URL? = nil, hasPassword: Bool, protected: Bool
    ) {
        self.server = server
        self.kind = kind
        self.remoteUserID = remoteUserID
        self.switchID = switchID
        self.name = name
        self.avatar = avatar
        self.hasPassword = hasPassword
        self.protected = protected
    }

    enum CodingKeys: String, CodingKey {
        case server, kind, name, avatar, protected, switchID = "switchId", remoteUserID = "remoteUserId", hasPassword
    }
}

public struct ProfilesConfig: Hashable, Codable, Sendable {
    public var enabled = false
    public var mode = ProfileMode.serverUsers
    public var askOnStartup = true
    public var lastProfile: ProfileID?
    public var profiles: [Profile] = []
    /// Last discovery (mode B), so the picker paints instantly.
    public var discovered: [DiscoveredUser] = []

    public init() {}

    enum CodingKeys: String, CodingKey {
        case enabled, mode, askOnStartup, lastProfile, profiles, discovered
    }

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&enabled, .enabled)
        try c.fill(&mode, .mode)
        try c.fill(&askOnStartup, .askOnStartup)
        try c.fill(&lastProfile, .lastProfile)
        try c.fill(&profiles, .profiles)
        try c.fill(&discovered, .discovered)
    }
}

// MARK: - UI views

public enum AccountState: String, Hashable, Codable, Sendable {
    case connected
    /// Signed in here, but the server is turned off (kept, not loaded).
    case disabled
    /// Seen on the server, not signed in here yet.
    case pending
    /// Its server did not answer the last discovery.
    case offline
}

public struct ProfileAccount: Hashable, Codable, Sendable {
    public var kind: ProviderKind
    public var serverName: String
    public var userName: String
    public var state: AccountState
    public var connection: ServerID?
    /// Where a pending Jellyfin account signs in.
    public var baseURL: URL
    public var needsPassword: Bool
    /// A Plex Home member protected by a Plex PIN.
    public var plexPin: Bool

    public init(
        kind: ProviderKind, serverName: String, userName: String, state: AccountState,
        connection: ServerID? = nil, baseURL: URL, needsPassword: Bool, plexPin: Bool
    ) {
        self.kind = kind
        self.serverName = serverName
        self.userName = userName
        self.state = state
        self.connection = connection
        self.baseURL = baseURL
        self.needsPassword = needsPassword
        self.plexPin = plexPin
    }

    enum CodingKeys: String, CodingKey {
        case kind, serverName, userName, state, connection, needsPassword, plexPin
        case baseURL = "baseUrl"
    }
}

public struct ProfileCard: Hashable, Codable, Sendable {
    public var id: ProfileID
    public var name: String
    public var color: String
    /// Changes with the picture; `nil` = initials.
    public var avatarKey: String?
    /// Protected by a Flick PIN.
    public var locked: Bool
    public var hidden: Bool
    /// Other people were merged into this one by hand (can be undone).
    public var merged: Bool
    public var accounts: [ProfileAccount]

    public init(
        id: ProfileID, name: String, color: String, avatarKey: String? = nil, locked: Bool,
        hidden: Bool, merged: Bool, accounts: [ProfileAccount]
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.avatarKey = avatarKey
        self.locked = locked
        self.hidden = hidden
        self.merged = merged
        self.accounts = accounts
    }
}

public struct ProfilesState: Hashable, Codable, Sendable {
    public var enabled: Bool
    public var mode: ProfileMode
    public var askOnStartup: Bool
    public var active: ProfileID?
    public var profiles: [ProfileCard]
    /// At least one profile has a PIN (mode changes then need one).
    public var anyLocked: Bool

    public init(
        enabled: Bool, mode: ProfileMode, askOnStartup: Bool, active: ProfileID? = nil,
        profiles: [ProfileCard], anyLocked: Bool
    ) {
        self.enabled = enabled
        self.mode = mode
        self.askOnStartup = askOnStartup
        self.active = active
        self.profiles = profiles
        self.anyLocked = anyLocked
    }
}
