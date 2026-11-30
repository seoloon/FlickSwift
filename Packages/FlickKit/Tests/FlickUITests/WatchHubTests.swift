import Testing
import Foundation
import FlickCore
import FlickCatalog
import FlickNet
import FlickStorage
import FlickCapabilities
import FlickServer
import FlickTestSupport
@testable import FlickPlayer
@testable import FlickUI

// `WatchHub` and `RoomPlayback`: the room client of chantier 5 driving the
// app's one player. Port of `DESK/app/src/flicksync.rs` (Hub, AppController),
// `DESK/ui/src/features/watch/store.ts` and the edge cases of
// `DESK/docs/FLICKSYNC_INTEGRATION.md` the app owns. The real client and
// `PlayerSession` run against a scripted FlickSync (`FakeSyncServer`), a
// scripted engine and `FakeProvider`; REST through `StubSession`, time on
// the `ManualClock`.

private let link = "flickserver://sync.example.com/?v=1&tls=1#k=bWFpbjpkZWZhdWx0OjAxMjM0NTY3ODlhYmNkZWYwMTIzNDU2Nzg5YWJjZGVmMDEyMzQ1Njc4OWFiY2RlZg"

/// An app with one Jellyfin server holding "main", a Flick Server link, and
/// the room's server, socket and clock scripted.
@MainActor private final class Room {
    let app: AppModel
    let provider: FakeProvider
    let engines: ScriptedEngines
    let sync: FakeSyncServer
    let clock: ManualClock
    let rest: StubSession
    let main: ItemRef
    private(set) var events: [ClientEvent] = []
    private(set) var model: PlayerModel?
    private var probes = 0

    var hub: WatchHub { app.watch }
    var engine: ScriptedEngine { engines.made.last! }
    var sent: [String] { sync.socket?.received ?? [] }

    /// `host`: the server makes us the room's host. `healthy`: `/health` answers 200 (else 503).
    init(item: (ItemRef) -> MediaItem = { MediaItem(id: $0, kind: .movie, title: "Title", runtimeMs: 1_800_000) },
         host: Bool = false, healthy: Bool = true, withLink: Bool = true) async throws {
        let provider = FakeProvider()
        let main = ItemRef(server: provider.descriptor.id, key: "main")
        let source = MediaSource(
            id: "src", container: "mkv", bitrate: 8_000_000, durationMs: 1_800_000,
            video: [VideoStream(index: 0, codec: .h264, width: 1920, height: 1080, bitDepth: 8, frameRate: 23.976, range: .sdr, isDefault: true)],
            audio: [AudioStream(index: 1, codec: .aac, channels: 2, sampleRate: 48_000, language: "eng", isDefault: true)]
        )
        provider.configure {
            $0.playbackInfo = PlaybackInfo(item: main, offers: [SourceOffer(source: source, policy: .permissive)], playSessionID: "ps")
            $0.stream = StreamTarget(url: URL(string: "https://srv/Videos/main/stream.mkv")!, headers: [:], tokenizedURL: URL(string: "https://srv/Videos/main/stream.mkv?api_key=x")!)
            $0.item = item(main)
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-watch-\(UUID().uuidString)")
        try Store(paths: Paths(root: root)).saveServers([provider.descriptor])
        let secrets = MemoryBackend()
        try Secrets.storeToken("t", for: provider.descriptor.id, in: secrets)
        if withLink { try Secrets.store(link, key: ServerLink.entry, in: secrets) }
        let hostID = host ? "me" : "alice"
        rest = StubSession { request in
            if request.url?.path.hasSuffix("/health") == true { return (healthy ? 200 : 503, [:], Data()) }
            return (201, ["Content-Type": "application/json"],
                    Data(#"{"room_id":"ROOM1","share_code":"ROOM-1","participant_id":"me","host_id":"\#(hostID)","ws_path":"/api/v1/rooms/ROOM1/ws"}"#.utf8))
        }
        let (engines, sync, clock, report) = (ScriptedEngines(), FakeSyncServer(), ManualClock(), PlayerModelTests.report())
        self.engines = engines
        self.sync = sync
        self.clock = clock
        app = try AppModel(
            paths: Paths(root: root), secrets: secrets,
            makeProvider: { _, _, _ in provider },
            capabilities: CapabilityManager(probe: { report }),
            makeSession: { app in
                PlayerSession(engines: engines, capabilities: app.capabilities, clock: clock, catalog: app.catalog, audioSession: SilentAudioSession())
            },
            makeWatch: { WatchHub(app: $0, sockets: sync, clock: clock) }
        )
        self.provider = provider
        self.main = main
        app.http = rest.client()
        await app.registry.restore()
        ScreenAwake.silenceForTests()
        app.watch.onEvent = { [weak self] in self?.events.append($0) }
    }

    /// Joins the room and waits for its socket.
    func join() async throws -> FakeSocket {
        try await hub.join("ROOM-1")
        await eventually { sync.socket != nil && hub.room?.connection == .connected }
        return try #require(sync.socket)
    }

    /// The media of a room frame: our server's "main" unless said otherwise.
    static func media(server: String = "fake", provider: String = "jellyfin", type: String = "movie") -> String {
        #"{"provider":"\#(provider)","server_id":"\#(server)","media_id":"main","media_type":"\#(type)","title":"Title"}"#
    }

    static func roomState(_ state: String, _ position: Double, _ sequence: UInt64, host: String = "alice", media: String? = Room.media()) -> String {
        let mediaJSON = media.map { #","media":\#($0)"# } ?? ""
        return #"""
        {"protocol_version":1,"type":"room_state","payload":{"room":{"room_id":"ROOM1","state":"\#(state)","host_id":"\#(host)","control_mode":"everyone","chat_enabled":true,\#
        "participants":[{"participant_id":"alice","display_name":"Alice","presence":"connected","is_host":\#(host == "alice")},{"participant_id":"me","display_name":"Me","presence":"connected","is_host":\#(host == "me")}]\#(mediaJSON),\#
        "playback":{"state":"\#(state)","position":\#(position),"rate":1.0,"server_time":0,"sequence":\#(sequence)}},"you":"me","server_time":0}}
        """#
    }

    static func playback(_ kind: String, _ state: String, _ position: Double, _ sequence: UInt64) -> String {
        #"{"protocol_version":1,"type":"\#(kind)","payload":{"by":"alice","state":"\#(state)","position":\#(position),"rate":1.0,"server_time":0,"sequence":\#(sequence)}}"#
    }

    /// The window opens the player the room asked for, and its title plays at `position` s.
    func openRequestedPlayer(at position: Double = 100, nowPlaying: NowPlayingCenter? = nil) async throws {
        await eventually { hub.openRequest != nil }
        let item = try #require(hub.takeOpenRequest())
        try await openPlayer(PlayIntent(item: item, lookForPrerolls: false), at: position, nowPlaying: nowPlaying)
    }

    /// A player on `intent`, playing at `position` s once it loaded.
    func openPlayer(_ intent: PlayIntent, at position: Double = 100, nowPlaying: NowPlayingCenter? = nil) async throws {
        let loads = engines.made.last?.loads.count ?? 0
        let model = PlayerModel(app: app, intent: intent, clock: clock, nowPlaying: nowPlaying)
        self.model = model
        model.start()
        await eventually { (engines.made.last?.loads.count ?? 0) > loads }
        engine.timing = LiveTiming(positionSecs: position, speed: 1, paused: false)
        engine.emit(.fileLoaded, .duration(ms: 1_800_000), .playbackRestart, .position(ms: Int(position * 1000)))
        await eventually { model.phase == .playing }
    }

    /// Waits until every frame pushed to `socket` so far was handled.
    func settle(_ socket: FakeSocket) async {
        probes += 1
        let probe = "probe\(probes)"
        socket.push(#"{"protocol_version":1,"type":"\#(probe)"}"#)
        await eventually { hub.debug()?.lastServerEvent == probe }
    }

    /// Room ticks (400 ms each) on the manual clock.
    func ticks(_ n: Int) async {
        for _ in 0..<n {
            await eventually { clock.pending > 0 }
            clock.advance(by: .milliseconds(400))
            await Task.yield()
        }
    }
}

/// Polls `condition` in real time (up to 5 s) while the stubbed network and
/// the tasks make progress. A timeout fails the test.
@MainActor private func eventually(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async {
    let end = ContinuousClock.now + .seconds(5)
    while !condition(), ContinuousClock.now < end {
        try? await Task.sleep(for: .milliseconds(2))
    }
    if !condition() { Issue.record("timed out waiting for a condition", sourceLocation: sourceLocation) }
}

/// The code of the `FlickError` `body` throws (nil: nothing thrown).
@MainActor private func code(_ body: () async throws -> Void) async -> String? {
    do {
        try await body()
        return nil
    } catch {
        return (error as? FlickError)?.code ?? "\(error)"
    }
}

@MainActor @Suite struct WatchHubTests {
    // MARK: Review Focus 1

    /// A pause the room applies reaches the player through the session, never
    /// as a command: nothing it does goes back to the room.
    @Test func remoteChangesAreNeverSentBack() async throws {
        let room = try await Room()
        let socket = try await room.join()
        socket.push(Room.roomState("playing", 100, 3))
        try await room.openRequestedPlayer(at: 100)
        #expect(room.hub.currentItem == room.main)
        await room.ticks(2)

        socket.push(Room.playback("playback_pause", "paused", 110, 4))
        await eventually { room.engine.commands.contains(.setPause(true)) }
        await room.ticks(3)
        await room.settle(socket)
        #expect(room.engine.commands.contains(.setPause(true)), "applied to the player")
        #expect(room.engine.commands.contains { if case .seekAbsolute = $0 { true } else { false } }, "the room's position too")
        #expect(!room.sent.contains { $0.contains(#""type":"playback_"#) }, "echoed: \(room.sent)")
        #expect(!room.sent.contains { $0.contains("select_media") })
    }

    // MARK: FLICKSYNC_INTEGRATION.md

    /// #19: on the room's title, play / pause / seek / speed are room
    /// commands, not applied here; off it, the player's own; a host-only room
    /// refuses them with a notice.
    @Test func playerControlsBecomeRoomCommandsOnTheRoomMedia() async throws {
        let room = try await Room()
        let socket = try await room.join()
        #expect(!room.hub.intercept(.togglePause), "no room title yet: local control")
        socket.push(Room.roomState("playing", 100, 3))
        try await room.openRequestedPlayer(at: 100, nowPlaying: NowPlayingCenter(system: NowPlayingTests.FakeSystem()))
        let model = try #require(room.model)
        let before = room.engine.commands

        model.togglePause()
        await eventually { room.sent.contains { $0.contains(#""type":"playback_pause""#) && $0.contains(#""sequence":3"#) } }
        model.seek(by: 10_000)
        await eventually { room.sent.contains { $0.contains(#""type":"playback_seek""#) && $0.contains(#""position":110"#) } }
        #expect(room.hub.intercept(.setSpeed(1.5)))
        await eventually { room.sent.contains { $0.contains(#""type":"playback_rate_changed""#) && $0.contains(#""rate":1.5"#) } }
        let mine = room.engine.commands.dropFirst(before.count)
        #expect(!mine.contains(.togglePause) && !mine.contains(.seekRelative(ms: 10_000)) && !mine.contains(.setSpeed(1.5)), "not applied here: \(mine)")
        model.setVolume(50)
        #expect(room.engine.commands.last == .setVolume(50), "the volume stays local")

        // The system's play / pause (Control Center, lock screen, media keys) too.
        let pauses = room.sent.filter { $0.contains(#""type":"playback_pause""#) }.count
        #expect(model.nowPlaying.perform(.togglePlayPause) == .success)
        await eventually { room.sent.filter { $0.contains(#""type":"playback_pause""#) }.count == pauses + 1 }
        #expect(!room.engine.commands.dropFirst(before.count).contains(.togglePause), "not applied here")

        // Host only, and we are a guest: refused, with a notice.
        socket.push(#"{"protocol_version":1,"type":"room_updated","payload":{"control_mode":"host_only"}}"#)
        await room.settle(socket)
        let count = room.engine.commands.count
        model.togglePause()
        #expect(room.events.contains(.notice(.controlDenied)))
        #expect(room.engine.commands.count == count, "nor applied here")
    }

    /// The author's ruling (MAC-CHECKLIST §6): a pause the system makes
    /// (the PiP window's button, headphones unplugged, an interruption) is
    /// the person's own pause, sent to the room, not a drift the room undoes.
    @Test func aSystemPauseIsThePersonsPause() async throws {
        let room = try await Room()
        let socket = try await room.join()
        socket.push(Room.roomState("playing", 100, 3))
        try await room.openRequestedPlayer(at: 100, nowPlaying: NowPlayingCenter(system: NowPlayingTests.FakeSystem()))
        let pauses = room.sent.filter { $0.contains(#""type":"playback_pause""#) }.count
        room.engine.emit(.paused(true))
        await eventually { room.sent.filter { $0.contains(#""type":"playback_pause""#) }.count == pauses + 1 }
    }

    /// #23-24: the same id on a Plex and a Jellyfin server, or on another
    /// server, is never taken for the shared title; nor a connection turned
    /// off, signed out or not loaded.
    @Test func resolveOnlyMatchesTheSameProviderAndServer() async {
        let jellyfin = FakeProvider.makeDescriptor(name: "srv", kind: .jellyfin)
        let plex = FakeProvider.makeDescriptor(name: "srv", kind: .plex)
        let elsewhere = FakeProvider.makeDescriptor(name: "other", kind: .jellyfin)
        var off = FakeProvider.makeDescriptor(name: "srv", kind: .jellyfin)
        off.disabled = true
        let signedOut = FakeProvider.makeDescriptor(name: "srv", kind: .jellyfin)
        let shared = MediaRef(provider: .jellyfin, serverID: "srv", mediaID: "42", mediaType: .movie)
        var asked: [ItemRef] = []
        let others = [ServerEntry(server: plex, connected: true), ServerEntry(server: elsewhere, connected: true),
                      ServerEntry(server: off, connected: true), ServerEntry(server: signedOut, connected: false)]

        let none = await MediaResolver.resolve(shared, servers: others) { asked.append($0); return true }
        #expect(none == nil)
        #expect(asked.isEmpty, "never asked another provider or server: \(asked)")

        let all = others + [ServerEntry(server: jellyfin, connected: true)]
        let found = await MediaResolver.resolve(shared, servers: all) { _ in true }
        #expect(found == ItemRef(server: jellyfin.id, key: "42"))
        let missing = await MediaResolver.resolve(shared, servers: all) { _ in false }
        #expect(missing == nil, "a connection that does not have it")
        var onPlex = shared
        onPlex.provider = .plex
        let plexFound = await MediaResolver.resolve(onPlex, servers: all) { _ in true }
        #expect(plexFound == ItemRef(server: plex.id, key: "42"))
    }

    /// #5, 25: a title none of our servers has keeps us in the room, says so,
    /// and opens no player.
    @Test func anUnresolvedTitleKeepsTheRoom() async throws {
        let room = try await Room()
        let socket = try await room.join()
        socket.push(Room.roomState("playing", 100, 3, media: Room.media(server: "elsewhere")))
        await eventually { room.events.contains(.mediaUnavailable(title: "Title")) }
        await room.ticks(2)
        await room.settle(socket)
        #expect(room.hub.inRoom && room.hub.room?.connection == .connected)
        #expect(room.hub.openRequest == nil && room.hub.currentItem == nil)
        #expect(room.engines.made.isEmpty, "the player is left alone")
        #expect(!room.events.contains { if case .left = $0 { true } else { false } })

        // The same id on a Plex server of that id is not ours either (#23-24).
        socket.push(Room.roomState("playing", 100, 4, media: Room.media(provider: "plex")))
        await eventually { room.events.filter { $0 == .mediaUnavailable(title: "Title") }.count == 2 }
        #expect(room.hub.inRoom)
    }

    #if !os(tvOS)
    /// A download plays from this device only: it is never offered to the room (not "server gone").
    @Test func aDownloadedTitleIsNeverSharedWithTheRoom() async throws {
        let room = try await Room()
        let socket = try await room.join()
        socket.push(Room.roomState("paused", 0, 1, media: nil))
        await room.settle(socket)
        let local = ItemRef(server: LocalLibrary.serverID, key: "x")
        #expect(await code { try await room.hub.selectMedia(local) } == "FLK-SYNC-012")
        await room.settle(socket)
        #expect(!room.sent.contains { $0.contains("select_media") })
    }
    #endif

    /// #18: a guest playing anything is refused with "only the host", the
    /// player closes, and the room's title is unchanged.
    @Test func aGuestPlayingAnotherTitleIsRefused() async throws {
        let room = try await Room()
        #expect(try await room.hub.routePlay(room.main) == .normal, "no room: an ordinary play")
        let socket = try await room.join()
        socket.push(Room.roomState("paused", 0, 1, media: nil))
        await room.settle(socket)

        #expect(await code { _ = try await room.hub.routePlay(room.main) } == "FLK-SYNC-001")
        let model = PlayerModel(app: room.app, intent: PlayIntent(item: room.main, lookForPrerolls: false), clock: room.clock)
        model.start()
        await eventually { model.closed }
        #expect(room.app.toast?.message == "Only the host can choose what the room watches. (FLK-SYNC-001)")
        #expect(room.engines.made.isEmpty, "nothing played")
        await room.settle(socket)
        #expect(!room.sent.contains { $0.contains("select_media") })
        #expect(room.hub.room?.media == nil)
    }

    /// The host's play announces the title ("Series · Episode", its season and
    /// duration), then plays it from where the room is, not from its resume
    /// point; the room's echo does not open a second player.
    @Test func theHostPlayAnnouncesTheTitle() async throws {
        let room = try await Room(item: {
            MediaItem(id: $0, kind: .episode, title: "Pilot", runtimeMs: 1_800_000,
                      episode: EpisodeInfo(seriesTitle: "The Show", season: ItemRef(server: $0.server, key: "s1")))
        }, host: true)
        let socket = try await room.join()
        socket.push(Room.roomState("paused", 0, 1, host: "me", media: nil))
        await room.settle(socket)

        try await room.openPlayer(PlayIntent(item: room.main, startMs: 60_000, lookForPrerolls: false))
        await eventually { room.sent.contains { $0.contains(#""type":"select_media""#) } }
        let announced = try #require(room.sent.first { $0.contains(#""type":"select_media""#) })
        for part in [#""title":"The Show \#u{B7} Pilot""#, #""media_type":"episode""#, #""season_id":"s1""#,
                     #""episode_id":"main""#, #""media_id":"main""#, #""server_id":"fake""#, #""provider":"jellyfin""#, #""duration_secs":1800"#] {
            #expect(announced.contains(part), "\(part) in \(announced)")
        }
        #expect(room.engine.loads.last?.startMs == 0, "the room decides where it starts")
        #expect(room.hub.playback.hostStarted == nil, "hostPlayDone")

        socket.push(#"{"protocol_version":1,"type":"media_selected","payload":{"media":\#(Room.media(type: "episode")),"playback":{"state":"paused","position":0,"rate":1.0,"server_time":0,"sequence":2},"by":"me"}}"#)
        await eventually { room.hub.currentItem == room.main }
        await room.ticks(1)
        #expect(room.hub.openRequest == nil, "already playing it")
        #expect(room.engines.made.count == 1 && room.engine.loads.count == 1)

        // Only movies and episodes; the title is cut at 120 characters.
        let server = room.provider.descriptor
        #expect(throws: FlickError.invalid(FlickCode.syncKind.tag("Only movies and episodes can be watched together."))) {
            try MediaResolver.mediaRef(for: MediaItem(id: room.main, kind: .series, title: "The Show"), server: server)
        }
        let long = try MediaResolver.mediaRef(for: MediaItem(id: room.main, kind: .movie, title: String(repeating: "é", count: 200)), server: server)
        #expect(long.title?.unicodeScalars.count == 120)
    }

    /// #21: closing the player keeps the room; Open Player loads the room's
    /// title again and the window opens the player on it.
    @Test func closingThePlayerKeepsTheRoomAndOpenPlayerReloads() async throws {
        let room = try await Room()
        let socket = try await room.join()
        socket.push(Room.roomState("playing", 100, 3))
        try await room.openRequestedPlayer()
        try #require(room.model).leave()
        await room.ticks(2)
        await room.settle(socket)
        #expect(room.hub.inRoom && room.hub.room?.connection == .connected)
        #expect(!room.hub.intercept(.togglePause), "nothing of the room plays here")
        #expect(!room.events.contains { if case .left = $0 { true } else { false } })

        try room.hub.resyncMedia()
        try await room.openRequestedPlayer(at: 105)
        #expect(room.engine.loads.count == 2)
        #expect(room.hub.currentItem == room.main)
    }

    /// #16: configured but not answering is "unreachable", not "not set up".
    @Test func statusIsUnreachableNotUnsetWhenConfigured() async throws {
        let down = try await Room(healthy: false)
        await down.hub.refreshStatus()
        #expect(down.hub.status == WatchStatus(available: false, configured: true, inRoom: false, message: .unavailable))

        down.app.settings.flickSync.enabled = false
        await down.hub.refreshStatus()
        #expect(down.hub.status == WatchStatus(available: false, configured: false, inRoom: false, message: nil))
        #expect(await code { try await down.hub.create(hostOnly: false) } == "FLK-SYNC-013")

        let unset = try await Room(withLink: false)
        await unset.hub.refreshStatus()
        #expect(unset.hub.status == WatchStatus(available: false, configured: false, inRoom: false, message: nil))

        let up = try await Room()
        await up.hub.refreshStatus()
        #expect(up.hub.status == WatchStatus(available: true, configured: true, inRoom: false, message: nil))
    }

    /// Turning watch together off ends an open room at its next connection
    /// (the token says not configured), without trying for 60 s.
    @Test func turningWatchTogetherOffEndsTheRoom() async throws {
        let room = try await Room()
        let socket = try await room.join()
        room.app.settings.flickSync.enabled = false
        socket.drop()
        await eventually { room.hub.room?.connection == .reconnecting }
        await room.ticks(2)
        await eventually { room.events.contains(.left(reason: "not_configured")) }
        #expect(room.events.contains(.notice(.notConfigured)))
        #expect(room.sync.tokens.count == 1, "no new connection attempt")
        #expect(!room.hub.inRoom && room.hub.room == nil)
    }

    /// `setRoom` of `store.ts`.
    @Test func unreadCountsOnlyWhileTheChatIsClosed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("flick-watch-\(UUID().uuidString)")
        let app = try AppModel(paths: Paths(root: root), secrets: MemoryBackend())
        let hub = app.watch  // the hub holds the app weakly: kept in a local
        var state = RoomState(roomID: "R1", shareCode: "AAAA-1111", you: "me")
        var id: UInt64 = 0
        func message(_ room: inout RoomState) {
            id += 1
            _ = room.apply(.chat(ChatMessage(id: id, senderID: "alice", senderName: "Alice", text: "hi", timestamp: 0)))
        }
        #expect(!hub.roomOpen)
        hub.roomChanged(state)
        #expect(hub.unread == 0)
        #expect(hub.roomOpen, "what the navigation reads")
        message(&state)
        message(&state)
        hub.roomChanged(state)
        #expect(hub.unread == 2)

        hub.chatOpen = true
        #expect(hub.unread == 0)
        message(&state)
        hub.roomChanged(state)
        #expect(hub.unread == 0, "read as it comes")

        hub.chatOpen = false
        message(&state)
        hub.roomChanged(state)
        #expect(hub.unread == 1)

        var other = RoomState(roomID: "R2", shareCode: "BBBB-2222", you: "me")
        for _ in 0..<5 { message(&other) }
        hub.roomChanged(other)
        #expect(hub.unread == 1, "another room's history is not new")

        hub.roomChanged(nil)
        #expect(hub.unread == 0)
        #expect(!hub.roomOpen)
    }

    /// The client follows the link and the name shown to others, but never
    /// changes under an open room.
    @Test func aNewDisplayNameRebuildsTheClientOutsideARoom() async throws {
        let room = try await Room()
        await room.hub.refreshStatus()
        let first = try #require(room.hub.client)
        await room.hub.refreshStatus()
        #expect(room.hub.client === first, "same configuration, same client")

        room.app.settings.flickSync.displayName = "Zed"
        await room.hub.refreshStatus()
        let second = try #require(room.hub.client)
        #expect(second !== first)

        _ = try await room.join()
        room.app.settings.flickSync.displayName = "Other"
        await room.hub.refreshStatus()
        #expect(room.hub.client === second, "not while in a room")
        #expect(room.hub.status.inRoom)
    }

    // MARK: The player in a room (Task 16)

    private func withNeighbours(_ room: Room) {
        let ref = { ItemRef(server: room.main.server, key: $0) }
        room.provider.configure {
            $0.adjacent = Adjacent(previous: MediaItem(id: ref("ep-0"), kind: .episode, title: "Before"),
                                   next: MediaItem(id: ref("ep-2"), kind: .episode, title: "After"))
        }
    }

    /// #20: in a room nothing starts by itself, with the setting on: no
    /// countdown near the end, and the end of the title leaves the player
    /// without choosing (or announcing) another title.
    @Test func noAutoplayInARoom() async throws {
        let room = try await Room(host: true)
        room.app.settings.playback.autoplayNext = true
        room.app.settings.playback.autoplayCountdownSecs = 5
        withNeighbours(room)
        let socket = try await room.join()
        socket.push(Room.roomState("paused", 0, 1, host: "me", media: nil))
        await room.settle(socket)
        try await room.openPlayer(PlayIntent(item: room.main, lookForPrerolls: false))
        let model = try #require(room.model)
        await eventually { model.next != nil }
        #expect(model.canPick, "the host could: it is the room that stops it")

        room.engine.emit(.position(ms: 1_775_000))
        await eventually { model.positionMs == 1_775_000 }
        #expect(model.showsNextUp, "the card is there for the host's button")
        await room.ticks(1)
        #expect(model.countdown == nil, "no countdown")

        room.engine.emit(.endReached)
        await eventually { model.closed }
        #expect(model.intent.item == room.main, "no next episode")
        #expect(room.sent.filter { $0.contains(#""type":"select_media""#) }.count == 1, "only the host's own start")
    }

    /// A guest has no previous / next, no Episodes, and no Up Next card; the
    /// model refuses a switch whatever asks.
    @Test func aGuestCannotPickTheNextEpisode() async throws {
        let room = try await Room()
        withNeighbours(room)
        let socket = try await room.join()
        socket.push(Room.roomState("playing", 100, 3))
        try await room.openRequestedPlayer(at: 100)
        let model = try #require(room.model)
        await eventually { model.next != nil && model.previous != nil }
        #expect(!model.canPick)
        room.engine.emit(.position(ms: 1_775_000))
        await eventually { model.positionMs == 1_775_000 }
        #expect(model.showsNextUp && !model.nextUpVisible, "no Up Next card for a guest")

        model.playNext()
        model.playPrevious()
        model.switchTo(ItemRef(server: room.main.server, key: "other"))
        #expect(model.intent.item == room.main)
        #expect(room.engines.made.count == 1 && room.engine.loads.count == 1, "nothing was loaded")
    }

    /// Back closes the room card first (then the player on the next one);
    /// Play / Pause passes whatever is open; opening a card closes the others.
    @Test func backClosesTheRoomPanelFirst() async throws {
        let room = try await Room()
        let socket = try await room.join()
        socket.push(Room.roomState("playing", 100, 3))
        try await room.openRequestedPlayer(at: 100)
        let model = try #require(room.model)

        model.menuOpen = true
        model.togglePanel(.chat)
        #expect(model.shownPanel == .chat && !model.menuOpen, "opening a card closes the menu")
        model.togglePanel(.management)
        #expect(model.shownPanel == .management, "the other button switches")
        model.episodesOpen = true
        #expect(model.shownPanel == nil && model.episodesOpen, "and the menus close it")
        model.episodesOpen = false
        model.togglePanel(.management)
        model.togglePanel(.management)
        #expect(model.shownPanel == nil, "the same button closes")

        model.togglePanel(.chat)
        #expect(model.chromeVisible && model.panelOpen)
        #expect(model.handle(.playPause, onTimeline: true) == .handled)
        #expect(model.shownPanel == .chat, "play / pause leaves the card")
        #expect(model.handle(.back, onTimeline: false) == .focusTimeline)
        #expect(model.shownPanel == nil && !model.closed, "Back closed the card only")
        _ = model.handle(.back, onTimeline: true)
        #expect(model.closed, "the next Back leaves the player")
    }
}
