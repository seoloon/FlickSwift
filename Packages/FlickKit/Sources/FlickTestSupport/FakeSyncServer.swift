import Foundation
import Synchronization
import FlickServer

/// One WebSocket of the scripted FlickSync: the test pushes frames and closes
/// it; it records what the client sent. Port of `serve` in DESK `tests/session.rs`.
public final class FakeSocket: SyncSocket {
    public init() {}

    private struct State {
        var queued: [SocketFrame] = []
        var waiter: CheckedContinuation<SocketFrame, Never>?
        var sent: [String] = []
        var closedByClient = false
    }

    private let state = Mutex(State())

    /// What the client sent, pings left out (as the desktop's test server does).
    public var received: [String] { state.withLock { $0.sent }.filter { !$0.contains(#""type":"ping""#) } }
    public var pings: Int { state.withLock { $0.sent }.filter { $0.contains(#""type":"ping""#) }.count }
    public var closedByClient: Bool { state.withLock { $0.closedByClient } }

    public func push(_ text: String) { deliver(.text(text)) }

    /// The server ends the connection (1006: no close frame).
    public func drop(code: Int = 1006) { deliver(.closed(code: code)) }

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

    public func send(_ text: String) async throws {
        let open = state.withLock { s -> Bool in
            guard !s.closedByClient else { return false }
            s.sent.append(text)
            return true
        }
        if !open { throw URLError(.networkConnectionLost) }
    }

    public func receive() async throws -> SocketFrame {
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

    public func close() {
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
public final class FakeSyncServer: SyncSocketFactory {
    public init() {}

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
    public var tokens: [String] { state.withLock { $0.tokens } }
    public var sockets: [FakeSocket] { state.withLock { $0.sockets } }
    public var socket: FakeSocket? { sockets.last }

    public func script(_ answers: [ConnectFailure?]) { state.withLock { $0.script += answers } }

    /// What the token provider throws from now on (`nil`: it mints again).
    public func refuseTokens(_ error: SyncError?) { state.withLock { $0.tokenError = error } }

    /// A new token each call: `token-1`, `token-2`…
    public func mint() throws(SyncError) -> String {
        let result = state.withLock { s -> Result<String, SyncError> in
            if let error = s.tokenError { return .failure(error) }
            s.minted += 1
            return .success("token-\(s.minted)")
        }
        return try result.get()
    }

    public func connect(_ url: URL, token: String) async throws(ConnectFailure) -> any SyncSocket {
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
