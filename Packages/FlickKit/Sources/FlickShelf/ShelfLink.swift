import Foundation

/// A Top Shelf link (§3.7): `flick://item?server=<uuid>&key=<key>` opens a
/// title's page, `flick://play?server=<uuid>&key=<key>` plays it. The key is
/// a percent-encoded query value: a `/`, `?`, `&` or `+` in it survives.
public enum ShelfLink: Equatable, Sendable {
    case item(server: UUID, key: String)
    case play(server: UUID, key: String)

    public static let scheme = "flick"

    /// Only unreserved ASCII stays as is in a value; everything else is percent-encoded.
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// `nil` for anything that is not a well-formed `flick://item` or `flick://play` link.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let query = parts.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        guard let server = value("server").flatMap(UUID.init(uuidString:)),
              let key = value("key"), !key.isEmpty else { return nil }
        switch parts.host?.lowercased() {
        case "item": self = .item(server: server, key: key)
        case "play": self = .play(server: server, key: key)
        default: return nil
        }
    }

    public var server: UUID {
        switch self { case .item(let server, _), .play(let server, _): server }
    }

    public var key: String {
        switch self { case .item(_, let key), .play(_, let key): key }
    }

    public var url: URL {
        let action = switch self {
        case .item: "item"
        case .play: "play"
        }
        let encoded = self.key.addingPercentEncoding(withAllowedCharacters: Self.unreserved) ?? ""
        // Scheme, host and an all-ASCII percent-encoded query always make a URL.
        return URL(string: "\(Self.scheme)://\(action)?server=\(server.uuidString.lowercased())&key=\(encoded)")!
    }
}
