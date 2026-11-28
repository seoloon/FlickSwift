import Foundation

// The seam between the room session and the WebSocket: `WebSocketConnection`
// in the app, a scripted fake in the tests. Port of the socket part of
// `DESK/crates/flicksync/src/connection.rs`.

/// What a socket hands the session.
public enum SocketFrame: Equatable, Sendable {
    case text(String)
    /// The connection ended; 1006 when no close code was received.
    case closed(code: Int)
}

/// One open WebSocket. Binary frames are not part of the protocol and never
/// reach the session; WebSocket-level pings stay with the transport.
public protocol SyncSocket: Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> SocketFrame
    func close()
}

/// Why a WebSocket attempt failed, in the terms the session cares about.
public enum ConnectFailure: Error, Equatable, Sendable {
    /// 401/403: ask for a fresh token once, then give up.
    case unauthenticated
    /// 404/410: the room is gone.
    case roomGone
    /// Anything else (network, 5xx, TLS, timeout): retry with back-off. Never carries the URL.
    case retry(String)
}

public protocol SyncSocketFactory: Sendable {
    /// Opens `url` with `Authorization: Bearer <token>`.
    func connect(_ url: URL, token: String) async throws(ConnectFailure) -> any SyncSocket
}
