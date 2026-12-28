import Foundation
import Observation
import FlickCore
import FlickNet
import FlickCatalog
import FlickPlayer
import FlickServer

/// Whether to offer watch together at all (`flicksync_status`).
struct WatchStatus: Equatable, Sendable {
    /// Something is configured and reachable: rooms may be offered.
    var available = false
    var configured = false
    var inRoom = false
    var message: UserMessage?
}

/// What a `play` does while a room may be open (`PlayRoute` of the desktop).
enum PlayRoute: Equatable, Sendable {
    case normal
    /// The host plays the title and tells the room.
    case host
    /// The room asked for this title: playing it answers the room's load.
    case joiner
}

/// Watch together in the app: the room client built from the settings and
/// the Flick Server link, `play` routed and the player's controls turned
/// into room commands while a room is open, and what the screens read.
/// Port of `Hub` in `DESK/app/src/flicksync.rs`, of the `flicksync_*`
/// commands (`DESK/app/src/commands/flicksync.rs`) and of the store of
/// `DESK/ui/src/features/watch/store.ts` (`unread`, `status`).
@MainActor @Observable
public final class WatchHub {
    private(set) var status = WatchStatus()
    /// The status was read at least once: the Watch screen waits for it instead of showing "not set up".
    private(set) var statusLoaded = false
    /// The room, while one is open.
    var room: RoomState? {
        #if DEBUG
        // The demo room reaches the player too (its room buttons and panel).
        if WatchDemo.isOn { return Self.demoRoom }
        #endif
        return client?.room
    }
    #if DEBUG
    private static let demoRoom = WatchDemo.room
    #endif
    /// Whether a room is open, set only when that flips (`roomChanged`): what
    /// the navigation reads, so the room's every update does not redraw it.
    private(set) var roomOpen = false
    /// Chat messages received while the chat was not in view.
    private(set) var unread = 0
    var chatOpen = false {
        didSet { if chatOpen { unread = 0 } }
    }
    /// The title a window must open the player on for the room (`openPlayer`):
    /// the active window takes it (`takeOpenRequest`).
    private(set) var openRequest: ItemRef?
    /// The room client, built for the configuration of `fingerprint`.
    private(set) var client: FlickSyncClient?
    /// What the room says (notices, a title not found, the end of a session).
    @ObservationIgnored var onEvent: @MainActor (ClientEvent) -> Void = { _ in }

    @ObservationIgnored let playback: RoomPlayback
    @ObservationIgnored private var fingerprint = ""
    @ObservationIgnored private var lastRoom: RoomState?
    @ObservationIgnored private var following: Task<Void, Never>?
    /// The app owns this hub.
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private let sockets: any SyncSocketFactory
    @ObservationIgnored private let clock: any Clock<Duration>

    /// `sockets` and `clock`: the real WebSocket and time, or a scripted
    /// server and a manual clock (tests).
    init(app: AppModel, sockets: (any SyncSocketFactory)? = nil, clock: any Clock<Duration> = ContinuousClock()) {
        self.app = app
        self.sockets = sockets ?? WebSocketConnection(trust: app.serverTrust)
        self.clock = clock
        playback = RoomPlayback(app: app, clock: clock)
        playback.onOpenRequest = { [weak self] item in self?.openRequest = item }
    }

    var inRoom: Bool { client?.inRoom == true }
    /// The client when a room is open.
    private var roomClient: FlickSyncClient? { inRoom ? client : nil }

    /// The room's title as one of the person's items, once resolved (`flicksync_current_item`).
    var currentItem: ItemRef? { playback.current }

    /// `flicksync_debug`.
    func debug() -> SyncDebugInfo? { roomClient?.debug() }

    /// The active window opens the player on the room's title: once.
    func takeOpenRequest() -> ItemRef? {
        defer { openRequest = nil }
        return openRequest
    }

    // MARK: Client

    /// The client for the settings now, rebuilt when they changed and no room is open.
    private func makeClient() throws(FlickError) -> FlickSyncClient {
        guard let app, app.settings.flickSync.enabled, let invitation = app.server.invitation else { throw UserMessage.notConfigured.flickError }
        let who = app.watchIdentity
        let key = "invite|\(invitation.address)|\(invitation.tls)|\(invitation.key.kid)|\(who.displayName)"
        if let client, key == fingerprint || client.inRoom { return client }
        let made = FlickSyncClient(
            rest: SyncREST(http: app.http, base: invitation.baseURL),
            base: invitation.baseURL,
            token: Self.tokens(self),
            sockets: sockets,
            controller: playback,
            clock: clock,
            onEvent: { [weak self] event in self?.handle(event) }
        )
        fingerprint = key
        client = made
        follow(made)
        return made
    }

    /// A fresh token before every request and connection, or `.notConfigured`
    /// once watch together is off or the link gone: that opens no room and
    /// ends an open one (`left("not_configured")`).
    private nonisolated static func tokens(_ hub: WatchHub) -> @Sendable () async throws(SyncError) -> String {
        { [weak hub] () async throws(SyncError) -> String in
            guard let token = await hub?.mintToken() else { throw .notConfigured }
            return token
        }
    }

    private func mintToken() -> String? {
        guard let app, app.settings.flickSync.enabled else { return nil }
        return app.server.token()
    }

    private func handle(_ event: ClientEvent) {
        if case .left = event { playback.reset() }
        onEvent(event)
    }

    /// Follows the client's room for `unread`.
    private func follow(_ client: FlickSyncClient) {
        following?.cancel()
        following = Task { [weak self] in
            for await next in Observations({ @MainActor in client.room }) {
                guard let self, !Task.isCancelled else { return }
                self.roomChanged(next)
            }
        }
    }

    /// `setRoom` of `store.ts`: `unread` grows by the messages new in the same
    /// room while the chat is closed; 0 with the chat open or no room.
    func roomChanged(_ room: RoomState?) {
        let grew = if let room, let lastRoom, room.roomID == lastRoom.roomID { max(0, room.chat.count - lastRoom.chat.count) } else { 0 }
        lastRoom = room
        unread = room == nil || chatOpen ? 0 : unread + grew
        if roomOpen != (room != nil) { roomOpen = room != nil }
    }

    // MARK: Commands (`flicksync_*`)

    /// Whether to offer rooms: configured and reachable. Configured but not
    /// answering is "unreachable", never "not set up".
    func refreshStatus() async {
        defer { statusLoaded = true }
        let inRoom = self.inRoom
        do throws(FlickError) {
            let client = try makeClient()
            var available = inRoom
            if !available { available = await client.available() }
            status = WatchStatus(available: available, configured: true, inRoom: inRoom, message: available ? nil : .unavailable)
        } catch {
            let configured = app.map { $0.settings.flickSync.enabled && $0.server.invitation != nil } ?? false
            status = WatchStatus(available: false, configured: configured, inRoom: inRoom, message: configured ? .unavailable : nil)
        }
    }

    func create(hostOnly: Bool) async throws(FlickError) {
        let client = try makeClient()
        do throws(SyncError) {
            _ = try await client.createRoom(hostOnly ? .hostOnly : .everyone)
        } catch {
            throw error.flickError
        }
    }

    func join(_ code: String) async throws(FlickError) {
        let client = try makeClient()
        do throws(SyncError) {
            _ = try await client.joinRoom(code)
        } catch {
            throw error.flickError
        }
    }

    /// Leaves for good. Leaving the Watch Together screen does not call this.
    func leave() async {
        await roomClient?.leave()
    }

    /// Host: the title the room watches, without opening the player first.
    func selectMedia(_ item: ItemRef) async throws(FlickError) {
        let client = try inRoomClient()
        // A download is on this device only: the others cannot play it (and it has no server here).
        guard !item.isLocal else { throw UserMessage.mediaUnavailable.flickError }
        guard let app else { throw UserMessage.generic.flickError }
        guard let server = app.servers.first(where: { $0.server.id == item.server })?.server else {
            throw .notFound(FlickCode.dlServerGone.tag("The server of this title is no longer in Flick. Add it again in Settings › Servers."))
        }
        let catalog = app.catalog
        let found: MediaItem
        do { found = try await catalog.item(item) } catch { throw (error as? FlickError) ?? HTTPClient.map(error) }
        let media = try MediaResolver.mediaRef(for: found, server: server)
        try command { () throws(SyncError) -> Void in try client.selectMedia(media) }
    }

    func chat(_ text: String) throws(FlickError) {
        let client = try inRoomClient()
        try command { () throws(SyncError) -> Void in try client.sendChat(text) }
    }

    func updateRoom(hostOnly: Bool?, chatEnabled: Bool?) throws(FlickError) {
        let client = try inRoomClient()
        try command { () throws(SyncError) -> Void in try client.updateRoom(controlMode: hostOnly.map { $0 ? ControlMode.hostOnly : .everyone }, chatEnabled: chatEnabled) }
    }

    func closeRoom() throws(FlickError) {
        let client = try inRoomClient()
        try command { () throws(SyncError) -> Void in try client.closeRoom() }
    }

    /// The player was closed: open the room's title again and catch up (#21).
    func resyncMedia() throws(FlickError) {
        let client = try inRoomClient()
        try command { () throws(SyncError) -> Void in try client.resyncMedia() }
    }

    private func inRoomClient() throws(FlickError) -> FlickSyncClient {
        guard let roomClient else { throw .invalid(FlickCode.syncNoRoom.tag("You are not in a watch room. Join or create one first.")) }
        return roomClient
    }

    private func command(_ body: () throws(SyncError) -> Void) throws(FlickError) {
        do throws(SyncError) {
            try body()
        } catch {
            throw error.flickError
        }
    }

    // MARK: The player

    /// How `play` goes on for `item`: a guest's play of the title the room
    /// waits for answers it; a guest's play of anything else is refused
    /// (#18); the host's play announces the title, then plays it.
    func routePlay(_ item: ItemRef) async throws(FlickError) -> PlayRoute {
        guard let client = roomClient else { return .normal }
        if playback.takeGate(item) { return .joiner }
        guard client.room?.isHost == true else { throw UserMessage.onlyHostCanChooseMedia.flickError }
        playback.hostStarted = item
        do throws(FlickError) {
            try await selectMedia(item)
        } catch {
            playback.hostStarted = nil
            throw error
        }
        return .host
    }

    /// A joiner's play of `item` is over: it answers the room's load, and a
    /// failure is a notice in the room (`PendingLoad::finish`).
    func roomPlayDone(_ item: ItemRef, failure: (any Error)?) {
        playback.playDone(item, failure: failure.map { ($0 as? FlickError)?.message ?? String(describing: $0) })
    }

    /// The host's play of `item` is over (started or failed).
    func hostPlayDone(_ item: ItemRef) {
        if playback.hostStarted == item { playback.hostStarted = nil }
    }

    /// The system paused the room's title (the PiP window's button,
    /// headphones unplugged, an audio interruption): the person's own pause,
    /// for the whole room, as the author ruled. The desktop has no such path;
    /// left alone, the room would start the title again.
    func externalPause() {
        guard let client = roomClient, playback.local().ready else { return }
        do throws(SyncError) {
            try client.userPause()
        } catch {
            onEvent(.notice(error.userMessage))
        }
    }

    /// While a room is open on the title playing, the player's own
    /// play / pause / seek / speed become room commands, not applied here:
    /// the room's answer comes back to everyone, the sender included. True
    /// when handled here; off the room's title, the player's control is local.
    func intercept(_ c: PlayerCommand) -> Bool {
        guard let client = roomClient else { return false }
        let local = playback.local()
        guard local.ready else { return false }
        do throws(SyncError) {
            switch c {
            case .setPause(true): try client.userPause()
            case .setPause(false): try client.userPlay()
            case .togglePause: try local.paused ? client.userPlay() : client.userPause()
            case let .seekAbsolute(ms): try client.userSeek(Double(ms) / 1000)
            case let .seekRelative(ms): try client.userSeek(local.position + Double(ms) / 1000)
            case let .setSpeed(speed): try client.userRate(speed)
            default: return false
            }
        } catch {
            onEvent(.notice(error.userMessage))
        }
        return true
    }
}
