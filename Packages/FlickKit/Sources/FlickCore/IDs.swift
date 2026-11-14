import Foundation

/// Locally-assigned identifier of a configured server connection.
///
/// It is *not* the server's own ID: the same physical server may be added
/// twice with different accounts, and each connection must stay distinct.
/// Encoded as the bare UUID string, lowercase like the desktop's.
public struct ServerID: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let uuid: UUID

    public init(uuid: UUID) {
        self.uuid = uuid
    }

    /// A fresh random identifier.
    public init() {
        self.uuid = UUID()
    }

    public var description: String {
        uuid.uuidString.lowercased()
    }

    public static func < (lhs: ServerID, rhs: ServerID) -> Bool {
        lhs.description < rhs.description
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let uuid = UUID(uuidString: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "invalid server id `\(text)`")
        }
        self.uuid = uuid
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// Globally unique reference to an item: which server connection + the
/// provider's own key (Jellyfin GUID, Plex ratingKey).
///
/// Serialized as `"<server-uuid>:<provider-key>"` so the UI can treat it as an
/// opaque string key. The key may contain colons: parsing splits at the first.
public struct ItemRef: Hashable, Comparable, Codable, Sendable, LosslessStringConvertible {
    public var server: ServerID
    public var key: String

    public init(server: ServerID, key: String) {
        self.server = server
        self.key = key
    }

    /// Parses `"<server-uuid>:<provider-key>"`; `nil` for anything else
    /// (no colon, not a UUID, empty key).
    public init?(_ description: String) {
        guard let colon = description.firstIndex(of: ":"),
              let uuid = UUID(uuidString: String(description[..<colon]))
        else { return nil }
        let key = String(description[description.index(after: colon)...])
        if key.isEmpty { return nil }
        self.init(server: ServerID(uuid: uuid), key: key)
    }

    public var description: String {
        "\(server):\(key)"
    }

    public static func < (lhs: ItemRef, rhs: ItemRef) -> Bool {
        (lhs.server, lhs.key) < (rhs.server, rhs.key)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let parsed = ItemRef(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "invalid item reference `\(text)`")
        }
        self = parsed
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}
