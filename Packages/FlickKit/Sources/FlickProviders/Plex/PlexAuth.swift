import Foundation
import FlickCore
import FlickNet

// plex.tv authentication (PIN flow) and server discovery. The person never
// types a Plex password into this app: we create a PIN, open `app.plex.tv/auth`
// in the system browser, and poll until the PIN is linked to an account token.
// Port of `DESK/crates/providers/plex/src/auth.rs`.

public struct PinChallenge: Hashable, Sendable {
    public var id: Int
    public var code: String
    /// URL to open in the system browser.
    public var authURL: URL
}

/// A server the account can reach, with its connections ranked best-first.
public struct DiscoveredServer: Hashable, Sendable {
    public var name: String
    public var machineID: String
    public var version: String?
    public var accessToken: String
    public var owned: Bool
    /// Reachable URIs, best first (local HTTPS > local HTTP > remote > relay).
    public var reachable: [URL]

    public init(name: String, machineID: String, version: String?, accessToken: String, owned: Bool, reachable: [URL]) {
        self.name = name
        self.machineID = machineID
        self.version = version
        self.accessToken = accessToken
        self.owned = owned
        self.reachable = reachable
    }
}

public struct PlexAccount: Hashable, Sendable {
    public var token: String
    public var userID: String
    public var username: String
    public var avatar: URL?
}

/// A member of the account's Plex Home.
public struct HomeMember: Hashable, Sendable {
    /// Account id, as `PlexAccount.userID` reports it once switched.
    public var id: String
    public var uuid: String
    public var name: String
    public var avatar: URL?
    /// plex.tv asks this member's PIN on switch.
    public var protected: Bool
    public var admin: Bool
}

extension PlexAccount: CustomStringConvertible, CustomDebugStringConvertible {
    /// Never shows the token: accounts end up in logs and test output.
    public var description: String { "PlexAccount(\(username), token: ***)" }
    public var debugDescription: String { description }
}

extension DiscoveredServer: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "DiscoveredServer(\(name), \(reachable.count) address(es), token: ***)" }
    public var debugDescription: String { description }
}

public struct PlexAuth: Sendable {
    public static let plexTV = URL(string: "https://plex.tv/")!

    let http: HTTPClient
    let identity: PlexIdentity
    let base: URL

    /// `base` is plex.tv; tests point it at a stub.
    public init(http: HTTPClient, identity: PlexIdentity, base: URL = PlexAuth.plexTV) {
        self.http = http
        self.identity = identity
        self.base = base
    }

    private func request(_ method: String, _ path: String, _ query: [(String, String)] = [], token: String?) -> URLRequest {
        var request = URLRequest(url: base.joining(path).appendingQuery(query))
        request.httpMethod = method
        identity.apply(to: &request, token: token)
        return request
    }

    /// `strong: false` asks for the short 4-character code that plex.tv/link accepts (TVs, no browser).
    public func startPin(strong: Bool = true) async throws(FlickError) -> PinChallenge {
        let pin: PlexPin = try await http.json(for: request("POST", "api/v2/pins", strong ? [("strong", "true")] : [], token: nil))
        // The fragment is what app.plex.tv reads; characters of the URL fragment set
        // (space, quotes, angle brackets, backtick) are percent-encoded like `Url::set_fragment` does.
        let fragment = "?clientID=\(identity.clientIdentifier)&code=\(pin.code)&context%5Bdevice%5D%5Bproduct%5D=\(identity.product)"
        let encoded = fragment.unicodeScalars.map { scalar -> String in
            " \"<>`".unicodeScalars.contains(scalar) || scalar.value < 0x20 ? String(format: "%%%02X", scalar.value) : String(scalar)
        }.joined()
        guard let authURL = URL(string: "https://app.plex.tv/auth#\(encoded)") else {
            throw .protocol(FlickCode.netBadAnswer.tag("The server's answer could not be understood. Is the server up to date?"))
        }
        return PinChallenge(id: pin.id, code: pin.code, authURL: authURL)
    }

    /// `nil` while the person has not approved the PIN yet.
    public func pollPin(id: Int) async throws(FlickError) -> PlexAccount? {
        let pin: PlexPin = try await http.json(for: request("GET", "api/v2/pins/\(id)", token: nil))
        guard let token = pin.authToken, !token.isEmpty else { return nil }
        return try await account(token: token)
    }

    public func account(token: String) async throws(FlickError) -> PlexAccount {
        let user: PlexUser = try await http.json(for: request("GET", "api/v2/user", token: token))
        return PlexAccount(
            token: token, userID: String(user.id), username: user.title ?? user.username ?? user.uuid,
            avatar: plexAbsoluteURL(user.thumb)
        )
    }

    /// Members of the account's Plex Home (just the account itself when it has no Home).
    public func homeUsers(accountToken: String) async throws(FlickError) -> [HomeMember] {
        let home: PlexHomeUsers = try await http.json(for: request("GET", "api/v2/home/users", token: accountToken))
        return home.users.map { u in
            HomeMember(
                id: String(u.id), uuid: u.uuid,
                name: u.title.flatMap { $0.isEmpty ? nil : $0 } ?? u.username ?? u.uuid,
                avatar: plexAbsoluteURL(u.thumb), protected: u.protected, admin: u.admin
            )
        }
    }

    /// Switches to a Home member; plex.tv checks `pin` for protected ones.
    /// Returns the member's own account token.
    public func switchUser(accountToken: String, uuid: String, pin: String?) async throws(FlickError) -> String {
        let query = pin.map { [("pin", $0)] } ?? []
        let user: PlexSwitchedUser = try await http.json(for: request("POST", "api/v2/home/users/\(uuid)/switch", query, token: accountToken))
        return user.authToken
    }

    /// Lists servers and probes every advertised connection concurrently.
    public func discover(accountToken: String) async throws(FlickError) -> [DiscoveredServer] {
        let query = [("includeHttps", "1"), ("includeRelay", "1"), ("includeIPv6", "1")]
        let resources: [PlexResource] = try await http.json(for: request("GET", "api/v2/resources", query, token: accountToken))
        // The account token only goes to servers the account owns: a shared
        // server without its own access token is not usable, not a reason to
        // hand it the account's.
        let servers = resources.filter { $0.provides.split(separator: ",").contains("server") && ($0.accessToken != nil || $0.owned) }
        return await orderedConcurrentMap(servers, limit: max(servers.count, 1)) { r in
            let token = r.accessToken ?? accountToken
            return DiscoveredServer(
                name: r.name, machineID: r.clientIdentifier, version: r.productVersion, accessToken: token,
                owned: r.owned, reachable: await self.rankConnections(r)
            )
        }
    }

    private func rankConnections(_ resource: PlexResource) async -> [URL] {
        // Preference order before latency: local > remote > relay, https first.
        // Ties keep the server's order.
        func key(_ c: PlexConnection) -> [Int] {
            [c.relay ? 1 : 0, c.local ? 0 : 1, c.uri.hasPrefix("https") ? 0 : 1, c.ipv6 ? 1 : 0]
        }
        let ranked = resource.connections.enumerated()
            .sorted { a, b in
                let (ka, kb) = (key(a.element), key(b.element))
                return ka == kb ? a.offset < b.offset : ka.lexicographicallyPrecedes(kb)
            }
            .map(\.element)
        let checks = await orderedConcurrentMap(ranked, limit: max(ranked.count, 1)) { c -> URL? in
            guard let url = plexAbsoluteURL(c.uri) else { return nil }
            var probe = URLRequest(url: url.joining("identity"))
            probe.timeoutInterval = 4
            // `/identity` answers without authentication: no token to a candidate address.
            identity.apply(to: &probe, token: nil)
            return (try? await http.data(for: probe)) != nil ? url : nil
        }
        return checks.compactMap { $0 }
    }

    /// Maps a relay-only situation to an honest error for the UI.
    public static func requireReachable(_ server: DiscoveredServer) throws(FlickError) -> URL {
        guard let url = server.reachable.first else {
            throw .network(FlickCode.srvPlexNoRoute.tag("None of the addresses of \(server.name) can be reached from this network. Check that the server is on and remote access is enabled."))
        }
        return url
    }
}
