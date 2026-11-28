import Foundation
import Synchronization
import FlickNet

/// The real WebSocket (D-C5-8): `URLSessionWebSocketTask` with the Bearer
/// token on the upgrade request. Port of `connect` in
/// `DESK/crates/flicksync/src/connection.rs`: 10 s for the handshake, then
/// 401/403 → `unauthenticated`, 404/410 → `roomGone`, anything else → `retry`
/// (never with the URL: it holds the room id). WebSocket pings are left to `URLSession`.
public struct WebSocketConnection: SyncSocketFactory {
    static let handshakeTimeout: Duration = .seconds(10)

    private let session: URLSession
    /// "Accept self-signed certificates", read at each connection.
    private let trust: TrustPolicy

    public init(session: URLSession = .shared, trust: TrustPolicy = TrustPolicy()) {
        self.session = session
        self.trust = trust
    }

    public func connect(_ url: URL, token: String) async throws(ConnectFailure) -> any SyncSocket {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let task = session.webSocketTask(with: request)
        let watcher = SocketWatcher(trust: trust)
        task.delegate = watcher
        // nil: no answer in time (or the attempt was cancelled).
        let opened: Bool? = await withTaskGroup(of: Bool?.self) { group in
            group.addTask { await watcher.open(task) }
            group.addTask {
                try? await Task.sleep(for: Self.handshakeTimeout)
                return nil
            }
            let first = await group.next() ?? nil
            // Ends the handshake still waiting, so the group can finish.
            if first == nil { task.cancel() }
            group.cancelAll()
            return first
        }
        guard opened == true else {
            switch (task.response as? HTTPURLResponse)?.statusCode {
            case 401?, 403?: throw .unauthenticated
            case 404?, 410?: throw .roomGone
            case let status?: throw .retry("handshake refused (\(status))")
            case nil: throw .retry(opened == nil ? "connection timed out" : watcher.failure)
            }
        }
        return WebSocketSocket(task: task, watcher: watcher)
    }
}

/// An open `URLSessionWebSocketTask`.
// URLSessionTask is thread-safe; the watcher is Sendable.
final class WebSocketSocket: SyncSocket, @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    private let watcher: SocketWatcher

    init(task: URLSessionWebSocketTask, watcher: SocketWatcher) {
        self.task = task
        self.watcher = watcher
    }

    func send(_ text: String) async throws {
        try await task.send(.string(text))
    }

    func receive() async throws -> SocketFrame {
        while true {
            let message: URLSessionWebSocketTask.Message
            do {
                message = try await task.receive()
            } catch {
                // `receive` can fail before the close code is known: a 4001 read
                // as 1006 would reconnect and steal the seat back, forever.
                await watcher.completion(within: .seconds(1))
                return .closed(code: closeCode)
            }
            switch message {
            case let .string(text): return .text(text)
            default: continue // Binary frames are not part of the protocol.
            }
        }
    }

    func close() {
        task.cancel(with: .normalClosure, reason: nil)
    }

    /// The code the server closed with, 1006 when none was received.
    private var closeCode: Int {
        if let code = watcher.closeCode { return code }
        return task.closeCode == .invalid ? 1006 : task.closeCode.rawValue
    }
}

/// The task's delegate: when the handshake ends, and the close code. Its
/// callbacks come on URLSession's queue, never the main actor.
final class SocketWatcher: NSObject, URLSessionWebSocketDelegate, Sendable {
    private struct State {
        var opened: Bool?
        var waiter: CheckedContinuation<Bool, Never>?
        var failureCode: Int?
        var closeCode: Int?
        /// URLSession's last callback came: the close code is final.
        var completed = false
        var completionWaiter: CheckedContinuation<Void, Never>?
    }

    private let state = Mutex(State())
    private let trust: TrustPolicy

    init(trust: TrustPolicy = TrustPolicy()) {
        self.trust = trust
    }

    /// The upgrade request's server certificate: checked by the system
    /// unless the person accepts self-signed ones (the shared session has
    /// no delegate, so the task's answers this challenge).
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        trust.answer(challenge) ?? (.performDefaultHandling, nil)
    }

    var closeCode: Int? { state.withLock { $0.closeCode } }

    /// What went wrong, as a kind only (the error text can carry the URL).
    var failure: String { state.withLock { $0.failureCode }.map { "URLError \($0)" } ?? "connection failed" }

    /// Starts the task; true once the server accepted the upgrade.
    func open(_ task: URLSessionWebSocketTask) async -> Bool {
        await withCheckedContinuation { continuation in
            let done = state.withLock { s -> Bool? in
                if let opened = s.opened { return opened }
                s.waiter = continuation
                return nil
            }
            if let done { continuation.resume(returning: done) } else { task.resume() }
        }
    }

    /// Waits, at most `limit`, for the task's last callback.
    func completion(within limit: Duration) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.completed() }
            group.addTask { try? await Task.sleep(for: limit) }
            await group.next()
            group.cancelAll()
        }
    }

    private func completed() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let done = state.withLock { s -> Bool in
                    if s.completed || Task.isCancelled { return true }
                    s.completionWaiter = continuation
                    return false
                }
                if done { continuation.resume() }
            }
        } onCancel: {
            releaseCompletion()
        }
    }

    private func releaseCompletion() {
        let waiter = state.withLock { s -> CheckedContinuation<Void, Never>? in
            defer { s.completionWaiter = nil }
            return s.completionWaiter
        }
        waiter?.resume()
    }

    private func settle(_ opened: Bool) {
        let waiter = state.withLock { s -> CheckedContinuation<Bool, Never>? in
            guard s.opened == nil else { return nil }
            s.opened = opened
            defer { s.waiter = nil }
            return s.waiter
        }
        waiter?.resume(returning: opened)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol _: String?) {
        settle(true)
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        state.withLock { $0.closeCode = closeCode.rawValue }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        state.withLock { s in
            s.failureCode = (error as? URLError)?.code.rawValue
            s.completed = true
        }
        settle(false)
        releaseCompletion()
    }
}
