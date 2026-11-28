import Foundation
import Synchronization
@testable import FlickServer

/// One WebSocket of the scripted FlickSync: the test pushes frames and closes
/// it; it records what the client sent. Port of `serve` in DESK `tests/session.rs`.
final class FakeSocket: SyncSocket {
    private struct State {
        var queued: [SocketFrame] = []
        var waiter: CheckedContinuation<SocketFrame, Never>?
        var sent: [String] = []
        var closedByClient = false
    }

    private let state = Mutex(State())

    /// What the client sent, pings left out (as the desktop's test server does).
    var received: [String] { state.withLock { $0.sent }.filter { !$0.contains(#""type":"ping""#) } }
    var pings: Int { state.withLock { $0.sent }.filter { $0.contains(#""type":"ping""#) }.count }
    var closedByClient: Bool { state.withLock { $0.closedByClient } }

    func push(_ text: String) { deliver(.text(text)) }

    /// The server ends the connection (1006: no close frame).
    func drop(code: Int = 1006) { deliver(.closed(code: code)) }

    private func deliver(_ frame: SocketFrame) {
        let waiter = state.withLock { s -> CheckedContinuation<SocketFrame, Never>? in
            guard let waiter = s.waiter else {
                s.queued.append(frame)
                return nil
            }
            s.waiter = nil
            return waiter
        }
        waiter?.resume(returning: frame)
    }

    func send(_ text: String) async throws {
        let open = state.withLock { s -> Bool in
            guard !s.closedByClient else { return false }
            s.sent.append(text)
            return true
        }
        if !open { throw URLError(.networkConnectionLost) }
    }

    func receive() async throws -> SocketFrame {
        await withCheckedContinuation { continuation in
            let ready = state.withLock { s -> SocketFrame? in
                if s.closedByClient { return .closed(code: 1006) }
                if !s.queued.isEmpty { return s.queued.removeFirst() }
                s.waiter = continuation
                return nil
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }

    func close() {
        let waiter = state.withLock { s -> CheckedContinuation<SocketFrame, Never>? in
            s.closedByClient = true
            defer { s.waiter = nil }
            return s.waiter
        }
        waiter?.resume(returning: .closed(code: 1006))
    }
}

/// The scripted FlickSync behind `SyncSocketFactory`: every connection
/// attempt and its token are recorded; `script` decides how the next ones end.
final class FakeSyncServer: SyncSocketFactory {
    private struct State {
        /// `nil` accepts the attempt; once used up, every attempt is accepted.
        var script: [ConnectFailure?] = []
        var tokens: [String] = []
        var sockets: [FakeSocket] = []
        var minted = 0
        var tokenError: SyncError?
    }

    private let state = Mutex(State())

    /// The token of every connection attempt, in order.
    var tokens: [String] { state.withLock { $0.tokens } }
    var sockets: [FakeSocket] { state.withLock { $0.sockets } }
    var socket: FakeSocket? { sockets.last }

    func script(_ answers: [ConnectFailure?]) { state.withLock { $0.script += answers } }

    /// What the token provider throws from now on (`nil`: it mints again).
    func refuseTokens(_ error: SyncError?) { state.withLock { $0.tokenError = error } }

    /// A new token each call: `token-1`, `token-2`…
    func mint() throws(SyncError) -> String {
        let result = state.withLock { s -> Result<String, SyncError> in
            if let error = s.tokenError { return .failure(error) }
            s.minted += 1
            return .success("token-\(s.minted)")
        }
        return try result.get()
    }

    func connect(_ url: URL, token: String) async throws(ConnectFailure) -> any SyncSocket {
        let answer = state.withLock { s -> Result<FakeSocket, ConnectFailure> in
            s.tokens.append(token)
            if !s.script.isEmpty, let failure = s.script.removeFirst() { return .failure(failure) }
            let socket = FakeSocket()
            s.sockets.append(socket)
            return .success(socket)
        }
        return try answer.get()
    }
}

/// The player behind the room: it records every call and moves like a player would.
@MainActor final class FakePlayer: PlaybackController {
    var state = LocalPlayback(ready: true, position: 100, paused: false, buffering: false, rate: 1)
    var loadResult: LoadResult = .loaded
    private(set) var log: [String] = []
    private(set) var seeks: [Double] = []

    func calls(_ name: String) -> Int { log.filter { $0 == name }.count }

    func local() -> LocalPlayback { state }
    func play() { log.append("play"); state.paused = false }
    func pause() { log.append("pause"); state.paused = true }
    func seek(_ secs: Double) { log.append("seek"); seeks.append(secs); state.position = secs }
    func setRate(_ rate: Double) { log.append("rate"); state.rate = rate }
    func load(_ media: MediaRef) async -> LoadResult { log.append("load"); return loadResult }
    func unload() { log.append("unload") }
}

// Frames of the scripted server (DESK `tests/session.rs`). Server times are 0:
// without a pong the clock offset is 0 too, so the canonical position of a
// playing room is its position plus the client's own elapsed time.
enum Frames {
    static func roomState(_ state: String, _ position: Double, _ sequence: UInt64, host: String = "alice", media: Bool = true) -> String {
        let mediaJSON = media ? #","media":{"provider":"jellyfin","server_id":"srv","media_id":"m1","media_type":"movie","title":"A Movie"}"# : ""
        return #"""
        {"protocol_version":1,"type":"room_state","payload":{"room":{"room_id":"ROOM1","state":"\#(state)","host_id":"\#(host)","control_mode":"everyone","chat_enabled":true,\#
        "participants":[{"participant_id":"alice","display_name":"Alice","presence":"connected","is_host":true},{"participant_id":"me","display_name":"Me","presence":"connected","is_host":false}]\#(mediaJSON),\#
        "playback":{"state":"\#(state)","position":\#(position),"rate":1.0,"server_time":0,"sequence":\#(sequence)}},"you":"me","server_time":0}}
        """#
    }

    static func playback(_ kind: String, _ state: String, _ position: Double, _ sequence: UInt64) -> String {
        #"{"protocol_version":1,"type":"\#(kind)","payload":{"by":"alice","state":"\#(state)","position":\#(position),"rate":1.0,"server_time":0,"sequence":\#(sequence)}}"#
    }
}
