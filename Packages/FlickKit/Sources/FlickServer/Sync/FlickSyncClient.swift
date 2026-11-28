import Foundation
import Observation
import OSLog

// The FlickSync client: owns the room session (REST + WebSocket +
// reconnection), the canonical `RoomState` and the `SyncEngine`, and drives
// local playback through a `PlaybackController`. Port of
// `DESK/crates/flicksync/src/client.rs`.
//
//   UI ──actions──▶ FlickSyncClient ──▶ session task ──▶ SyncEngine ──▶ PlaybackController
//      ◀──events───        (room state, WebSocket)       (pure maths)      (existing player)
//
// The UI never touches the socket, and the player never knows FlickSync
// exists: the controller is the only seam between them.

/// What `load` found.
public enum LoadResult: Equatable, Sendable {
    case loaded
    /// The media is not on one of the user's own servers.
    case unavailable
    case failed(String)
}

/// The seam to the existing player: there is deliberately no second player here.
@MainActor public protocol PlaybackController: AnyObject {
    /// What the player does right now. `ready` is false when the shared media
    /// is not the one loaded (or still loading).
    func local() -> LocalPlayback
    func play()
    func pause()
    func seek(_ secs: Double)
    /// Effective speed (room rate × correction).
    func setRate(_ rate: Double)
    /// Resolves the shared media on the user's own servers and starts loading it.
    func load(_ media: MediaRef) async -> LoadResult
    func unload()
}

/// What the UI layer receives (the room itself is `FlickSyncClient.room`).
public enum ClientEvent: Equatable, Sendable {
    case notice(UserMessage)
    case mediaUnavailable(title: String?)
    /// The session ended: back to the lobby.
    case left(reason: String?)
}

/// The answer of `flicksync_debug`.
public struct SyncDebugInfo: Codable, Equatable, Sendable {
    public var connection: ConnectionState = .disconnected
    public var roomID = ""
    public var participantID = ""
    public var rttMs: Double?
    public var canonicalPosition: Double?
    public var localPosition: Double?
    public var driftMs: Double = 0
    public var correctionRate: Double = 0
    public var sequence: UInt64 = 0
    public var lastServerEvent = ""

    public init() {}
}

@MainActor @Observable
public final class FlickSyncClient {
    /// The room, while a session is open.
    public private(set) var room: RoomState?
    public var inRoom: Bool { session != nil }

    private var session: Session?
    /// A `createRoom` or `joinRoom` waits on the server: a second one would open a second room.
    @ObservationIgnored private var opening = false
    @ObservationIgnored private let rest: SyncREST
    @ObservationIgnored private let base: URL
    @ObservationIgnored private let token: @Sendable () async throws(SyncError) -> String
    @ObservationIgnored private let sockets: any SyncSocketFactory
    @ObservationIgnored private let controller: any PlaybackController
    @ObservationIgnored private let clock: any Clock<Duration>
    /// Monotonic milliseconds since the client was made (the engine's time base).
    @ObservationIgnored private let nowMs: () -> Double
    @ObservationIgnored private let jitter: @Sendable () -> Double
    @ObservationIgnored private let onEvent: @MainActor (ClientEvent) -> Void
    @ObservationIgnored private var engine: SyncEngine
    @ObservationIgnored private var debugInfo = SyncDebugInfo()
    private static let log = Logger(subsystem: "com.seoloon.flick", category: "flicksync")

    /// `token`: a fresh JWT before every request and (re)connection; it throws
    /// `.notConfigured` when watch together is turned off, which opens no room
    /// and ends an open one.
    public init(
        rest: SyncREST,
        base: URL,
        token: @escaping @Sendable () async throws(SyncError) -> String,
        sockets: any SyncSocketFactory,
        controller: any PlaybackController,
        clock: any Clock<Duration> = ContinuousClock(),
        config: SyncConfig = .init(),
        jitter: @escaping @Sendable () -> Double = { .random(in: 0..<1) },
        onEvent: @escaping @MainActor (ClientEvent) -> Void
    ) {
        self.rest = rest
        self.base = base
        self.token = token
        self.sockets = sockets
        self.controller = controller
        self.clock = clock
        nowMs = Self.stopwatch(clock)
        self.jitter = jitter
        self.onEvent = onEvent
        engine = SyncEngine(config: config)
    }

    private static func stopwatch<C: Clock>(_ clock: C) -> () -> Double where C.Duration == Duration {
        let origin = clock.now
        return { origin.duration(to: clock.now) / .milliseconds(1) }
    }

    public func debug() -> SyncDebugInfo {
        var d = debugInfo
        d.connection = room?.connection ?? .disconnected
        d.roomID = room?.roomID ?? ""
        d.participantID = room?.you ?? ""
        d.rttMs = engine.clock.rttMs
        d.sequence = engine.lastSequence
        return d
    }

    /// Whether the FlickSync service answers (used to show or hide the feature).
    public func available() async -> Bool {
        await rest.health()
    }

    public func createRoom(_ mode: ControlMode) async throws(SyncError) -> RoomState {
        try beginOpening()
        defer { opening = false }
        let jwt = try await token()
        let joined = try await rest.createRoom(token: jwt, controlMode: mode, chat: true)
        Self.log.info("room created")
        // A second tap may have opened a room while this one was being created.
        try ensureIdle()
        return startSession(joined)
    }

    public func joinRoom(_ code: String) async throws(SyncError) -> RoomState {
        try beginOpening()
        defer { opening = false }
        let jwt = try await token()
        let joined = try await rest.joinRoom(token: jwt, code: code)
        Self.log.info("room joined")
        try ensureIdle()
        return startSession(joined)
    }

    /// Host only (UI-level check; the server is the authority).
    public func selectMedia(_ media: MediaRef) throws(SyncError) {
        try media.validate()
        guard state.isHost else { throw .server(code: "NOT_HOST") }
        try requireConnected()
        try sendCommand(.send(.selectMedia(media)))
    }

    // A user action on the player becomes a room command and is *not* applied
    // locally: the canonical broadcast comes back to us too.
    public func userPlay() throws(SyncError) { try userIntent(.play) }
    public func userPause() throws(SyncError) { try userIntent(.pause(position: controller.local().position)) }
    public func userSeek(_ position: Double) throws(SyncError) { try userIntent(.seek(position: max(position, 0))) }
    public func userRate(_ rate: Double) throws(SyncError) { try userIntent(.rate(rate: rate)) }

    /// Re-opens the room's media (after the player was closed) and resynchronizes.
    public func resyncMedia() throws(SyncError) {
        try sendCommand(.reload)
    }

    public func sendChat(_ text: String) throws(SyncError) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        try requireConnected()
        // 500 characters as the desktop counts them (Unicode scalars).
        try sendCommand(.send(.chat(text: String(String.UnicodeScalarView(text.unicodeScalars.prefix(500))))))
    }

    public func updateRoom(controlMode: ControlMode?, chatEnabled: Bool?) throws(SyncError) {
        guard state.isHost else { throw .server(code: "NOT_HOST") }
        try requireConnected()
        try sendCommand(.send(.updateRoom(controlMode: controlMode, chatEnabled: chatEnabled)))
    }

    public func closeRoom() throws(SyncError) {
        guard state.isHost else { throw .server(code: "NOT_HOST") }
        try sendCommand(.send(.closeRoom))
    }

    /// Leaves for good. Navigating away from the room screen must *not* call this.
    public func leave() async {
        guard let s = session else { return }
        s.mailbox.yield(.leave)
        // Give the session a moment to say goodbye, then make sure it is gone.
        let deadline = Task { [clock] in
            do { try await clock.sleep(for: .seconds(2)) } catch { return }
            s.task?.cancel()
            s.socket?.close()
        }
        _ = await s.task?.value
        deadline.cancel()
        finish(s, nil)
    }

    // MARK: - Commands

    /// The room as the checks see it: an empty one without a session.
    private var state: RoomState { room ?? RoomState() }

    private func ensureIdle() throws(SyncError) {
        if session != nil { throw .server(code: "ALREADY_IN_ROOM") }
    }

    /// No room and no other room on its way, before any REST call.
    private func beginOpening() throws(SyncError) {
        try ensureIdle()
        if opening { throw .server(code: "ALREADY_IN_ROOM") }
        opening = true
    }

    private func requireConnected() throws(SyncError) {
        guard state.connection == .connected else { throw .network("not connected") }
    }

    private func userIntent(_ intent: LocalIntent) throws(SyncError) {
        guard state.canControlPlayback else { throw .server(code: "CONTROL_DENIED") }
        try requireConnected()
        if let message = engine.outbound(origin: .user, intent: intent) { try sendCommand(.send(message)) }
    }

    private func sendCommand(_ input: Input) throws(SyncError) {
        guard let session else { throw .noRoom }
        if case .terminated = session.mailbox.yield(input) { throw .noRoom }
    }

    private func startSession(_ joined: JoinedRoom) -> RoomState {
        var fresh = RoomState(roomID: joined.roomID, shareCode: joined.shareCode, you: joined.participantID)
        fresh.connection = .connecting
        room = fresh
        engine.reset()
        debugInfo = SyncDebugInfo()
        let s = Session(joined)
        session = s
        // The task holds self until it ends; `finish` always runs and drops the session, breaking the cycle.
        s.task = Task {
            let reason = await run(s)
            finish(s, reason)
        }
        return fresh
    }

    private func notice(_ message: UserMessage) {
        onEvent(.notice(message))
    }

    private func setConnection(_ c: ConnectionState) {
        if room != nil, room?.connection != c { room?.connection = c }
    }

    /// Clears everything room-specific and tells the UI to go back to the lobby.
    private func finish(_ s: Session, _ reason: String?) {
        guard session === s else { return }
        session = nil
        s.mailbox.finish()
        engine.reset()
        room = nil
        debugInfo = SyncDebugInfo()
        // Whatever speed the room imposed, hand the player back at normal speed.
        controller.setRate(1)
        onEvent(.left(reason: reason))
    }

    // MARK: - Session

    /// Everything the session task waits on, in arrival order (the desktop's `select!`).
    private enum Input: Sendable {
        /// `epoch` tells a frame or tick of the current socket from an earlier one's.
        case frame(SocketFrame, epoch: Int)
        case tick(epoch: Int)
        /// The end of a back-off wait.
        case wake(epoch: Int)
        case send(ClientMessage)
        /// Load the room's media again (the user closed the player).
        case reload
        case leave
        case loaded(generation: UInt64, LoadResult)
    }

    private enum Ended {
        case left, closed(String?), replaced, refused, dropped
    }

    /// One room session: its task, its mailbox and what it knows of the media.
    @MainActor private final class Session {
        let joined: JoinedRoom
        let stream: AsyncStream<Input>
        let mailbox: AsyncStream<Input>.Continuation
        var task: Task<Void, Never>?
        var socket: (any SyncSocket)?
        var epoch = 0
        var media: MediaRef?
        var loaded = false
        var generation: UInt64 = 0
        var nextPingAt: Double = 0
        var pingsSent = 0
        var nextReportAt: Double = 0
        /// What came while disconnected and still matters (finished loads, a reload,
        /// non-playback sends): applied once connected again.
        var deferred: [Input] = []

        init(_ joined: JoinedRoom) {
            self.joined = joined
            (stream, mailbox) = AsyncStream.makeStream(of: Input.self)
        }
    }

    /// The whole session; returns the reason it ended for (`left`).
    private func run(_ s: Session) async -> String? {
        var inbox = s.stream.makeAsyncIterator()
        let url: URL
        do throws(SyncError) {
            url = try SyncConnection.wsURL(base: base, wsPath: s.joined.wsPath)
        } catch {
            Self.log.warning("refused the room's websocket path (\(String(describing: error), privacy: .public))")
            setConnection(.error)
            notice(.generic)
            return nil
        }
        var attempt = 0
        var downSince = nowMs()
        var refreshedAfter401 = false
        var first = true
        while true {
            setConnection(first ? .connecting : .reconnecting)
            let outcome: Result<any SyncSocket, ConnectFailure>
            do throws(SyncError) {
                // A fresh token before every (re)connection: they are short-lived.
                let jwt = try await token()
                outcome = await connect(url, jwt)
            } catch {
                if error == .notConfigured {
                    notice(.notConfigured)
                    return "not_configured"
                }
                outcome = .failure(error == .unauthenticated ? .unauthenticated : .retry(String(describing: error)))
            }
            switch outcome {
            case let .success(socket):
                attempt = 0
                refreshedAfter401 = false
                first = false
                setConnection(.connected)
                Self.log.info("connected")
                switch await runSocket(socket, s, &inbox) {
                case .left: return nil
                case let .closed(reason): return reason
                case .replaced:
                    notice(.generic)
                    return "replaced"
                case .refused:
                    setConnection(.error)
                    return "refused"
                case .dropped:
                    Self.log.info("connection lost")
                    downSince = nowMs()
                    // At once, not after the wait: commands are refused while they could not be sent.
                    setConnection(.reconnecting)
                }
            case .failure(.unauthenticated) where !refreshedAfter401:
                refreshedAfter401 = true
                continue
            case .failure(.unauthenticated):
                setConnection(.authenticationFailed)
                notice(.sessionExpired)
                return "authentication_failed"
            case .failure(.roomGone):
                notice(.roomNotFound)
                return "not_found"
            case let .failure(.retry(why)):
                Self.log.debug("connect failed (attempt \(attempt)): \(why, privacy: .public)")
                if first && attempt >= 2 {
                    setConnection(.unavailable)
                    notice(.unavailable)
                    return "unavailable"
                }
            }
            if nowMs() - downSince > SyncConnection.giveUpAfter / .milliseconds(1) {
                setConnection(.unavailable)
                notice(.unavailable)
                return "unavailable"
            }
            let wait = SyncConnection.backoffDelay(attempt: attempt, jitter: jitter())
            attempt += 1
            if await waitOut(wait, s, &inbox) { return nil }
        }
    }

    private func connect(_ url: URL, _ jwt: String) async -> Result<any SyncSocket, ConnectFailure> {
        do throws(ConnectFailure) {
            return .success(try await sockets.connect(url, token: jwt))
        } catch {
            return .failure(error)
        }
    }

    /// The back-off wait. A command during it is only honoured if it is a
    /// leave (true); a finished load, a reload and a send that does not go
    /// stale (`keptForLater`) wait for the next socket.
    private func waitOut(_ delay: Duration, _ s: Session, _ inbox: inout AsyncStream<Input>.Iterator) async -> Bool {
        s.epoch += 1
        let (epoch, mailbox, clock) = (s.epoch, s.mailbox, self.clock)
        let timer = Task {
            do { try await clock.sleep(for: delay) } catch { return }
            mailbox.yield(.wake(epoch: epoch))
        }
        defer { timer.cancel() }
        while true {
            let input = await inbox.next(isolation: #isolation) ?? .leave
            switch input {
            case let .wake(e) where e == epoch: return false
            case .leave: return true
            case .loaded: s.deferred.append(input)
            // One reload is enough.
            case .reload where !s.deferred.contains(where: { if case .reload = $0 { true } else { false } }):
                s.deferred.append(input)
            case let .send(message) where Self.keptForLater(message): s.deferred.append(input)
            default: break
            }
        }
    }

    private func runSocket(_ socket: any SyncSocket, _ s: Session, _ inbox: inout AsyncStream<Input>.Iterator) async -> Ended {
        s.epoch += 1
        s.socket = socket
        let (epoch, mailbox, clock) = (s.epoch, s.mailbox, self.clock)
        let tick = Duration.milliseconds(engine.config.tickMs)
        let reader = Task {
            while true {
                let frame: SocketFrame
                do { frame = try await socket.receive() } catch { frame = .closed(code: 1006) }
                mailbox.yield(.frame(frame, epoch: epoch))
                if case .closed = frame { return }
            }
        }
        // Ticks right away, then every `tickMs`.
        let ticker = Task {
            while !Task.isCancelled {
                mailbox.yield(.tick(epoch: epoch))
                do { try await clock.sleep(for: tick) } catch { return }
            }
        }
        defer {
            reader.cancel()
            ticker.cancel()
            socket.close()
            s.socket = nil
        }
        let now = nowMs()
        s.nextPingAt = now
        s.pingsSent = 0
        s.nextReportAt = now + engine.config.reportIntervalMs
        let deferred = s.deferred
        s.deferred = []
        for input in deferred {
            switch input {
            case let .loaded(generation, result): onLoaded(generation, result, s)
            case .reload: if let media = s.media { beginLoad(media, s) }
            case let .send(message): if !(await send(socket, message)) { return .dropped }
            default: break
            }
        }
        while true {
            switch await inbox.next(isolation: #isolation) ?? .leave {
            case let .frame(frame, e) where e == epoch:
                switch frame {
                case let .text(text):
                    if let ended = await onText(text, s, socket) { return ended }
                case let .closed(code):
                    switch code {
                    case 4001: return .replaced
                    case 4002: return .closed("removed")
                    case 4003: return .closed(room?.closedReason ?? "closed")
                    case 1008: return .refused
                    default: return .dropped
                    }
                }
            case let .tick(e) where e == epoch:
                if !(await onTick(socket, s)) { return .dropped }
            case let .send(message):
                if !(await send(socket, message)) { return .dropped }
            case .reload:
                if let media = s.media { beginLoad(media, s) }
            case .leave:
                _ = await send(socket, .leave)
                return .left
            case let .loaded(generation, result):
                onLoaded(generation, result, s)
            default:
                break // A frame or tick of an earlier socket, a late wake.
            }
        }
    }

    /// A send worth making after a reconnect. Playback intents and reports are not:
    /// they carry a position and a sequence the room's fresh state supersedes.
    private static func keptForLater(_ message: ClientMessage) -> Bool {
        switch message {
        case .chat, .selectMedia, .updateRoom, .closeRoom: true
        case .ping, .play, .pause, .seek, .rate, .syncRequest, .syncReport, .leave: false
        }
    }

    private func send(_ socket: any SyncSocket, _ message: ClientMessage) async -> Bool {
        do {
            try await socket.send(message.json)
            return true
        } catch {
            return false
        }
    }

    private func onTick(_ socket: any SyncSocket, _ s: Session) async -> Bool {
        let now = nowMs()
        if now >= s.nextPingAt {
            guard await send(socket, .ping(clientTime: now, rttMs: engine.clock.rttMs)) else { return false }
            s.pingsSent += 1
            // A burst at the start to find a good sample, then every 30 s.
            s.nextPingAt = now + (s.pingsSent < 4 ? 1000 : 30_000)
        }
        drive(s)
        if now >= s.nextReportAt {
            s.nextReportAt = now + engine.config.reportIntervalMs
            if let report = engine.report(local(s)), !(await send(socket, report)) { return false }
        }
        return true
    }

    private func onText(_ text: String, _ s: Session, _ socket: any SyncSocket) async -> Ended? {
        let message: ServerMessage
        do throws(SyncError) {
            message = try SyncProtocol.parse(text)
        } catch {
            if error == .incompatibleVersion {
                notice(.incompatibleVersion)
                return .refused
            }
            // Malformed data never ends the connection, and its content is not logged.
            Self.log.warning("dropped a malformed message")
            return nil
        }
        debugInfo.lastServerEvent = Self.eventName(message)
        switch message {
        case let .pong(clientTime, serverTime):
            engine.clock.record(sentAt: clientTime, receivedAt: nowMs(), serverTime: serverTime)
            drive(s)
            return nil
        case let .error(code, _):
            Self.log.info("server refused a request: \(code, privacy: .public)")
            notice(UserMessage.forServerCode(code))
            if ["CONTROL_DENIED", "INVALID_SEQUENCE", "NO_MEDIA"].contains(code) {
                // Our idea of the room is off: ask for the canonical state.
                _ = await send(socket, .syncRequest)
            }
            return nil
        case .unknown:
            return nil
        default:
            break
        }
        if let ended = apply(message, s) { return ended }
        drive(s)
        return nil
    }

    /// Reduces a message into room state and sync engine; starts media loads.
    private func apply(_ message: ServerMessage, _ s: Session) -> Ended? {
        switch message {
        case let .roomState(view, _, _):
            _ = room?.apply(message)
            let applied = engine.applySnapshot(view.playback, heartbeat: false)
            // Joining or reconnecting: always land on the current canonical position.
            engine.resyncNow()
            if case .stale = applied, let kept = engine.snapshot {
                Self.log.debug("room_state older than what we applied")
                room?.setPlayback(kept)
            }
            switch view.media {
            case let media? where s.media != media || !s.loaded:
                beginLoad(media, s)
            case nil where s.media != nil:
                s.media = nil
                s.loaded = false
                controller.unload()
            default:
                break
            }
        case let .mediaSelected(media, playback, _):
            _ = room?.apply(message)
            if case .accepted = engine.applySnapshot(playback, heartbeat: false) { room?.setPlayback(playback) }
            beginLoad(media, s)
        case let .playback(_, _, snapshot):
            acceptSnapshot(snapshot, heartbeat: false)
        case let .syncState(snapshot):
            acceptSnapshot(snapshot, heartbeat: true)
        case let .syncCorrection(correction):
            if case .accepted = engine.applyCorrection(correction, now: nowMs()), case let .seek(position, _) = correction {
                controller.seek(position)
            }
        case let .roomClosed(reason):
            _ = room?.apply(message)
            notice(.roomClosed)
            return .closed(reason)
        case .roomUpdated:
            if case let .host(became, lost)? = room?.apply(message) {
                Self.log.info("host changed (became host: \(became), lost host: \(lost))")
            }
        default:
            _ = room?.apply(message)
        }
        return nil
    }

    private func acceptSnapshot(_ snapshot: PlaybackSnapshot, heartbeat: Bool) {
        switch engine.applySnapshot(snapshot, heartbeat: heartbeat) {
        case .accepted: room?.setPlayback(snapshot)
        case .stale: Self.log.debug("ignored a stale playback state")
        }
    }

    private func beginLoad(_ media: MediaRef, _ s: Session) {
        s.loaded = false
        s.generation += 1
        engine.mediaChanged()
        engine.setDuration(media.durationSecs)
        s.media = media
        let (controller, mailbox, generation) = (self.controller, s.mailbox, s.generation)
        Task { @MainActor in
            let result = await controller.load(media)
            mailbox.yield(.loaded(generation: generation, result))
        }
    }

    private func onLoaded(_ generation: UInt64, _ result: LoadResult, _ s: Session) {
        // The host moved on to something else while this was loading.
        guard generation == s.generation else { return }
        switch result {
        case .loaded:
            s.loaded = true
            engine.resyncNow()
            drive(s)
        case .unavailable:
            // Stay in the room: the others carry on and chat still works.
            onEvent(.mediaUnavailable(title: s.media?.title))
        case let .failed(why):
            Self.log.warning("could not load the shared media: \(why, privacy: .private)")
            notice(.generic)
        }
    }

    private func local(_ s: Session) -> LocalPlayback {
        var l = controller.local()
        l.ready = l.ready && s.loaded
        return l
    }

    /// One synchronization step: evaluate against the local player and apply.
    /// These changes are remote or internal by construction: they never
    /// become room commands (see `SyncEngine.outbound`).
    private func drive(_ s: Session) {
        let now = nowMs()
        let current = local(s)
        let ev = engine.evaluate(current, now: now)
        for action in ev.actions {
            switch action {
            case let .seek(position): controller.seek(position)
            case let .setRate(rate): controller.setRate(rate)
            case .play: controller.play()
            case .pause: controller.pause()
            }
        }
        debugInfo.canonicalPosition = engine.snapshot == nil ? nil : ev.canonicalPosition
        debugInfo.localPosition = current.ready ? current.position : nil
        debugInfo.driftMs = ev.driftMs
        debugInfo.correctionRate = ev.multiplier
    }

    private static func eventName(_ m: ServerMessage) -> String {
        switch m {
        case .roomState: "room_state"
        case .participantJoined: "participant_joined"
        case .participantLeft: "participant_left"
        case .presenceChanged: "presence_changed"
        case .mediaSelected: "media_selected"
        case .playback: "playback"
        case .syncState: "sync_state"
        case .syncCorrection: "sync_correction"
        case .roomUpdated: "room_updated"
        case .roomClosed: "room_closed"
        case .chat: "chat_message"
        case .chatHistory: "chat_history"
        case .pong: "pong"
        case .error: "error"
        case let .unknown(kind): kind
        }
    }
}
