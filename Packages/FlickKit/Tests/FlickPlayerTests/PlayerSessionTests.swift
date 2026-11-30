import Foundation
import Testing
import FlickCore
import FlickPlayback
import FlickCapabilities
import FlickCatalog
import FlickStorage
import FlickTestSupport
@testable import FlickPlayer

// `PlayerSession`. Port of `DESK/crates/player/src/session.rs` (`handle`,
// `start`, `stop_current`, `send_report`, `current_tracks`), of `play`,
// `resume_request`, `set_pip`, `apply_settings`, `stats`, `live_timing` and
// `shutdown` in `DESK/crates/player/src/lib.rs`, and of
// `DESK/app/src/commands/playback.rs`. Engines are `FakeEngine`s; the
// provider is `FakeProvider`, whose `reports` the reporting tests read.

// MARK: - Fixtures

private func video(_ codec: VideoCodec = .h264, range: DynamicRange = .sdr, depth: Int = 8) -> VideoStream {
    VideoStream(index: 0, codec: codec, width: 1920, height: 1080, bitDepth: depth, frameRate: 23.976, range: range, isDefault: true)
}

private func audio(_ index: Int = 1, _ codec: AudioCodec = .aac, channels: Int = 2, language: String = "eng") -> AudioStream {
    AudioStream(index: index, codec: codec, channels: channels, sampleRate: 48_000, language: language, isDefault: index == 1)
}

private func source(_ container: String = "mkv", video v: VideoStream = video(), audio a: [AudioStream] = [audio()], subtitles: [SubtitleStream] = []) -> MediaSource {
    MediaSource(id: "src", container: container, bitrate: 8_000_000, durationMs: 7_200_000, video: [v], audio: a, subtitles: subtitles)
}

private let speakers = AudioDevice(id: "spk", mpvName: "coreaudio/spk", name: "Speakers", connection: .builtin, channels: 2, passthrough: .notSupportedByPlatform(reason: "test"))
private let receiver = AudioDevice(id: "hdmi", mpvName: "coreaudio/hdmi", name: "AVR", connection: .hdmi, channels: 8, passthrough: .probed(formats: [.ac3, .eac3]))

private func capabilities(os: OSKind = .macOS, displayID: String = "1", hdr: HDRState = .unsupported, devices: [AudioDevice] = [speakers], displays: Bool = true) -> CapabilityReport {
    let display = DisplayCapabilities(id: displayID, name: "Studio Display", isPrimary: true, width: 3840, height: 2160, refreshHz: 60, bitsPerColor: 10, hdr: hdr, switchesToHDR: os == .tvOS)
    return CapabilityReport(
        system: SystemCapabilities(os: os, osVersion: "test", arch: "arm64", cpuThreads: 8),
        displays: displays ? [display] : [],
        audio: AudioCapabilities(devices: devices, defaultDevice: devices.first?.id),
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

private let mediaURL = URL(string: "https://srv/Videos/movie/stream.mkv")!
private let externalURL = URL(string: "https://srv/Videos/movie/Subtitles/3/Stream.srt")!

/// Counts the capability probes.
private final class ProbeCount: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func hit() { lock.withLock { n += 1 } }
    var value: Int { lock.withLock { n } }
}

@MainActor
private struct Fixture {
    let session: PlayerSession
    let factory: FakeEngineFactory
    let provider: FakeProvider
    let clock: ManualClock
    let order: OrderLog
    let criteria: FakeDisplayCriteria
    let catalog: Catalog
    let probes: ProbeCount
    let item: ItemRef
    let displayID: String

    var engine: FakeEngine { factory.last! }

    init(
        source: MediaSource = source(),
        policy: ServerPolicy = .permissive,
        caps: CapabilityReport = capabilities(),
        emptyFirstProbe: Bool = false,
        os: OSKind = .macOS,
        abilities: MPVAbilities? = nil,
        externalSubtitles: [ExternalSubtitle] = []
    ) throws {
        let provider = FakeProvider()
        let item = ItemRef(server: provider.descriptor.id, key: "movie")
        provider.configure {
            $0.playbackInfo = PlaybackInfo(item: item, offers: [SourceOffer(source: source, policy: policy)], playSessionID: "ps-1")
            $0.stream = StreamTarget(
                url: mediaURL,
                headers: ["Authorization": "MediaBrowser Token=\"secret\""],
                tokenizedURL: URL(string: "\(mediaURL.absoluteString)?api_key=secret")!,
                externalSubtitles: externalSubtitles
            )
            $0.item = MediaItem(id: item, kind: .movie, title: "Film", originalLanguage: "en")
        }
        let probes = ProbeCount()
        let firstEmpty = capabilities(os: caps.system.os, displays: false)
        let manager = CapabilityManager(probe: {
            probes.hit()
            return emptyFirstProbe && probes.value == 1 ? firstEmpty : caps
        })
        let order = OrderLog()
        let factory = FakeEngineFactory(order: order)
        let clock = ManualClock()
        let catalog = Catalog(cache: try MetadataCache(path: nil), ttlSecs: 3600)
        let session = PlayerSession(engines: factory, capabilities: manager, clock: clock, os: os, abilities: abilities, catalog: catalog, audioSession: FakeAudioSession(order: order))
        let criteria = FakeDisplayCriteria()
        session.displayCriteria = criteria
        self.session = session
        self.factory = factory
        self.provider = provider
        self.clock = clock
        self.order = order
        self.criteria = criteria
        self.catalog = catalog
        self.probes = probes
        self.item = item
        self.displayID = caps.displays.first?.id ?? "1"
    }

    func request(startMs: Int? = nil, audio: TrackRequest = .auto, subtitle: TrackRequest = .auto, silent: Bool = false) -> PlayRequest {
        PlayRequest(item: item, sourceID: nil, startMs: startMs, audio: audio, subtitle: subtitle, silent: silent)
    }

    @discardableResult
    func play(_ request: PlayRequest? = nil, settings: Settings = Settings(), purpose: PlaybackPurpose = .local) async throws -> PlaybackDecision {
        let decision = try await session.play(request ?? self.request(), provider: provider, settings: settings, displayID: displayID, purpose: purpose)
        await settle()
        return decision
    }

    /// Lets the session handle every event emitted so far and finish what it started.
    func settle() async {
        for _ in 0..<5 {
            for _ in 0..<2000 where session.handledEvents < factory.emitted { await Task.yield() }
            await session.idle()
        }
    }

    func emit(_ events: EngineEvent...) async {
        for event in events { engine.emit(event) }
        await settle()
    }

    /// The engine opened the title and started playing it.
    func start(tracks: [Track] = [], durationMs: Int = 7_200_000) async {
        await emit(.fileLoaded, .duration(ms: durationMs), .tracks(tracks), .playbackRestart)
    }

    /// One position a second, `seconds` times, from `fromMs`.
    func advance(seconds: Int, fromMs: Int = 0) async {
        for i in 1...seconds {
            clock.advance(by: .seconds(1))
            engine.emit(.position(ms: fromMs + i * 1000))
            await settle()
        }
    }

    var reports: [PlaybackReport] { provider.reports }
}

private func embedded(_ kind: TrackType, id: Int, index: Int, selected: Bool = false) -> Track {
    Track(kind: kind, engineID: id, streamIndex: index, selected: selected)
}

private func has(_ d: PlaybackDecision?, _ code: String) -> Int {
    d?.reasons.filter { $0.code == code }.count ?? 0
}

// MARK: - Tests

@MainActor
@Suite struct PlayerSessionTests {
    // MARK: Negotiation and loading

    /// `ClientProfiles.make` → `playbackInfo` → first offer → original
    /// language → `decide` → `stream` → engine → `load` with the decided
    /// source, the window's display and the audio device; the audio session
    /// is set up before the first load.
    @Test func playNegotiatesDecidesStreamsAndLoads() async throws {
        let f = try Fixture()
        let decision = try await f.play(f.request(startMs: 61_000))
        #expect(f.provider.callCount("playbackInfo") == 1)
        #expect(f.provider.callCount("item") >= 1, "original language read from the item")
        #expect(f.provider.callCount("stream") == 1)
        #expect(decision.engine == .mpv)
        #expect(decision.label == .directPlay)
        #expect(decision.delivery == .direct)
        #expect(decision.audioStream == 1)
        #expect(f.factory.made.map(\.kind) == [.mpv])
        let load = try #require(f.engine.loads.first)
        #expect(f.engine.loads.count == 1)
        #expect(load.startMs == 61_000)
        #expect(load.target.url == mediaURL)
        #expect(load.decision == decision)
        #expect(load.source == source())
        #expect(load.display?.id == "1")
        #expect(load.device?.id == "spk")
        #expect(f.session.engine === f.engine)
        #expect(f.session.snapshot.phase == .loading)
        #expect(f.session.snapshot.item == f.item)
        #expect(f.session.snapshot.decision == decision)
        #expect(f.session.snapshot.engine == .mpv)
        #expect(f.order.all == ["audio on", "load mpv"], "the audio session is active before the first load")
        // A second title reuses the engine of the same kind and its subscription.
        try await f.play()
        #expect(f.factory.made.count == 1)
        #expect(f.engine.loads.count == 2)
        #expect(f.order.all == ["audio on", "load mpv", "stop mpv", "load mpv"])
    }

    @Test func noOfferIsNoVersion() async throws {
        let f = try Fixture()
        f.provider.configure { $0.playbackInfo?.offers = [] }
        await #expect(throws: FlickError.playback(FlickCode.playNoVersion.tag("The server returned no playable version of this title."))) {
            try await f.play()
        }
        #expect(f.session.snapshot.phase == .error)
        #expect(f.session.snapshot.error == "The server returned no playable version of this title. (FLK-PLAY-001)")
        #expect(f.factory.made.isEmpty)
        #expect(f.provider.callCount("stream") == 0)
    }

    @Test func unplayableBecomesPlayBlockedWithTheMessage() async throws {
        let blocked = ServerPolicy(directPlayAllowed: false, directStreamAllowed: false, transcodeAllowed: false)
        let f = try Fixture(policy: blocked)
        let input = DecisionInput(
            offer: SourceOffer(source: source(), policy: blocked), caps: capabilities(), displayID: "1", settings: Settings(),
            originalLanguage: "en", engine: EngineContext(choice: .automatic, mpv: .current(.macOS), purpose: .local)
        )
        let unplayable: Unplayable
        do {
            _ = try DecisionEngine.decide(input)
            Issue.record("the fixture must be unplayable")
            return
        } catch {
            unplayable = error
        }
        await #expect(throws: FlickError.playback(FlickCode.playBlocked.tag(unplayable.message))) {
            try await f.play()
        }
        #expect(f.session.snapshot.phase == .error)
        #expect(f.session.snapshot.error == "\(unplayable.message) (FLK-PLAY-005)")
        #expect(f.factory.made.isEmpty)
    }

    /// Carry-forward (Task 8): a report probed before any scene connected
    /// has no display; it is probed again once before deciding.
    @Test func aReportWithoutDisplaysIsProbedAgainBeforeDeciding() async throws {
        let f = try Fixture(emptyFirstProbe: true)
        try await f.play()
        #expect(f.probes.value == 2)
        #expect(f.engine.loads.first?.display?.id == "1")
        try await f.play()
        #expect(f.probes.value == 2, "a report with displays is used from the cache")
    }

    // MARK: Reports

    /// Progress every `max(reportIntervalSecs, 5)` s while playing.
    @Test func progressReportsFollowTheIntervalWithAFiveSecondFloor() async throws {
        for (interval, expected) in [(2, [5000, 10_000, 15_000]), (8, [8000, 16_000])] {
            let f = try Fixture()
            var settings = Settings()
            settings.playback.reportIntervalSecs = interval
            try await f.play(settings: settings)
            await f.start()
            #expect(f.reports.map(\.kind) == [.start], "Start at the first playback restart")
            #expect(f.reports.first?.state == .playing)
            #expect(f.reports.first?.playSessionID == "ps-1")
            #expect(f.reports.first?.delivery == .directPlay)
            #expect(f.reports.first?.audioIndex == 1)
            await f.advance(seconds: 17)
            let progress = f.reports.filter { $0.kind == .progress }
            #expect(progress.map(\.positionMs) == expected, "interval \(interval)")
            #expect(progress.allSatisfy { $0.state == .playing && $0.durationMs == 7_200_000 })
        }
    }

    /// The buffered end reported while playing rides on the next position
    /// (one snapshot change per report); paused, no position comes, so it
    /// shows at once, and a pause shows what was held.
    @Test func bufferedWaitsForThePositionOnlyWhilePlaying() async throws {
        let f = try Fixture()
        try await f.play()
        await f.start()
        await f.emit(.position(ms: 1_000), .buffered(ms: 30_000))
        #expect(f.session.snapshot.bufferedMs == nil, "held while playing")
        await f.emit(.position(ms: 1_250))
        #expect(f.session.snapshot.bufferedMs == 30_000)
        await f.emit(.buffered(ms: 35_000), .paused(true))
        #expect(f.session.snapshot.bufferedMs == 35_000)
        await f.emit(.buffered(ms: 40_000))
        #expect(f.session.snapshot.bufferedMs == 40_000, "paused: at once")
    }

    /// A pause nobody asked for (PiP's button, headphones unplugged, an
    /// interruption) is told apart from a commanded one: a watch room
    /// treats it as the person's own pause.
    @Test func aPauseNoCommandAskedForIsExternal() async throws {
        let f = try Fixture()
        var external = 0
        f.session.onExternalPause = { external += 1 }
        try await f.play()
        await f.start()
        await f.advance(seconds: 2)
        // Commanded: not external, whichever command asked.
        try f.session.command(.setPause(true))
        await f.emit(.paused(true))
        try f.session.command(.setPause(false))
        await f.emit(.paused(false))
        try f.session.command(.togglePause)
        await f.emit(.paused(true))
        try f.session.command(.togglePause)
        await f.emit(.paused(false))
        #expect(external == 0)
        // The system's: external, once.
        await f.emit(.paused(true))
        #expect(external == 1)
        // Already paused, or buffering: nothing more.
        await f.emit(.paused(true), .buffering(true), .buffering(false))
        #expect(external == 1)
        await f.emit(.paused(false), .paused(true))
        #expect(external == 2)
    }

    /// A title that opens paused (`startPaused`) was never playing: not external.
    @Test func aTitleOpeningPausedIsNotAnExternalPause() async throws {
        let f = try Fixture()
        var external = 0
        f.session.onExternalPause = { external += 1 }
        try await f.play()
        await f.emit(.paused(true))
        await f.start()
        #expect(external == 0)
    }

    @Test func pauseSendsAnImmediateProgress() async throws {
        let f = try Fixture()
        var settings = Settings()
        settings.playback.reportIntervalSecs = 5
        try await f.play(settings: settings)
        await f.start()
        await f.advance(seconds: 2)
        await f.emit(.paused(true))
        #expect(f.session.snapshot.phase == .paused)
        #expect(f.reports.last?.kind == .progress)
        #expect(f.reports.last?.state == .paused)
        #expect(f.reports.last?.positionMs == 2000)
        await f.emit(.paused(false))
        #expect(f.session.snapshot.phase == .playing)
        #expect(f.reports.last?.state == .playing)
        #expect(f.reports.count == 3)
        // Buffering changes the phase but sends nothing.
        await f.emit(.buffering(true))
        #expect(f.session.snapshot.phase == .buffering)
        await f.emit(.buffering(false))
        #expect(f.session.snapshot.phase == .playing)
        #expect(f.reports.count == 3)
        // The pause report restarted the interval: the next progress is 5 s after it.
        await f.advance(seconds: 4, fromMs: 2000)
        #expect(f.reports.count == 3)
        await f.advance(seconds: 1, fromMs: 6000)
        #expect(f.reports.last?.kind == .progress)
        #expect(f.reports.last?.positionMs == 7000)
    }

    @Test func silentPlaybackNeverReports() async throws {
        let f = try Fixture()
        try await f.play(f.request(silent: true))
        await f.start()
        await f.advance(seconds: 12)
        await f.emit(.paused(true), .paused(false))
        #expect(f.session.snapshot.phase == .playing)
        f.session.stop()
        await f.settle()
        #expect(f.reports.isEmpty)
        #expect(f.provider.callCount("report") == 0)
    }

    @Test func reportProgressOffNeverReports() async throws {
        let f = try Fixture()
        var settings = Settings()
        settings.privacy.reportProgress = false
        try await f.play(settings: settings)
        await f.start()
        await f.advance(seconds: 12)
        await f.emit(.paused(true), .paused(false), .endReached)
        #expect(f.session.snapshot.phase == .ended)
        #expect(f.reports.isEmpty)
    }

    @Test func endOfFileReportsStopAtTheDuration() async throws {
        let f = try Fixture()
        try await f.play()
        await f.start()
        await f.emit(.position(ms: 7_199_000), .endReached)
        let stop = try #require(f.reports.last)
        #expect(stop.kind == .stop)
        #expect(stop.state == .stopped)
        #expect(stop.positionMs == 7_200_000)
        #expect(stop.durationMs == 7_200_000)
        #expect(f.session.snapshot.phase == .ended)
        #expect(f.session.resumeRequest() == nil)
        #expect(f.session.liveTiming() == nil)
        // mpv's `keep-open` pause after the end belongs to no title: the phase stays.
        await f.emit(.paused(true), .volume(40), .muted(true))
        #expect(f.session.snapshot.phase == .ended)
        #expect(f.session.snapshot.volume == 40, "engine-wide state is kept without a title")
        #expect(f.session.snapshot.muted)
        // A stop after the end sends nothing more.
        f.session.stop()
        await f.settle()
        #expect(f.reports.filter { $0.kind == .stop }.count == 1)
    }

    /// The Stop report carries the last position; the catalogue forgets the
    /// item once it is sent (its resume point changed); the audio session goes.
    @Test func stopReportCarriesTheLastPosition() async throws {
        let f = try Fixture()
        await f.catalog.add(f.provider)
        try await f.play()
        await f.start()
        await f.advance(seconds: 42)
        await f.emit(.position(ms: 42_500))
        _ = try await f.catalog.item(f.item)
        let reads = f.provider.callCount("item")
        _ = try await f.catalog.item(f.item)
        #expect(f.provider.callCount("item") == reads, "cached before the stop")
        try f.session.command(.stop)
        await f.settle()
        let stop = try #require(f.reports.last)
        #expect(stop.kind == .stop)
        #expect(stop.state == .stopped)
        #expect(stop.positionMs == 42_500)
        #expect(f.engine.stops == 1)
        #expect(f.session.snapshot.phase == .idle)
        #expect(f.order.all.last == "audio off")
        _ = try await f.catalog.item(f.item)
        #expect(f.provider.callCount("item") == reads + 1, "invalidated after the playback")
        #expect(f.session.work.isEmpty, "finished tasks are not kept")
    }

    @Test func failedReportsNeverInterruptPlayback() async throws {
        let f = try Fixture()
        var settings = Settings()
        settings.playback.reportIntervalSecs = 5
        try await f.play(settings: settings)
        f.provider.error = .network("[FLK-NET-001] The server did not answer.")
        await f.start()
        await f.advance(seconds: 6)
        await f.emit(.paused(true), .paused(false))
        #expect(f.session.snapshot.phase == .playing)
        #expect(f.session.snapshot.error == nil)
        #expect(f.engine.stops == 0)
        f.session.stop()
        await f.settle()
        #expect(f.reports.map(\.kind) == [.start, .progress, .progress, .progress, .stop])
        #expect(f.reports.last?.positionMs == 6000)
    }

    /// Network loss: buffering, then "Playback stopped" when the stream dies;
    /// the Stop report and the next resume keep the last known position.
    @Test func aStreamErrorKeepsTheLastPositionForTheStopReport() async throws {
        let f = try Fixture()
        try await f.play()
        await f.start()
        await f.emit(.position(ms: 42_000), .buffering(true))
        #expect(f.session.snapshot.phase == .buffering)
        await f.emit(.endFileError("Connection reset by peer"), .position(ms: 0), .buffering(false))
        #expect(f.session.snapshot.phase == .error)
        #expect(f.session.snapshot.error == "Flick's video engine could not play this file (Connection reset by peer). Try another version of the title, or allow server transcoding in Settings › Playback. (FLK-PLR-006)")
        #expect(f.session.snapshot.positionMs == 42_000)
        #expect(f.session.resumeRequest()?.startMs == 42_000)
        f.session.stop()
        await f.settle()
        #expect(f.reports.last?.kind == .stop)
        #expect(f.reports.last?.positionMs == 42_000)
        // Without a reason from the engine: the desktop's short message.
        let g = try Fixture()
        try await g.play()
        await g.emit(.endFileError(nil))
        #expect(g.session.snapshot.error == "Flick's video engine could not play this file. Try another version of the title. (FLK-PLR-006)")
    }

    // MARK: Tracks

    @Test func externalSubtitlesAreAddedAfterLoadAndSelectedByURL() async throws {
        let subs = [
            SubtitleStream(index: 2, format: .pgs, language: "fra"),
            SubtitleStream(index: 3, format: .srt, language: "eng", external: true),
        ]
        let external = ExternalSubtitle(streamIndex: 3, url: externalURL, title: "English", language: "eng")
        let f = try Fixture(source: source(subtitles: subs), externalSubtitles: [external])
        let decision = try await f.play(f.request(subtitle: .index(3)))
        #expect(decision.subtitles == .local(index: 3, external: true))
        #expect(f.engine.loads.first?.target.externalSubtitles == [external], "handed to the engine, which adds them after file-loaded")
        let embeddedTracks = [embedded(.video, id: 1, index: 0), embedded(.audio, id: 1, index: 1), embedded(.sub, id: 1, index: 2)]
        await f.emit(.tracks(embeddedTracks))
        #expect(f.engine.commands.isEmpty, "nothing is selected before file-loaded")
        await f.emit(.fileLoaded, .tracks(embeddedTracks))
        #expect(f.engine.selections(.video) == [1])
        #expect(f.engine.selections(.audio) == [1])
        #expect(f.engine.subtitleSelections.isEmpty, "the external file is not in the list yet")
        let added = Track(kind: .sub, engineID: 2, externalURL: externalURL.absoluteString, title: "English", language: "eng")
        await f.emit(.tracks(embeddedTracks + [added]))
        #expect(f.engine.subtitleSelections == [2])
        await f.emit(.tracks(embeddedTracks + [added]), .playbackRestart)
        #expect(f.engine.subtitleSelections == [2], "applied once")
        #expect(f.engine.selections(.video) == [1])
    }

    @Test func resumeRequestKeepsVersionPositionAndPickedTracks() async throws {
        let subs = [SubtitleStream(index: 3, format: .srt, language: "eng", external: true)]
        let external = ExternalSubtitle(streamIndex: 3, url: externalURL)
        let f = try Fixture(source: source(audio: [audio(1), audio(2, language: "fra")], subtitles: subs), externalSubtitles: [external])
        try await f.play(f.request(startMs: 90_000, subtitle: .off))
        #expect(f.session.resumeRequest()?.startMs == 90_000, "not started yet: the requested start")
        let picked = [
            embedded(.video, id: 1, index: 0, selected: true),
            embedded(.audio, id: 1, index: 1),
            embedded(.audio, id: 2, index: 2, selected: true),
            Track(kind: .sub, engineID: 1, externalURL: externalURL.absoluteString, selected: true),
        ]
        await f.start(tracks: picked)
        await f.emit(.position(ms: 95_000))
        #expect(f.session.resumeRequest() == PlayRequest(item: f.item, sourceID: "src", startMs: 95_000, audio: .index(2), subtitle: .index(3)))
        var none = picked
        none[3].selected = false
        await f.emit(.tracks(none))
        #expect(f.session.resumeRequest()?.subtitle == .off)
        #expect(f.session.resumeRequest()?.audio == .index(2))
    }

    // MARK: Runtime reconciliation

    /// The server said SDR; the stream is PQ on an HDR display: the plan is
    /// corrected, the reason added, and mpv's target set live (macOS).
    @Test func metadataMismatchCorrectsThePlanAndAddsTheReason() async throws {
        let hdr = HDRState.active(maxLuminance: 1000, minLuminance: 0.05, maxFullFrameLuminance: 600)
        let f = try Fixture(source: source(video: video(.hevc, depth: 10)), caps: capabilities(hdr: hdr))
        let decision = try await f.play()
        #expect(decision.video == .sdr)
        await f.start()
        await f.emit(.videoReconfig(gamma: "pq"))
        #expect(f.session.snapshot.decision?.video == .hdrPassthrough(format: "HDR10"))
        #expect(has(f.session.snapshot.decision, ReasonCode.metadataMismatch) == 1)
        #expect(f.engine.videoCorrections == [.hdrPassthrough(format: "HDR10")])
        #expect(f.engine.loads.count == 1, "no reload: the hint changes live")
        await f.emit(.videoReconfig(gamma: "bt.1886"))
        #expect(has(f.session.snapshot.decision, ReasonCode.metadataMismatch) == 1, "reconciled once")
        #expect(f.engine.videoCorrections.count == 1)
    }

    @Test func metadataMismatchReloadsWhenTheColourspaceHintCannotChangeLive() async throws {
        let hdr = HDRState.active(maxLuminance: 1000, minLuminance: 0.05, maxFullFrameLuminance: 600)
        let abilities = MPVAbilities(hdrOutput: true, pictureInPicture: false, colorspaceHintAtRuntime: false)
        let f = try Fixture(source: source(video: video(.hevc, depth: 10)), caps: capabilities(os: .iOS, displayID: "main", hdr: hdr), os: .iOS, abilities: abilities)
        try await f.play()
        let tracks = [embedded(.video, id: 1, index: 0), embedded(.audio, id: 1, index: 1)]
        await f.start(tracks: tracks)
        await f.emit(.position(ms: 12_000), .videoReconfig(gamma: "pq"))
        #expect(f.engine.videoCorrections.isEmpty)
        #expect(f.engine.loads.count == 2, "reloaded")
        let reload = try #require(f.engine.loads.last)
        #expect(reload.startMs == 12_000)
        #expect(reload.decision.video == .hdrPassthrough(format: "HDR10"))
        #expect(reload.target.url == mediaURL)
        #expect(f.factory.made.count == 1)
        // The reloaded file gets its tracks again; the report session goes on.
        await f.emit(.fileLoaded, .tracks(tracks), .playbackRestart)
        #expect(f.engine.selections(.video) == [1, 1])
        #expect(f.reports.map(\.kind) == [.start])
        // Today's iOS mpv cannot output HDR: the corrected plan tone-maps,
        // which is the SDR target already set, so nothing reloads.
        let g = try Fixture(source: source(video: video(.hevc, depth: 10)), caps: capabilities(os: .iOS, displayID: "main", hdr: hdr), os: .iOS)
        try await g.play()
        await g.start()
        await g.emit(.videoReconfig(gamma: "pq"))
        #expect(g.session.snapshot.decision?.video == .toneMapToSDR(reason: "mpv cannot output HDR on this device"))
        #expect(has(g.session.snapshot.decision, ReasonCode.metadataMismatch) == 1)
        #expect(g.engine.loads.count == 1)
    }

    @Test func refusedBitstreamFallsBackToPCMOnceAndSaysSo() async throws {
        var settings = Settings()
        settings.audio.passthrough = true
        let f = try Fixture(source: source(audio: [audio(1, .ac3, channels: 6)]), caps: capabilities(devices: [receiver]))
        let decision = try await f.play(settings: settings)
        #expect(decision.audio == .bitstream(format: .ac3, device: "AVR", reencoded: false))
        await f.start()
        await f.emit(.audioOutputFailed("ao/coreaudio: format not accepted"))
        #expect(f.engine.pcmFallbacks == [false], "audio-spdif cleared, audio-exclusive from settings, ao-reload")
        #expect(f.session.snapshot.decision?.audio == .pcm(sourceChannels: 6, outputChannels: 8, downmix: false, spatialLost: false))
        let reason = try #require(f.session.snapshot.decision?.reasons.first { $0.code == ReasonCode.bitstreamRuntimeFailure })
        #expect(reason.message == "AVR did not accept the ac3 bitstream when opened; switched to PCM")
        await f.emit(.audioOutputFailed("again"))
        #expect(f.engine.pcmFallbacks.count == 1)
        #expect(has(f.session.snapshot.decision, ReasonCode.bitstreamRuntimeFailure) == 1)
    }

    @Test func hwdecFallbackIsReportedOnce() async throws {
        let f = try Fixture()
        let decision = try await f.play()
        #expect(decision.hardwareDecode == true)
        await f.start()
        await f.emit(.hwdec("no"))
        #expect(f.session.snapshot.decision?.hardwareDecode == false)
        #expect(has(f.session.snapshot.decision, ReasonCode.hwdecFallback) == 1)
        await f.emit(.hwdec("no"))
        #expect(has(f.session.snapshot.decision, ReasonCode.hwdecFallback) == 1)
    }

    // MARK: System player fallbacks

    /// A runtime failure of AVPlayer relaunches once on mpv at the same
    /// position (`native-failed`, FLK-PLR-007); mpv failing too is an error.
    @Test func nativeFailureFallsBackToMPVOnceAtTheSamePosition() async throws {
        let f = try Fixture(source: source("mp4"))
        let decision = try await f.play(purpose: .pictureInPicture)
        #expect(decision.engine == .native)
        let native = f.engine
        native.keepsStreamOpen = true
        await f.start()
        await f.emit(.position(ms: 30_000), .endFileError("AVFoundationErrorDomain -11828"))
        #expect(f.factory.made.map(\.kind) == [.native, .mpv])
        #expect(native.shutdowns == 1)
        let mpv = f.engine
        let load = try #require(mpv.loads.first)
        #expect(load.startMs == 30_000)
        #expect(load.decision.engine == .mpv)
        let reason = try #require(load.decision.reasons.first { $0.code == ReasonCode.nativeFailed })
        #expect(reason.message.contains("FLK-PLR-007"))
        #expect(reason.message.contains("AVFoundationErrorDomain -11828"))
        #expect(has(load.decision, ReasonCode.engineAlwaysMPV) == 0, "the user did not choose Always mpv")
        #expect(f.session.snapshot.decision?.engine == .mpv)
        #expect(f.session.snapshot.error == nil)
        #expect(f.reports.map(\.kind) == [.start, .stop])
        #expect(f.reports.last?.positionMs == 30_000)
        // The replaced engine's late events are ignored.
        native.emit(.position(ms: 99_000), .endFileError("late"))
        await f.settle()
        #expect(f.session.snapshot.positionMs == 0)
        #expect(f.session.snapshot.error == nil)
        #expect(f.factory.made.count == 2)
        // The fallback holds for the title: a purpose switch stays on mpv.
        await f.start()
        await f.emit(.position(ms: 31_000))
        let again = try await f.session.switchPurpose(.pictureInPicture)
        await f.settle()
        #expect(again.engine == .mpv)
        #expect(has(again, ReasonCode.nativeFailed) == 1)
        #expect(f.factory.made.count == 2, "the same mpv engine")
        #expect(f.engine.loads.last?.startMs == 31_000)
        await f.emit(.endFileError(nil))
        #expect(f.session.snapshot.phase == .error)
        #expect(f.session.snapshot.error == "Flick's video engine could not play this file. Try another version of the title. (FLK-PLR-006)")
        #expect(f.factory.made.count == 2, "once")
    }

    /// The menu picks subtitles by the server's stream. AVPlayer lists only
    /// what it can show (here the MP4's text track, D22); a PGS or an
    /// external file of the server relaunches the title on mpv.
    @Test func pickingABitmapSubtitleOnTheNativePlayerRelaunchesOnMPV() async throws {
        let subs = [
            SubtitleStream(index: 2, format: .pgs, language: "eng"),
            SubtitleStream(index: 3, format: .srt, language: "fra"),
            SubtitleStream(index: 4, format: .srt, language: "eng", external: true),
        ]
        let external = ExternalSubtitle(streamIndex: 4, url: externalURL, title: "English", language: "eng")
        let nativeTracks = [
            embedded(.video, id: 0, index: 0),
            embedded(.audio, id: 0, index: 1),
            Track(kind: .sub, engineID: 0, streamIndex: 3, language: "fra"),
        ]
        let f = try Fixture(source: source("mp4", subtitles: subs), externalSubtitles: [external])
        let decision = try await f.play(f.request(subtitle: .off), purpose: .pictureInPicture)
        #expect(decision.engine == .native)
        let native = f.engine
        await f.start(tracks: nativeTracks)
        await f.emit(.position(ms: 20_000))
        // The MP4's text subtitle: the system player shows it.
        try f.session.selectSubtitle(streamIndex: 3)
        await f.settle()
        #expect(native.subtitleSelections.last == 0)
        let offs = native.subtitleSelections.filter { $0 == nil }.count
        try f.session.selectSubtitle(streamIndex: nil)
        #expect(native.subtitleSelections.filter { $0 == nil }.count == offs + 1)
        #expect(f.factory.made.count == 1)
        // PGS: relaunched on mpv, at the same position, with it.
        try f.session.selectSubtitle(streamIndex: 2)
        await f.settle()
        #expect(f.factory.made.map(\.kind) == [.native, .mpv])
        let load = try #require(f.engine.loads.first)
        #expect(load.startMs == 20_000)
        #expect(load.decision.engine == .mpv)
        #expect(load.decision.subtitles == .local(index: 2, external: false))
        // The server's external file: refused by its own `external` flag.
        let g = try Fixture(source: source("mp4", subtitles: subs), externalSubtitles: [external])
        try await g.play(g.request(subtitle: .off), purpose: .pictureInPicture)
        await g.start(tracks: nativeTracks)
        await g.emit(.position(ms: 8000))
        try g.session.selectSubtitle(streamIndex: 4)
        await g.settle()
        #expect(g.factory.made.map(\.kind) == [.native, .mpv])
        #expect(g.engine.loads.first?.decision.subtitles == .local(index: 4, external: true))
        #expect(g.engine.loads.first?.startMs == 8000)
    }

    /// Review I1: a relaunch queued by an event never overrides a stop or a
    /// newer title that came before it ran.
    @Test func aStaleRelaunchNeverOverridesAStopOrANewerTitle() async throws {
        let f = try Fixture(source: source("mp4"))
        try await f.play(purpose: .pictureInPicture)
        await f.start()
        await f.emit(.position(ms: 30_000))
        f.engine.emit(.endFileError("AVFoundationErrorDomain -11800"))
        for _ in 0..<2000 where f.session.handledEvents < f.factory.emitted { await Task.yield() }
        f.session.stop()
        await f.settle()
        #expect(f.factory.made.count == 1, "no second engine")
        #expect(f.session.snapshot.phase == .idle)
        #expect(f.provider.callCount("playbackInfo") == 1)
        // Same with a newer title instead of a stop: the newer one plays.
        let g = try Fixture(source: source("mp4"))
        try await g.play(purpose: .pictureInPicture)
        await g.start()
        g.engine.emit(.endFileError(nil))
        for _ in 0..<2000 where g.session.handledEvents < g.factory.emitted { await Task.yield() }
        try await g.play(g.request(startMs: 5000))
        #expect(g.factory.made.map(\.kind) == [.native, .mpv])
        #expect(g.engine.loads.map(\.startMs) == [5000])
        #expect(has(g.engine.loads.first?.decision, ReasonCode.nativeFailed) == 0)
        #expect(g.session.snapshot.error == nil)
        #expect(g.session.work.isEmpty)
    }

    /// Review M9: of two plays overlapping around `playbackInfo`, only the
    /// last one loads; the first is dropped without touching the snapshot.
    @Test func twoInterleavedPlaysLoadOnlyTheLast() async throws {
        let f = try Fixture()
        f.provider.delay = .milliseconds(20)
        let first = Task { try await f.session.play(f.request(startMs: 1000), provider: f.provider, settings: Settings(), displayID: "1") }
        for _ in 0..<2000 where f.provider.callCount("playbackInfo") == 0 { await Task.yield() }
        try await f.play(f.request(startMs: 2000))
        let outcome = await first.result
        #expect(throws: FlickError.self) { try outcome.get() }
        await f.settle()
        #expect(f.factory.made.count == 1)
        #expect(f.engine.loads.map(\.startMs) == [2000])
        #expect(f.session.snapshot.phase == .loading)
        #expect(f.session.snapshot.error == nil)
    }

    /// A cancelled `reported(_:)` leaves at once and its waiter is dropped,
    /// not kept until the next wake.
    @Test func aCancelledReportWaiterIsRemovedAtOnce() async throws {
        let f = try Fixture()
        _ = try await f.play()
        let waiting = Task { await f.session.reported(f.item) }
        for _ in 0..<2000 where f.session.reportWaiters.isEmpty { await Task.yield() }
        #expect(f.session.reportWaiters.count == 1)
        waiting.cancel()
        await waiting.value
        for _ in 0..<2000 where !f.session.reportWaiters.isEmpty { await Task.yield() }
        #expect(f.session.reportWaiters.isEmpty)
    }

    /// Review M3: the system player failing on AirPlay has no fallback (D4:
    /// AirPlay keeps it even with *Always mpv*): an error, no relaunch.
    @Test func aSystemPlayerFailureOnAirPlayIsAnError() async throws {
        let f = try Fixture(source: source("mp4"))
        let decision = try await f.play(purpose: .airPlay)
        #expect(decision.engine == .native)
        await f.start()
        await f.emit(.endFileError("receiver gone"))
        #expect(f.factory.made.count == 1)
        #expect(f.session.snapshot.phase == .error)
        #expect(f.session.snapshot.error?.hasSuffix("(FLK-PLR-006)") == true)
    }

    /// PiP (and AirPlay) relaunch the title at the same position and on the
    /// same tracks, on a new engine when the decision changes.
    @Test func switchingToPiPKeepsPositionAndTracks() async throws {
        let f = try Fixture(source: source("mp4", audio: [audio(1), audio(2, language: "fra")]))
        let first = try await f.play()
        #expect(first.engine == .mpv)
        let mpv = f.engine
        await f.start(tracks: [embedded(.video, id: 1, index: 0, selected: true), embedded(.audio, id: 2, index: 2, selected: true)])
        await f.emit(.position(ms: 60_000))
        let pip = try await f.session.switchPurpose(.pictureInPicture)
        await f.settle()
        #expect(pip.engine == .native)
        #expect(pip.audioStream == 2)
        #expect(f.factory.made.map(\.kind) == [.mpv, .native])
        #expect(mpv.shutdowns == 1)
        let load = try #require(f.engine.loads.first)
        #expect(load.startMs == 60_000)
        #expect(load.decision.audioStream == 2)
        #expect(f.reports.map(\.kind) == [.start, .stop])
        #expect(f.reports.last?.positionMs == 60_000)
        await f.start()
        #expect(f.reports.map(\.kind) == [.start, .stop, .start])
        // Nothing playing: nothing to switch.
        f.session.stop()
        await #expect(throws: FlickError.invalid(FlickCode.playNothing.tag("Nothing is playing."))) {
            try await f.session.switchPurpose(.local)
        }
    }

    /// The previous title ending paused (mpv's `keep-open`) can pause the
    /// next one after it was unpaused: the first playback restart unpauses.
    @Test func aTitleAlwaysStartsPlayingEvenAfterAPausedOne() async throws {
        let f = try Fixture()
        try await f.play()
        await f.start()
        await f.emit(.paused(true))
        #expect(f.session.snapshot.phase == .paused)
        try await f.play()
        #expect(f.factory.made.count == 1)
        #expect(f.session.snapshot.phase == .loading)
        await f.emit(.paused(true), .fileLoaded, .playbackRestart)
        #expect(f.engine.commands.last == .setPause(false))
        #expect(f.session.snapshot.phase == .playing)
        #expect(f.reports.last?.kind == .start)
        #expect(f.reports.last?.state == .playing)
        // The engine pausing while no title is current still counts (review M1).
        f.session.stop()
        await f.emit(.paused(true))
        try await f.play()
        let before = f.engine.commands.count
        await f.emit(.fileLoaded, .playbackRestart)
        #expect(f.engine.commands.count == before + 1)
        #expect(f.engine.commands.last == .setPause(false))
        #expect(f.session.snapshot.phase == .playing)
    }

    /// A quality change reloads a paused title playing, as the desktop's
    /// `player_reload` does (R-T18-4): only a purpose switch keeps it paused.
    @Test func aQualityReloadWhilePausedPlays() async throws {
        let f = try Fixture()
        try await f.play()
        await f.start()
        await f.emit(.position(ms: 30_000), .paused(true))
        #expect(f.session.snapshot.phase == .paused)
        var settings = Settings()
        settings.playback.maxBitrate = 4_000_000
        try await f.session.reload(settings: settings)
        await f.settle()
        #expect(f.engine.loads.last?.startMs == 30_000)
        await f.emit(.fileLoaded, .playbackRestart)
        #expect(f.engine.commands.last == .setPause(false))
        #expect(f.session.snapshot.phase == .playing)
        #expect(f.reports.last?.kind == .start)
        #expect(f.reports.last?.state == .playing)
    }

    // MARK: Display criteria (tvOS, D12)

    @Test func displayCriteriaFollowBothEnginesOnTVOSAndClearOnStop() async throws {
        var settings = Settings()
        settings.video.matchDisplay = true
        let f = try Fixture(source: source("mp4"), caps: capabilities(os: .tvOS, displayID: "main"), os: .tvOS)
        try await f.play(settings: settings)
        #expect(f.engine.kind == .mpv)
        #expect(f.criteria.set.count == 1)
        #expect(f.criteria.set.last??.refreshRate == Float(23.976))
        f.session.stop()
        #expect(f.criteria.set.count == 2)
        #expect(f.criteria.set.last! == nil, "cleared on stop")
        try await f.play(settings: settings, purpose: .pictureInPicture)
        #expect(f.engine.kind == .native)
        #expect(f.criteria.set.count == 3)
        #expect(f.criteria.set.last??.refreshRate == Float(23.976))
        f.session.stop()
        #expect(f.criteria.set.last! == nil)
        // Off: the window is told to keep its mode.
        try await f.play()
        #expect(f.criteria.set.count == 5)
        #expect(f.criteria.set.last! == nil)
        // Other platforms never touch the window.
        let mac = try Fixture()
        try await mac.play(settings: settings)
        mac.session.stop()
        #expect(mac.criteria.set.isEmpty)
    }

    // MARK: Commands and state

    @Test func commandsGoToTheEngineAndNeedOne() async throws {
        let f = try Fixture()
        #expect(throws: FlickError.playback(FlickCode.plrNotRunning.tag("The video engine is not running. Restart Flick."))) {
            try f.session.command(.togglePause)
        }
        try await f.play()
        try f.session.command(.seekAbsolute(ms: 5000))
        try f.session.command(.setVolume(80))
        #expect(f.engine.commands == [.seekAbsolute(ms: 5000), .setVolume(80)])
        f.session.applySettings(Settings())
        f.session.setPictureInPicture(true)
        #expect(f.engine.applies.count == 2)
        #expect(f.engine.applies.last?.pip == true)
        #expect(f.engine.applies.last?.playing == f.session.snapshot.decision?.audio)
        f.engine.timing = LiveTiming(positionSecs: 3)
        #expect(f.session.liveTiming()?.positionSecs == 3)
        await #expect(throws: FlickError.invalid(FlickCode.playNothing.tag("Nothing is playing."))) {
            f.session.stop()
            _ = try await f.session.reload(settings: Settings())
        }
        #expect(f.session.liveTiming() == nil)
        f.session.shutdown()
        #expect(f.engine.shutdowns == 1)
        #expect(f.session.engine == nil)
    }
}
