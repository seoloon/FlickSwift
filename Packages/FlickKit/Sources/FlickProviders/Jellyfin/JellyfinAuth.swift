import Foundation
import FlickCore
import FlickNet

/// Result of a successful login; the token goes to the OS keychain.
public struct JellyfinSession: Hashable, Sendable {
    public var baseURL: URL
    public var token: String
    public var userID: String
    public var userName: String
    public var isAdmin: Bool
    public var serverID: String
    public var serverName: String
    public var version: String?
}

extension JellyfinSession: CustomStringConvertible, CustomDebugStringConvertible {
    /// Never shows the token: sessions end up in logs and test output.
    public var description: String { "JellyfinSession(\(userName)@\(serverName), token: ***)" }
    public var debugDescription: String { description }
}

/// A user listed on the server's sign-in screen.
public struct JellyfinPublicUser: Hashable, Sendable {
    public var id: String
    public var name: String
    /// Public picture URL (no token needed).
    public var avatar: URL?
    public var hasPassword: Bool
}

/// Connection and authentication (password or Quick Connect).
/// Port of `Connector` in `DESK/crates/providers/jellyfin/src/auth.rs`.
public struct JellyfinAuth: Sendable {
    let http: HTTPClient
    let identity: JellyfinIdentity

    public init(http: HTTPClient, identity: JellyfinIdentity) {
        self.http = http
        self.identity = identity
    }

    /// Normalises user input ("192.168.1.10:8096", "https://jf.example/jellyfin")
    /// and checks that a Jellyfin server answers there. The URL returned always
    /// ends with a slash and keeps a reverse-proxy prefix.
    public func probe(_ input: String) async throws(FlickError) -> (URL, PublicSystemInfo) {
        var input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        while input.hasSuffix("/") { input.removeLast() }
        let candidates = input.hasPrefix("http://") || input.hasPrefix("https://") ? [input] : ["https://\(input)", "http://\(input)"]
        var last = FlickError.invalid(FlickCode.netAddress.tag("\"\(Self.withoutCredentials(input))\" is not a server address. Use something like https://my-server:8920."))
        for candidate in candidates {
            guard let url = Self.baseURL(candidate) else { continue }
            do {
                return (url, try await publicInfo(url))
            } catch {
                last = error
            }
        }
        throw last
    }

    /// A well-formed http(s) base URL with a host, always ending in "/".
    /// A `user:password@` part is dropped: the address is stored in plain
    /// text and shown in messages.
    private static func baseURL(_ text: String) -> URL? {
        guard var parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.host, !host.isEmpty, !host.contains(where: \.isWhitespace) else { return nil }
        parts.user = nil
        parts.password = nil
        if !parts.path.hasSuffix("/") { parts.path += "/" }
        return parts.url
    }

    /// What was typed, without anything before an `@` in the authority (a password, maybe).
    private static func withoutCredentials(_ input: String) -> String {
        let schemeEnd = input.range(of: "://")?.upperBound ?? input.startIndex
        let authorityEnd = input[schemeEnd...].firstIndex { $0 == "/" || $0 == "?" || $0 == "#" } ?? input.endIndex
        guard let at = input[schemeEnd..<authorityEnd].lastIndex(of: "@") else { return input }
        return String(input[..<schemeEnd] + input[input.index(after: at)...])
    }

    private func publicInfo(_ base: URL) async throws(FlickError) -> PublicSystemInfo {
        let info: PublicSystemInfo = try await http.json(for: URLRequest(url: base.joining("System/Info/Public")))
        if let product = info.productName, !product.contains("Jellyfin") {
            throw .protocol(FlickCode.srvNotJellyfin.tag("\(base.absoluteString) answered, but it is not a Jellyfin server."))
        }
        return info
    }

    private func request(_ base: URL, _ path: String, method: String = "GET", body: [String: String]? = nil, query: [(String, String)] = []) -> URLRequest {
        var request = URLRequest(url: base.joining(path).appendingQuery(query))
        request.httpMethod = method
        request.setValue(identity.header(token: nil), forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    public func login(base: URL, username: String, password: String) async throws(FlickError) -> JellyfinSession {
        let auth: AuthenticationResult = try await http.json(for: request(base, "Users/AuthenticateByName", method: "POST", body: ["Username": username, "Pw": password]))
        return try await session(base, auth)
    }

    /// Users the server shows on its sign-in screen (no authentication).
    /// Users hidden from that screen are not listed.
    public func publicUsers(base: URL) async throws(FlickError) -> [JellyfinPublicUser] {
        let users: [PublicUserDto] = try await http.json(for: request(base, "Users/Public"))
        return users.map { u in
            let avatar = u.primaryImageTag.map {
                base.joining("Users/\(u.id)/Images/Primary").appendingQuery([("tag", $0), ("maxHeight", "256")])
            }
            return JellyfinPublicUser(id: u.id, name: u.name, avatar: avatar, hasPassword: u.hasPassword)
        }
    }

    /// Starts Quick Connect: show `code` to the person, then poll with `secret`.
    public func quickConnectStart(base: URL) async throws(FlickError) -> QuickConnectResult {
        do {
            return try await http.json(for: request(base, "QuickConnect/Initiate", method: "POST"))
        } catch .unauthorized, .forbidden {
            throw .unsupported(FlickCode.authQuickConnect.tag("Quick Connect is turned off on this Jellyfin server. Sign in with a user name and password."))
        }
    }

    /// Returns a session once the person approved the code on another device.
    public func quickConnectPoll(base: URL, secret: String) async throws(FlickError) -> JellyfinSession? {
        let state: QuickConnectResult = try await http.json(for: request(base, "QuickConnect/Connect", query: [("secret", secret)]))
        guard state.authenticated else { return nil }
        let auth: AuthenticationResult = try await http.json(for: request(base, "Users/AuthenticateWithQuickConnect", method: "POST", body: ["Secret": secret]))
        return try await session(base, auth)
    }

    private func session(_ base: URL, _ auth: AuthenticationResult) async throws(FlickError) -> JellyfinSession {
        let info = try await publicInfo(base)
        return JellyfinSession(
            baseURL: base, token: auth.accessToken, userID: auth.user.id, userName: auth.user.name,
            isAdmin: auth.user.policy?.isAdministrator ?? false, serverID: auth.serverId,
            serverName: info.serverName ?? "Jellyfin", version: info.version
        )
    }
}
