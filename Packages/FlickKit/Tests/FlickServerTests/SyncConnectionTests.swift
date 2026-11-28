import Foundation
import Testing
import FlickNet
import FlickTestSupport
@testable import FlickServer

// Port of DESK `crates/flicksync/src/connection.rs` tests, plus the REST error mapping (`error_from`).
@Suite struct SyncConnectionTests {
    @Test func backoffGrowsThenPlateaus() {
        let delays = [0, 1, 2, 3, 4, 5, 40].map { SyncConnection.backoffDelay(attempt: $0, jitter: 0.5) }
        #expect(delays == [500, 1000, 2000, 4000, 8000, 10_000, 10_000].map { Duration.milliseconds($0) })
    }

    @Test func backoffJitterStaysWithinTwentyPercent() {
        for a in 0..<8 {
            let mid = SyncConnection.backoffDelay(attempt: a, jitter: 0.5)
            for j in [0.0, 0.25, 0.75, 1.0] {
                let d = SyncConnection.backoffDelay(attempt: a, jitter: j)
                #expect(abs(d / mid - 1) <= 0.21, "\(a) \(j)")
            }
        }
    }

    @Test func websocketURLFollowsTheBaseScheme() throws {
        let base = URL(string: "https://sync.example.com/")!
        #expect(try SyncConnection.wsURL(base: base, wsPath: "/api/v1/rooms/ABC/ws").absoluteString == "wss://sync.example.com/api/v1/rooms/ABC/ws")
        let local = URL(string: "http://localhost:8787")!
        #expect(try SyncConnection.wsURL(base: local, wsPath: "/api/v1/rooms/ABC/ws").absoluteString == "ws://localhost:8787/api/v1/rooms/ABC/ws")
    }

    @Test func websocketURLKeepsTheProxyPrefixOfTheBase() throws {
        let base = URL(string: "https://flick.example.com/sync/")!
        #expect(try SyncConnection.wsURL(base: base, wsPath: "/api/v1/rooms/ABC/ws").absoluteString
            == "wss://flick.example.com/sync/api/v1/rooms/ABC/ws")
        let deep = URL(string: "http://h:8080/a/b/")!
        #expect(try SyncConnection.wsURL(base: deep, wsPath: "/api/v1/rooms/ABC/ws").absoluteString == "ws://h:8080/a/b/api/v1/rooms/ABC/ws")
        // A path outside /api/v1/rooms/ is refused, even one that starts with the base's prefix.
        #expect(throws: SyncError.self) { try SyncConnection.wsURL(base: base, wsPath: "/sync/../x") }
    }

    @Test func aHostileWSPathIsRefused() {
        let base = URL(string: "https://sync.example.com/")!
        for bad in ["//evil.com/x", "/other", "/api/v1/rooms/../x", "/api/v1/rooms/a?token=1", "https://evil.com/api/v1/rooms/x", "/api/v1/rooms//x"] {
            #expect(throws: SyncError.self, "\(bad)") { try SyncConnection.wsURL(base: base, wsPath: bad) }
        }
    }

    private static func joinError(_ rest: SyncREST, code: String) async -> SyncError? {
        do throws(SyncError) {
            _ = try await rest.joinRoom(token: "t", code: code)
            return nil
        } catch {
            return error
        }
    }

    @Test func restErrorsKeepTheServerCode() async throws {
        let base = URL(string: "https://flick.example.com/sync/")!
        func failure(_ status: Int, _ body: String, code: String = "ABC") async -> SyncError? {
            let rest = SyncREST(http: .stubbed { _ in (status, ["Content-Type": "application/json"], Data(body.utf8)) }, base: base)
            return await Self.joinError(rest, code: code)
        }
        #expect(await failure(409, #"{"error":{"code":"ROOM_FULL","message":"full"}}"#) == .server(code: "ROOM_FULL"))
        #expect(await failure(410, #"{"error":{"code":"ROOM_CLOSED","message":"closed"}}"#) == .server(code: "ROOM_CLOSED"))
        #expect(await failure(401, #"{"error":{"code":"INVALID_TOKEN","message":"no"}}"#) == .unauthenticated)
        #expect(await failure(404, "") == .server(code: "ROOM_NOT_FOUND"))
        #expect(await failure(503, "") == .network("FlickSync answered 503"))
        #expect(await failure(418, "") == .server(code: "HTTP_418"))
        #expect(await failure(200, "{}") == .protocol("malformed join response"))
        #expect(await failure(200, "", code: "!!!") == .server(code: "ROOM_NOT_FOUND"))
        #expect(await failure(200, "", code: String(repeating: "A", count: 65)) == .server(code: "ROOM_NOT_FOUND"))

        let answer = #"{"room_id":"R1","participant_id":"p1","ws_path":"/api/v1/rooms/R1/ws"}"#
        let (http, session) = HTTPClient.recordingStub { _ in (200, ["Content-Type": "application/json"], Data(answer.utf8)) }
        let rest = SyncREST(http: http, base: base)
        let joined = try await rest.joinRoom(token: "jwt", code: " ab-12\n")
        #expect(joined.roomID == "R1" && joined.shareCode == "" && joined.participantID == "p1" && joined.wsPath == "/api/v1/rooms/R1/ws")
        let created = try await rest.createRoom(token: "jwt", controlMode: .hostOnly, chat: true)
        #expect(created.roomID == "R1")
        #expect(session.paths == ["/sync/api/v1/rooms/ab-12/join", "/sync/api/v1/rooms"])
        #expect(session.requests.allSatisfy { $0.httpMethod == "POST" && $0.value(forHTTPHeaderField: "Authorization") == "Bearer jwt" })
        let sent = try #require(session.requests.last?.httpBody)
        let body = try JSONSerialization.jsonObject(with: sent) as? [String: Any]
        #expect(body?["control_mode"] as? String == "host_only")
        #expect(body?["chat_enabled"] as? Bool == true)
    }
}
