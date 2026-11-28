import Foundation
import FlickNet

// Networking helpers: REST room calls, the WebSocket address, reconnection
// back-off. Port of `DESK/crates/flicksync/src/connection.rs`. No room or
// playback logic lives here.

public enum SyncConnection {
    /// Stop retrying after this long without a connection: the server dropped
    /// our seat (30 s grace) well before, so the UI offers "rejoin" instead.
    public static let giveUpAfter: Duration = .seconds(60)

    /// Back-off between reconnection attempts: 0.5 s, 1 s, 2 s, 4 s, 8 s, then
    /// every 10 s, each ± 20 % (`jitter` in 0…1) so a restarted server is not
    /// hit by everybody at once.
    public static func backoffDelay(attempt: Int, jitter: Double) -> Duration {
        let steps: [Double] = [500, 1000, 2000, 4000, 8000]
        let base = steps.indices.contains(attempt) ? steps[attempt] : 10_000
        let j = jitter.isFinite ? min(max(jitter, 0), 1) : 0.5
        return .milliseconds(Int(base * (1 + (j - 0.5) * 0.4)))
    }

    /// `https://sync.example.com/` + `/api/v1/rooms/X/ws` → `wss://sync.example.com/api/v1/rooms/X/ws`.
    /// Behind a proxy prefix: `https://flick.example.com/sync/` → `wss://flick.example.com/sync/api/v1/rooms/X/ws`.
    /// `wsPath` comes from the server, so it is only accepted as a plain
    /// absolute path under `/api/v1/rooms/`: never another host or scheme.
    public static func wsURL(base: URL, wsPath: String) throws(SyncError) -> URL {
        guard wsPath.hasPrefix("/api/v1/rooms/"),
              !wsPath.contains("//"), !wsPath.contains(".."), !wsPath.contains("?"), !wsPath.contains("#") else {
            throw .protocol("unexpected websocket path")
        }
        guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw .notConfigured }
        switch parts.scheme?.lowercased() {
        case "https", "wss": parts.scheme = "wss"
        case "http", "ws": parts.scheme = "ws"
        default: throw .notConfigured
        }
        // The API paths are relative to the base, whose own path (a proxy prefix) stays.
        var prefix = parts.path
        while prefix.hasSuffix("/") { prefix.removeLast() }
        // `path`, not `percentEncodedPath`: the setter encodes instead of trapping on a hostile string.
        parts.path = prefix + wsPath
        parts.query = nil
        parts.fragment = nil
        guard let url = parts.url else { throw .protocol("unexpected websocket path") }
        return url
    }
}

/// The answer to a create or join call.
public struct JoinedRoom: Decodable, Equatable, Sendable {
    public var roomID: String
    public var shareCode: String
    public var participantID: String
    public var wsPath: String

    enum CodingKeys: String, CodingKey {
        case roomID = "room_id", shareCode = "share_code", participantID = "participant_id", wsPath = "ws_path"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        roomID = try c.decode(String.self, forKey: .roomID)
        shareCode = try c.decodeIfPresent(String.self, forKey: .shareCode) ?? ""
        participantID = try c.decode(String.self, forKey: .participantID)
        wsPath = try c.decode(String.self, forKey: .wsPath)
    }
}

/// The room REST calls (`docs/protocol.md`), against the invitation's base URL.
public struct SyncREST: Sendable {
    public let http: HTTPClient
    public let base: URL

    public init(http: HTTPClient, base: URL) {
        self.http = http
        self.base = base
    }

    public func createRoom(token: String, controlMode: ControlMode, chat: Bool) async throws(SyncError) -> JoinedRoom {
        var request = URLRequest(url: base.joining("api/v1/rooms"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"control_mode":"\#(controlMode.rawValue)","chat_enabled":\#(chat)}"#.utf8)
        return try await send(request, token: token, malformed: "malformed create response")
    }

    /// `code`: a share code or room id; the server normalizes case and hyphens.
    public func joinRoom(token: String, code: String) async throws(SyncError) -> JoinedRoom {
        let code = code.filter { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" }
        guard !code.isEmpty, code.count <= 64 else { throw .server(code: "ROOM_NOT_FOUND") }
        var request = URLRequest(url: base.joining("api/v1/rooms/\(code)/join"))
        request.httpMethod = "POST"
        return try await send(request, token: token, malformed: "malformed join response")
    }

    public func health() async -> Bool {
        var request = URLRequest(url: base.joining("health"))
        request.timeoutInterval = 5
        guard let response = try? await http.exchange(request).1 else { return false }
        return (200..<300).contains(response.statusCode)
    }

    private func send(_ request: URLRequest, token: String, malformed: String) async throws(SyncError) -> JoinedRoom {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data: Data
        let response: HTTPURLResponse
        do throws(URLError) {
            (data, response) = try await http.exchange(request)
        } catch {
            // Only the kind: the description could carry the room code.
            throw .network("URLError \(error.code.rawValue)")
        }
        guard (200..<300).contains(response.statusCode) else { throw Self.errorFrom(status: response.statusCode, body: data) }
        do {
            return try JSONDecoder().decode(JoinedRoom.self, from: data)
        } catch {
            throw .protocol(malformed)
        }
    }

    private struct ErrorBody: Decodable {
        struct Detail: Decodable { let code: String }
        let error: Detail
    }

    /// Port of `error_from`: the server's `error.code` wins over the status.
    static func errorFrom(status: Int, body: Data) -> SyncError {
        let code = try? JSONDecoder().decode(ErrorBody.self, from: body).error.code
        switch (status, code) {
        case (401, _): return .unauthenticated
        case let (_, code?): return .server(code: code)
        case (404, _): return .server(code: "ROOM_NOT_FOUND")
        case (500...599, _): return .network("FlickSync answered \(status)")
        default: return .server(code: "HTTP_\(status)")
        }
    }
}
