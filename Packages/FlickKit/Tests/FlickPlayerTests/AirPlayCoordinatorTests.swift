import Foundation
import Testing
import FlickCore
import FlickPlayback
import FlickCapabilities
import FlickCatalog
import FlickStorage
import FlickTestSupport
@testable import FlickPlayer

// `AirPlayCoordinator` (task 18): the route the system reports, simulated,
// drives `PlayerSession.switchPurpose` (D4, D6, D7). Engines are
// `FakeEngine`s; the provider is `FakeProvider`.

// MARK: - Fixtures

/// A route the test sets by hand, in place of the system's.
@MainActor
private final class SimulatedRoutes: AirPlayRouteSource {
    var route: AirPlayRoute? { didSet { onChange?() } }
    var videoOnReceiver = false { didSet { onChange?() } }
    var onChange: (@MainActor () -> Void)?
    private(set) var watched: [EngineKind?] = []
    func watch(_ engine: (any PlayerEngine)?) { watched.append(engine?.kind) }
}

private let livingRoom = AirPlayRoute(name: "Living Room")
private let mediaURL = URL(string: "https://srv/Videos/movie/stream")!

private func apVideo(_ codec: VideoCodec = .h264) -> VideoStream {
    VideoStream(index: 0, codec: codec, width: 1920, height: 1080, bitDepth: 8, frameRate: 23.976, range: .sdr, isDefault: true)
}

private func apAudio(_ index: Int, _ language: String = "eng") -> AudioStream {
    AudioStream(index: index, codec: .aac, channels: 2, sampleRate: 48_000, language: language, isDefault: index == 1)
}

private func apSource(_ container: String, video: VideoStream = apVideo(), audio: [AudioStream] = [apAudio(1)]) -> MediaSource {
    MediaSource(id: "src", container: container, bitrate: 8_000_000, durationMs: 7_200_000, video: [video], audio: audio, subtitles: [])
}

private func apCapabilities() -> CapabilityReport {
    let display = DisplayCapabilities(id: "1", name: "Studio Display", isPrimary: true, width: 3840, height: 2160, refreshHz: 60, bitsPerColor: 10, hdr: .unsupported)
    let speakers = AudioDevice(id: "spk", mpvName: "coreaudio/spk", name: "Speakers", connection: .builtin, channels: 2, passthrough: .notSupportedByPlatform(reason: "test"))
    return CapabilityReport(
        system: SystemCapabilities(os: .iOS, osVersion: "test", arch: "arm64", cpuThreads: 8),
        displays: [display],
        audio: AudioCapabilities(devices: [speakers], defaultDevice: speakers.id),
        video: VideoCapabilities(
            hardwareDecoders: [
                HardwareDecoder(codec: .h264, profile: "test", maxBitDepth: 8, api: "videotoolbox"),
                HardwareDecoder(codec: .hevc, profile: "test", maxBitDepth: 10, api: "videotoolbox"),
            ],
            hardwareProbeOK: true,
            softwareCodecs: Probes.softwareVideoCodecs
        ),
        probedAt: Date(timeIntervalSince1970: 0)
    )
}

/// A sleep the test ends by hand (`fire`).
private final class Sleeper: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func sleep(_ duration: Duration) async throws {
        await withCheckedContinuation { c in lock.withLock { waiting.append(c) } }
        try Task.checkCancellation()
    }

    func fire() {
        let all = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            defer { waiting = [] }
            return waiting
        }
        for c in all { c.resume() }
    }
}

@MainActor
private struct AirPlayFixture {
    let session: PlayerSession
    let factory: FakeEngineFactory
    let provider: FakeProvider
    let routes = SimulatedRoutes()
    let coordinator: AirPlayCoordinator
    let item: ItemRef
    let failures = Failures()

    @MainActor final class Failures {
        var all: [FlickError] = []
    }

    var engine: FakeEngine { factory.last! }

    /// `sleeper`: ends the coordinator's waits by hand; without one they
    /// last an hour (never, in a test).
    /// `following`: the coordinator follows, for a player that owns the
    /// session (else it is left as made: following nothing, owner of nothing).
    init(source: MediaSource, sleeper: Sleeper? = nil, following: Bool = true) throws {
        let provider = FakeProvider()
        let item = ItemRef(server: provider.descriptor.id, key: "movie")
        provider.configure {
            $0.playbackInfo = PlaybackInfo(item: item, offers: [SourceOffer(source: source, policy: .permissive)], playSessionID: "ps-1")
            $0.stream = StreamTarget(
                url: mediaURL,
                headers: ["Authorization": "MediaBrowser Token=\"secret\""],
                tokenizedURL: URL(string: "\(mediaURL.absoluteString)?api_key=secret")!
            )
            $0.item = MediaItem(id: item, kind: .movie, title: "Film", originalLanguage: "en")
        }
        let caps = apCapabilities()
        let factory = FakeEngineFactory(order: OrderLog())
        session = PlayerSession(
            engines: factory,
            capabilities: CapabilityManager(probe: { caps }),
            clock: ManualClock(),
            os: .iOS,
            catalog: Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600),
            audioSession: FakeAudioSession(order: OrderLog())
        )
        self.factory = factory
        self.provider = provider
        self.item = item
        coordinator = AirPlayCoordinator(session: session, routes: routes, sleep: { duration in
            if let sleeper { try await sleeper.sleep(duration) } else { try await Task.sleep(for: .seconds(3600)) }
        })
        let failures = self.failures
        coordinator.onFailure = { failures.all.append($0) }
        if following {
            coordinator.isOwner = { true }
            coordinator.follow()
        }
    }

    func play(settings: Settings = Settings()) async throws {
        try await session.play(PlayRequest(item: item), provider: provider, settings: settings, displayID: "1")
        await settle()
    }

    /// The session and the coordinator have handled everything so far.
    func settle() async {
        for _ in 0..<5 {
            for _ in 0..<2000 where session.handledEvents < factory.emitted { await Task.yield() }
            await session.idle()
            // The coordinator hears the session through `Observations`, a
            // few hops later.
            for _ in 0..<50 { await Task.yield() }
            await coordinator.idle()
        }
    }

    func emit(_ events: EngineEvent...) async {
        for event in events { engine.emit(event) }
        await settle()
    }

    func start(tracks: [Track] = []) async {
        await emit(.fileLoaded, .duration(ms: 7_200_000), .tracks(tracks), .playbackRestart)
    }

    func choose(_ route: AirPlayRoute?) async {
        routes.route = route
        await settle()
    }

    var purpose: PlaybackPurpose? { session.current?.purpose }
}

@MainActor private final class Flag {
    var on = false
}

private func track(_ kind: TrackType, id: Int, index: Int, selected: Bool) -> Track {
    Track(kind: kind, engineID: id, streamIndex: index, selected: selected)
}

// MARK: - Tests

@MainActor
@Suite struct AirPlayCoordinatorTests {
    /// An AirPlay video route chosen while mpv plays: the title is relaunched
    /// on the system player at the same position and on the same tracks,
    /// opening the tokenized URL (D6); once the video is on the receiver
    /// the player says where.
    @Test func airPlayRouteSwitchesToNativeAtTheSamePositionAndTracks() async throws {
        let f = try AirPlayFixture(source: apSource("mp4", audio: [apAudio(1), apAudio(2, "fra")]))
        try await f.play()
        #expect(f.engine.kind == .mpv)
        let mpv = f.engine
        await f.start(tracks: [track(.video, id: 1, index: 0, selected: true), track(.audio, id: 2, index: 2, selected: true)])
        await f.emit(.position(ms: 60_000))

        await f.choose(livingRoom)
        #expect(f.factory.made.map(\.kind) == [.mpv, .native])
        #expect(mpv.shutdowns == 1)
        #expect(f.purpose == .airPlay)
        let load = try #require(f.engine.loads.last)
        #expect(f.engine.loads.count == 1, "one relaunch")
        #expect(load.startMs == 60_000)
        #expect(load.decision.engine == .native)
        #expect(load.decision.audioStream == 2)
        #expect(load.decision.delivery == .direct)
        #expect(load.decision.reasons.contains { $0.code == ReasonCode.engineNativeAirPlay })
        #expect(load.target.tokenizedURL.query?.contains("api_key=") == true)
        #expect(f.failures.all.isEmpty)

        // Until the system player's video is on the receiver, nothing says so.
        await f.start()
        #expect(f.coordinator.casting == nil)
        f.routes.videoOnReceiver = true
        await f.settle()
        #expect(f.coordinator.casting == livingRoom)
        #expect(f.routes.watched.last == .native)
    }

    /// A file the receiver cannot open (MKV): the decision asks the server
    /// for HLS (D7, task 5) and says so.
    @Test func airPlayOfAnMKVRequestsServerHLSAndTheDecisionSaysSo() async throws {
        let f = try AirPlayFixture(source: apSource("mkv"))
        try await f.play()
        #expect(f.engine.kind == .mpv)
        #expect(f.session.snapshot.decision?.delivery == .direct)
        await f.start()
        await f.emit(.position(ms: 12_000))

        await f.choose(livingRoom)
        #expect(f.engine.kind == .native)
        let decision = try #require(f.engine.loads.last?.decision)
        #expect(decision.delivery == .remux(container: "hls"))
        #expect(decision.label == .directStream)
        let reason = try #require(decision.reasons.first { $0.code == ReasonCode.airPlayServerHLS })
        #expect(reason.severity == .degraded)
        #expect(reason.message == "MKV container is not supported by the system player; the server sends an HLS stream for AirPlay (remuxed, nothing re-encoded)")
        #expect(f.session.snapshot.decision == decision, "Playback Info shows it")
        #expect(f.engine.loads.last?.startMs == 12_000)
    }

    /// The route back to this device: the title plays here again where it
    /// was, on the engine D4 picks (mpv for this file).
    @Test func leavingAirPlayResumesLocallyWhereItWas() async throws {
        let f = try AirPlayFixture(source: apSource("mp4"))
        try await f.play()
        await f.start()
        await f.choose(livingRoom)
        #expect(f.engine.kind == .native)
        await f.start()
        f.routes.videoOnReceiver = true
        await f.emit(.position(ms: 90_000))
        #expect(f.coordinator.casting == livingRoom)

        f.routes.videoOnReceiver = false
        await f.choose(nil)
        #expect(f.factory.made.map(\.kind) == [.mpv, .native, .mpv])
        #expect(f.purpose == .local)
        #expect(f.engine.loads.last?.startMs == 90_000)
        #expect(f.engine.loads.last?.decision.reasons.contains { $0.code == ReasonCode.engineMPV } == true)
        #expect(f.coordinator.casting == nil)
        #expect(f.failures.all.isEmpty)
    }

    /// The receiver fails while it plays: a toast with FLK-CAST-005 and the
    /// title resumes here at the same position, without going back to that
    /// receiver until the route changes. A receiver that cannot even start
    /// (the server stream AirPlay needs is not allowed) does the same.
    @Test func receiverFailureResumesLocally() async throws {
        let f = try AirPlayFixture(source: apSource("mp4"))
        try await f.play()
        await f.start()
        await f.choose(livingRoom)
        #expect(f.engine.kind == .native)
        await f.start()
        await f.emit(.position(ms: 30_000))

        await f.emit(.endFileError("receiver gone"))
        #expect(f.failures.all.count == 1)
        #expect(f.failures.all.first?.code == FlickCode.castAirPlay.id)
        #expect(f.failures.all.first?.message.contains("Living Room") == true)
        #expect(f.factory.made.map(\.kind) == [.mpv, .native, .mpv])
        #expect(f.purpose == .local)
        #expect(f.engine.loads.last?.startMs == 30_000)
        #expect(f.session.snapshot.phase == .loading)
        #expect(f.session.snapshot.error == nil)
        // Still routed there: it stays here.
        await f.start()
        await f.emit(.position(ms: 31_000))
        #expect(f.factory.made.count == 3)

        // Chosen again: it goes again.
        await f.choose(nil)
        await f.choose(livingRoom)
        #expect(f.factory.made.map(\.kind) == [.mpv, .native, .mpv, .native])

        // A title the receiver cannot be sent: AirPlay needs a server stream
        // here, transcoding is off in settings.
        var noServerStream = Settings()
        noServerStream.playback.allowTranscode = false
        noServerStream.playback.allowDirectStream = false
        let g = try AirPlayFixture(source: apSource("mkv", video: apVideo(.vc1)))
        try await g.play(settings: noServerStream)
        await g.start()
        await g.emit(.position(ms: 5000))
        await g.choose(livingRoom)
        #expect(g.failures.all.count == 1)
        #expect(g.failures.all.first?.code == FlickCode.castAirPlay.id)
        #expect(g.failures.all.first?.message.contains("transcoding is disabled in settings") == true)
        #expect(g.factory.made.map(\.kind) == [.mpv])
        #expect(g.purpose == .local)
        #expect(g.engine.loads.last?.startMs == 5000)
        #expect(g.session.snapshot.error == nil)
    }

    // MARK: Beyond the brief

    /// An AirPlay speaker (no video): the system player never shows the
    /// picture on it, so the title comes back here; it does not go again
    /// while that route stays.
    @Test func aRouteThatNeverTakesTheVideoGoesBackHere() async throws {
        let sleeper = Sleeper()
        let f = try AirPlayFixture(source: apSource("mp4"), sleeper: sleeper)
        try await f.play()
        await f.start()
        await f.choose(AirPlayRoute(name: "Kitchen"))
        #expect(f.engine.kind == .native)
        await f.start()
        await f.emit(.position(ms: 4000))
        #expect(f.factory.made.count == 2)
        sleeper.fire()
        await f.settle()
        #expect(f.factory.made.map(\.kind) == [.mpv, .native, .mpv])
        #expect(f.purpose == .local)
        #expect(f.engine.loads.last?.startMs == 4000)
        #expect(f.failures.all.isEmpty, "not a failure: audio goes there, the picture stays here")
        await f.start()
        await f.emit(.position(ms: 5000))
        #expect(f.factory.made.count == 3)
    }

    /// A coordinator follows nothing until `follow()`, and only for the
    /// player that owns the session (D8, review I2: a second window's fresh
    /// coordinator never moves the other window's title); one switch at a
    /// time however the route flaps.
    @Test func onlyTheOwnerFollowsTheRouteAndOneSwitchAtATime() async throws {
        let f = try AirPlayFixture(source: apSource("mp4"), following: false)
        try await f.play()
        await f.start()
        await f.choose(livingRoom)
        #expect(f.factory.made.count == 1, "made, not following")
        let owner = Flag()
        f.coordinator.isOwner = { owner.on }
        f.coordinator.follow()
        await f.settle()
        #expect(f.factory.made.count == 1, "following, not the owner")
        owner.on = true
        f.coordinator.close()
        await f.choose(nil)
        await f.choose(livingRoom)
        #expect(f.factory.made.count == 1)
        f.coordinator.follow()
        await f.settle()
        #expect(f.factory.made.map(\.kind) == [.mpv, .native])
        await f.start()

        // Away and back before the first relaunch is done: two relaunches in
        // order, never two at once, ending where the route is.
        f.routes.route = nil
        f.routes.route = livingRoom
        f.routes.route = nil
        await f.settle()
        #expect(f.purpose == .local)
        #expect(f.factory.made.map(\.kind) == [.mpv, .native, .mpv])
    }

    /// R-T18-2: on macOS the route is the routed player's external playback,
    /// which the relaunch drops while it replaces the item. Lost while the
    /// title is relaunched or loads for the receiver, it is not the route
    /// leaving; once the title plays, it is.
    @Test func aRouteLostWhileTheTitleIsRelaunchedForTheReceiverIsNotLeaving() async throws {
        let f = try AirPlayFixture(source: apSource("mp4"))
        try await f.play()
        await f.start()
        await f.emit(.position(ms: 20_000))
        f.routes.route = livingRoom
        f.routes.route = nil
        await f.settle()
        #expect(f.factory.made.map(\.kind) == [.mpv, .native])
        #expect(f.purpose == .airPlay)
        await f.choose(livingRoom)
        await f.start()
        #expect(f.factory.made.count == 2)
        #expect(f.purpose == .airPlay)

        await f.choose(nil)
        #expect(f.factory.made.map(\.kind) == [.mpv, .native, .mpv])
        #expect(f.purpose == .local)
    }

    /// Leaving AirPlay while paused: the title is back here, paused, where it was.
    @Test func leavingAirPlayWhilePausedResumesPausedHere() async throws {
        let f = try AirPlayFixture(source: apSource("mp4"))
        try await f.play()
        await f.start()
        await f.choose(livingRoom)
        await f.start()
        f.routes.videoOnReceiver = true
        await f.emit(.position(ms: 50_000), .paused(true))
        #expect(f.session.snapshot.phase == .paused)

        f.routes.videoOnReceiver = false
        await f.choose(nil)
        #expect(f.engine.kind == .mpv)
        #expect(f.engine.loads.last?.startMs == 50_000)
        await f.start()
        #expect(f.engine.commands.last == .setPause(true))
        #expect(f.session.snapshot.phase == .paused)
        #expect(f.provider.reports.last?.kind == .start)
        #expect(f.provider.reports.last?.state == .paused)
    }

    /// Only a title that cannot be decided for the receiver falls back here
    /// with FLK-CAST-005; a network failure is the title's own error, said
    /// as such, and that route is not marked as refused.
    @Test func aNetworkFailureIsNotTakenForTheReceiver() async throws {
        let f = try AirPlayFixture(source: apSource("mp4"))
        try await f.play()
        await f.start()
        f.provider.configure { $0.error = .network("down") }
        await f.choose(livingRoom)
        #expect(f.failures.all.isEmpty)
        #expect(f.provider.callCount("playbackInfo") == 2, "no second start for the fallback")
        #expect(f.factory.made.count == 1)
        #expect(f.session.snapshot.phase == .error)
        #expect(f.session.snapshot.error?.contains("down") == true)
    }
}
