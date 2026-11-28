import Foundation
import Testing
import FlickNet
import FlickTestSupport
@testable import FlickServer

// The real client against a scripted FlickSync: REST through StubURLProtocol,
// the WebSocket through FakeSyncServer, time through ManualClock. Port of
// DESK `crates/flicksync/tests/session.rs` and of the edge cases of
// DESK `docs/FLICKSYNC_INTEGRATION.md` the session owns.

/// One client, its fake server, player and clock, and what it told the UI.
@MainActor final class SessionHarness {
    let server = FakeSyncServer()
    let player = FakePlayer()
    let clock = ManualClock()
    let rest: StubSession
    private(set) var events: [ClientEvent] = []
    /// The room's connection state when each notice came (the room is gone once `left` arrives).
    private(set) var connectionAtNotice: [ConnectionState?] = []
    private(set) var client: FlickSyncClient!
    private var probes = 0

    init() {
        rest = StubSession { _ in
            (201, ["Content-Type": "application/json"],
             Data(#"{"room_id":"ROOM1","share_code":"ROOM-1","participant_id":"me","host_id":"alice","ws_path":"/api/v1/rooms/ROOM1/ws"}"#.utf8))
        }
        let base = URL(string: "http://sync.test/")!
        client = FlickSyncClient(
            rest: SyncREST(http: rest.client(), base: base),
            base: base,
            token: { [server] () async throws(SyncError) -> String in try server.mint() },
            sockets: server,
            controller: player,
            clock: clock,
            jitter: { 0.5 },
            onEvent: { [weak self] event in self?.record(event) }
        )
    }

    private func record(_ event: ClientEvent) {
        events.append(event)
        if case .notice = event { connectionAtNotice.append(client.room?.connection) }
    }

    /// Joins a room and waits for its WebSocket.
    func join() async throws -> FakeSocket {
        let before = server.sockets.count
        _ = try await client.joinRoom("room-1")
        await eventually { server.sockets.count > before && client.room?.connection == .connected }
        return try #require(server.socket)
    }

    /// Waits until every frame pushed to `socket` so far was handled.
    func settle(_ socket: FakeSocket) async {
        probes += 1
        let probe = "probe\(probes)"
        socket.push(#"{"protocol_version":1,"type":"\#(probe)"}"#)
        await eventually { client.debug().lastServerEvent == probe }
    }

    /// After a drop: `reconnecting` at once, then the first back-off wait (0.5 s).
    func waitForReconnecting() async {
        await eventually { client.room?.connection == .reconnecting && clock.pending == 1 }
        #expect(client.room?.connection == .reconnecting)
    }

    /// Moves the clock once something sleeps on it (the ticker or a back-off wait).
    func advance(_ duration: Duration) async {
        await eventually { clock.pending > 0 }
        clock.advance(by: duration)
    }
}

@MainActor @Suite struct SyncSessionTests {
    // MARK: tests/session.rs

    @Test func followsTheRoomWithoutEchoingRemoteChanges() async throws {
        let h = SessionHarness()
        let room = try await h.client.createRoom(.everyone)
        #expect(room.shareCode == "ROOM-1")
        await eventually { h.server.sockets.count == 1 && h.client.room?.connection == .connected }
        let socket = try #require(h.server.socket)

        // Joining a playing room: media is loaded, then we land on the canonical position.
        socket.push(Frames.roomState("playing", 500, 3))
        await eventually { h.player.calls("load") == 1 && h.player.seeks.contains(500) }
        #expect(h.player.seeks == [500])
        #expect(h.client.room?.participants.count == 2 && h.client.room?.isHost == false)

        // The room pauses: we pause, and the pause is NOT sent back.
        socket.push(Frames.playback("playback_pause", "paused", 510, 4))
        await eventually { h.player.calls("pause") >= 1 }
        for _ in 0..<3 { await h.advance(.milliseconds(400)) }
        await h.settle(socket)
        #expect(!socket.received.contains { $0.contains("playback_pause") }, "echoed: \(socket.received)")

        // A stale state (sequence 2 < 4) is ignored.
        let plays = h.player.calls("play")
        socket.push(Frames.playback("playback_play", "playing", 10, 2))
        await h.settle(socket)
        #expect(h.player.calls("play") == plays)
        #expect(h.client.room?.playback?.sequence == 4)

        // A user seek is sent as a command, with the last applied sequence, and NOT applied locally.
        let seeks = h.player.calls("seek")
        try h.client.userSeek(42.5)
        let sent = { socket.received.contains { $0.contains("playback_seek") && $0.contains("42.5") && $0.contains(#""sequence":4"#) } }
        await eventually { sent() }
        #expect(sent())
        #expect(h.player.calls("seek") == seeks)

        await h.client.leave()
        #expect(socket.received.contains { $0.contains("leave_room") })
        #expect(!h.client.inRoom)
        #expect(h.client.room == nil)
        #expect(h.events == [.left(reason: nil)])
    }

    @Test func reconnectsKeepsTheRoomAndResynchronizes() async throws {
        let h = SessionHarness()
        let first = try await h.join()
        first.push(Frames.roomState("paused", 50, 5))
        await eventually { h.player.calls("load") == 1 && h.player.state.paused && h.player.state.position == 50 }
        let pauses = h.player.calls("pause")

        // The first attempt after the drop fails: 0.5 s, a failure, then 1 s more.
        h.server.script([.retry("down")])
        first.drop()
        await h.waitForReconnecting()
        // The user is not kicked out; the player was not paused or stopped by the drop.
        #expect(h.client.inRoom)
        #expect(h.player.calls("unload") == 0)
        #expect(h.player.calls("pause") == pauses)
        #expect(throws: SyncError.network("not connected"), "no command while it could not be sent") { try h.client.userPlay() }

        h.clock.advance(by: .milliseconds(500))
        // The failed attempt at 0.5 s (token-3; the join's socket had token-2), then a 1 s wait.
        await eventually { h.server.tokens.count == 2 && h.clock.pending == 1 }
        #expect(h.server.tokens == ["token-2", "token-3"])
        #expect(h.client.room?.connection == .reconnecting)
        h.clock.advance(by: .milliseconds(1000))
        await eventually { h.server.sockets.count == 2 && h.client.room?.connection == .connected }
        // After the reconnect the server tells the room moved on: we resync, the media is not reloaded.
        let second = try #require(h.server.socket)
        second.push(Frames.roomState("playing", 90, 9))
        // 90 s plus the 1.5 s the client's clock moved since the server time.
        await eventually { h.player.seeks.contains { abs($0 - 91.5) < 0.001 } }
        #expect(h.player.seeks.contains { abs($0 - 91.5) < 0.001 })
        #expect(h.player.calls("load") == 1, "same media: no reload")
        #expect(h.player.calls("play") == 1)
        #expect(h.client.room?.connection == .connected)
        // A fresh token before every attempt (token-1 went to the join call).
        #expect(h.server.tokens == ["token-2", "token-3", "token-4"])
        await h.client.leave()
    }

    @Test func missingMediaKeepsUsInTheRoom() async throws {
        let h = SessionHarness()
        h.player.loadResult = .unavailable
        let socket = try await h.join()
        socket.push(Frames.roomState("playing", 5, 1))
        await eventually { h.events.contains(.mediaUnavailable(title: "A Movie")) }
        #expect(h.events == [.mediaUnavailable(title: "A Movie")])
        #expect(h.client.inRoom)
        #expect(h.client.room?.connection == .connected)
        // And nothing was done to the (absent) player, tick after tick.
        await h.advance(.milliseconds(400))
        await h.settle(socket)
        #expect(h.player.log == ["load"])
        await h.client.leave()
    }

    @Test func roomClosureReturnsToTheLobbyAndNonHostsCannotPickMedia() async throws {
        let h = SessionHarness()
        let socket = try await h.join()
        socket.push(Frames.roomState("paused", 0, 1))
        await eventually { h.client.room?.participants.count == 2 }

        let media = MediaRef(provider: .plex, serverID: "s", mediaID: "1", mediaType: .movie)
        #expect(throws: SyncError.server(code: "NOT_HOST"), "only the host chooses") { try h.client.selectMedia(media) }

        socket.push(#"{"protocol_version":1,"type":"room_closed","payload":{"reason":"host_closed"}}"#)
        await eventually { h.events.contains(.left(reason: "host_closed")) }
        #expect(h.events == [.notice(.roomClosed), .left(reason: "host_closed")])
        #expect(!h.client.inRoom)
        #expect(h.client.room == nil)
        #expect(socket.closedByClient)
    }

    // MARK: FLICKSYNC_INTEGRATION.md edge cases

    /// #26: malformed data is dropped, the connection is kept.
    @Test func aMalformedFrameKeepsTheConnection() async throws {
        let h = SessionHarness()
        let socket = try await h.join()
        socket.push("{not json")
        socket.push(Frames.roomState("playing", -1, 1))
        socket.push(#"{"protocol_version":1,"type":"playback_pause","payload":{"state":"paused"}}"#)
        socket.push(Frames.roomState("paused", 30, 2))
        await eventually { h.player.seeks.contains(30) }
        #expect(h.client.room?.playback?.sequence == 2)
        #expect(h.server.sockets.count == 1)
        #expect(h.client.room?.connection == .connected)
        #expect(!socket.closedByClient)
        #expect(h.events.isEmpty)

        // Another protocol version is not malformed: the room is refused.
        socket.push(#"{"protocol_version":2,"type":"room_closed","payload":{"reason":"x"}}"#)
        await eventually { h.events.contains(.left(reason: "refused")) }
        #expect(h.events == [.notice(.incompatibleVersion), .left(reason: "refused")])
    }

    /// #1: the room stays paused; nothing but the clock pings is sent.
    @Test func hostNeverStartingSendsNothing() async throws {
        let h = SessionHarness()
        _ = try await h.client.createRoom(.everyone)
        await eventually { h.client.room?.connection == .connected }
        let socket = try #require(h.server.socket)
        socket.push(Frames.roomState("paused", 0, 0, host: "me", media: false))
        await eventually { h.client.room?.isHost == true }
        // Six seconds of ticks: past the ping burst and a report interval.
        for _ in 0..<15 { await h.advance(.milliseconds(400)) }
        await h.settle(socket)
        #expect(socket.received.isEmpty, "sent: \(socket.received)")
        // At 0, 1.2, 2.4 and 3.6 s, then only every 30 s.
        #expect(socket.pings == 4)
        #expect(h.player.log.isEmpty)
        await h.client.leave()
    }

    /// #12: an older `room_state` after a reconnect is ignored by the sequence guard.
    @Test func staleRoomStateAfterReconnectIsIgnored() async throws {
        let h = SessionHarness()
        let first = try await h.join()
        first.push(Frames.roomState("paused", 50, 5))
        await eventually { h.player.state.paused && h.player.state.position == 50 }
        first.drop()
        await h.waitForReconnecting()
        h.clock.advance(by: .milliseconds(500))
        await eventually { h.server.sockets.count == 2 && h.client.room?.connection == .connected }
        let second = try #require(h.server.socket)
        #expect(second !== first)
        let calls = h.player.log.count

        second.push(Frames.roomState("playing", 10, 3))
        await h.settle(second)
        #expect(h.player.log.count == calls, "no play, no seek to the stale position")
        #expect(h.client.debug().sequence == 5)
        #expect(h.client.room?.playback?.sequence == 5)
        #expect(h.client.room?.playback?.state == .paused)
        await h.client.leave()
    }

    /// #10-11: back-off 0.5/1/2/4/8/10 s, a fresh token each try, `unavailable` after 60 s.
    @Test func downForSixtySecondsGivesUp() async throws {
        let h = SessionHarness()
        let socket = try await h.join()
        h.server.script(Array(repeating: .retry("down"), count: 20))
        socket.drop()
        // Jitter 0.5 is no jitter: the waits are exact, and the first one comes before any attempt.
        let waits = [500, 1000, 2000, 4000, 8000, 10_000, 10_000, 10_000, 10_000, 10_000]
        for (i, ms) in waits.enumerated() {
            await eventually { h.server.tokens.count == 1 + i && h.clock.pending == 1 && h.client.room?.connection == .reconnecting }
            #expect(h.server.tokens.count == 1 + i)
            #expect(h.client.room?.connection == .reconnecting)
            h.clock.advance(by: .milliseconds(ms - 1))
            #expect(h.clock.pending == 1, "waited less than \(ms) ms")
            h.clock.advance(by: .milliseconds(1))
        }
        // The attempt that fails 65.5 s after the drop gives up.
        await eventually { h.events.contains(.left(reason: "unavailable")) }
        #expect(h.server.tokens.count == 11)
        #expect(Set(h.server.tokens).count == 11, "a fresh token for each attempt")
        #expect(h.events == [.notice(.unavailable), .left(reason: "unavailable")])
        #expect(h.connectionAtNotice == [.unavailable])
        #expect(!h.client.inRoom)
    }

    /// #17: a refused token is refreshed once, right away, then the session ends.
    @Test func aRefusedTokenIsRefreshedOnceThenTheSessionEnds() async throws {
        let h = SessionHarness()
        h.server.script([.unauthenticated, .unauthenticated])
        _ = try await h.client.joinRoom("room-1")
        // The clock never moves: there was no back-off wait between the two.
        await eventually { h.events.contains(.left(reason: "authentication_failed")) }
        #expect(h.server.tokens == ["token-2", "token-3"])
        #expect(h.events == [.notice(.sessionExpired), .left(reason: "authentication_failed")])
        #expect(h.connectionAtNotice == [.authenticationFailed])
        #expect(!h.client.inRoom)
    }

    /// #16: a server that never answered is given up after three attempts.
    @Test func firstConnectionGivesUpAfterThreeAttempts() async throws {
        let h = SessionHarness()
        h.server.script([.retry("down"), .retry("down"), .retry("down"), nil])
        _ = try await h.client.joinRoom("room-1")
        await h.advance(.milliseconds(500))
        await h.advance(.milliseconds(1000))
        await eventually { h.events.contains(.left(reason: "unavailable")) }
        #expect(h.server.tokens.count == 3)
        #expect(h.server.sockets.isEmpty)
        #expect(h.events == [.notice(.unavailable), .left(reason: "unavailable")])
        #expect(h.connectionAtNotice == [.unavailable])
    }

    /// Close 4001: the same seat opened elsewhere; reconnecting would steal it back.
    @Test func replacedByAnotherDeviceDoesNotReconnect() async throws {
        let h = SessionHarness()
        let socket = try await h.join()
        socket.drop(code: 4001)
        await eventually { h.events.contains(.left(reason: "replaced")) }
        #expect(h.events == [.notice(.generic), .left(reason: "replaced")])
        #expect(h.server.tokens.count == 1)
        #expect(!h.client.inRoom)
    }

    @Test func closeCodesEndTheSession() async throws {
        let h = SessionHarness()
        for (code, reason) in [(4002, "removed"), (4003, "closed"), (1008, "refused")] {
            let socket = try await h.join()
            socket.drop(code: code)
            await eventually { h.events.last == .left(reason: reason) }
            #expect(h.events.last == .left(reason: reason), "close code \(code)")
            #expect(!h.client.inRoom)
        }
        #expect(h.server.tokens.count == 3, "none of them reconnects")
        #expect(!h.events.contains { if case .notice = $0 { true } else { false } })
    }

    /// 4003 after `room_closed`: the room's own reason wins over the bare close code.
    @Test func aClosedRoomKeepsItsReasonOverTheCloseCode() async throws {
        let h = SessionHarness()
        let socket = try await h.join()
        socket.push(#"{"protocol_version":1,"type":"room_closed","payload":{"reason":"expired"}}"#)
        socket.drop(code: 4003)
        await eventually { h.events.contains { if case .left = $0 { true } else { false } } }
        #expect(h.events == [.notice(.roomClosed), .left(reason: "expired")])
        #expect(h.server.tokens.count == 1)
    }

    /// #22: the other side going away (1006) is a drop like any other: reconnect, say nothing.
    @Test func aDroppedSocketIsJustADrop() async throws {
        let h = SessionHarness()
        let first = try await h.join()
        first.drop()
        await h.waitForReconnecting()
        #expect(first.received.isEmpty, "nothing said to the server, not even leave_room")
        #expect(h.events.isEmpty)
        #expect(h.client.inRoom)
        h.clock.advance(by: .milliseconds(500))
        await eventually { h.server.sockets.count == 2 && h.client.room?.connection == .connected }
        #expect(h.server.sockets.count == 2)
        #expect(h.client.room?.connection == .connected)
        #expect(first.received.isEmpty)
        #expect(h.events.isEmpty)
        await h.client.leave()
    }

    // MARK: client.rs details

    /// The player opened again during a back-off: the media is reloaded once connected, not forgotten.
    @Test func aReloadDuringABackOffWaitsForTheNextSocket() async throws {
        let h = SessionHarness()
        let first = try await h.join()
        first.push(Frames.roomState("paused", 50, 5))
        await eventually { h.player.calls("load") == 1 }
        first.drop()
        await h.waitForReconnecting()
        try h.client.resyncMedia()
        try h.client.resyncMedia()
        h.clock.advance(by: .milliseconds(500))
        await eventually { h.server.sockets.count == 2 && h.client.room?.connection == .connected }
        await eventually { h.player.calls("load") == 2 }
        await h.settle(try #require(h.server.socket))
        #expect(h.player.calls("load") == 2, "one reload, however many taps")
        await h.client.leave()
    }

    /// Two taps on Create (or Join) while the first waits on the server: one room, one REST call.
    @Test func aSecondOpenWhileTheFirstIsPendingIsRefused() async throws {
        let h = SessionHarness()
        let a = Task { try await h.client.createRoom(.everyone) }
        let b = Task { try await h.client.joinRoom("room-1") }
        let results = [await a.result, await b.result]
        #expect(results.filter { (try? $0.get()) != nil }.count == 1)
        #expect(results.contains { result in
            guard case let .failure(error) = result else { return false }
            return error as? SyncError == .server(code: "ALREADY_IN_ROOM")
        })
        #expect(h.rest.requests.count == 1)
        await h.client.leave()
    }

    /// `CONTROL_DENIED`, `INVALID_SEQUENCE`, `NO_MEDIA`: our idea of the room is off, ask for it.
    @Test func aRefusedCommandAsksForTheRoomState() async throws {
        let h = SessionHarness()
        let socket = try await h.join()
        socket.push(#"{"protocol_version":1,"type":"error","payload":{"code":"CONTROL_DENIED","message":"no"}}"#)
        await eventually { socket.received.contains { $0.contains(#""type":"sync_request""#) } }
        socket.push(#"{"protocol_version":1,"type":"error","payload":{"code":"CHAT_DISABLED","message":"no"}}"#)
        await h.settle(socket)
        #expect(socket.received.filter { $0.contains("sync_request") }.count == 1)
        #expect(h.events == [.notice(.controlDenied), .notice(.chatDisabled)])
        await h.client.leave()
    }

    /// Watch together turned off: the token provider says `.notConfigured`.
    @Test func aDisabledFeatureOpensNoRoomAndEndsAnOpenOne() async throws {
        let h = SessionHarness()
        h.server.refuseTokens(.notConfigured)
        await #expect(throws: SyncError.notConfigured) { try await h.client.joinRoom("room-1") }
        #expect(h.rest.requests.isEmpty)
        #expect(!h.client.inRoom)

        h.server.refuseTokens(nil)
        let socket = try await h.join()
        h.server.refuseTokens(.notConfigured)
        socket.drop()
        await h.waitForReconnecting()
        h.clock.advance(by: .milliseconds(500))
        await eventually { h.events.contains(.left(reason: "not_configured")) }
        #expect(h.events == [.notice(.notConfigured), .left(reason: "not_configured")])
        #expect(h.server.tokens.count == 1, "no connection attempt without a token")
    }
}
