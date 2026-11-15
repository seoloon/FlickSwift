import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// Port of `DESK/crates/providers/plex/src/playback.rs`.
@Suite struct PlexPlaybackTests {
    private static func json(_ name: String) throws -> (Int, [String: String], Data) {
        (200, ["Content-Type": "application/json"], try PlexMapTests.fixture(name))
    }

    private static func profile() -> ClientProfile {
        ClientProfile(
            name: "t", maxBitrate: nil, videoCodecs: [.hevc, .av1], audioCodecs: [.trueHD, .dtsHD],
            containers: ["mkv"], subtitleFormats: [.pgs], maxWidth: 7680, maxHeight: 4320, maxAudioChannels: 8
        )
    }

    private static func ref(_ p: PlexProvider, _ key: String = "300") -> ItemRef { ItemRef(server: p.descriptor.id, key: key) }

    /// The episode fixture for metadata, `decision` for the decision endpoint.
    private static func provider(decision: @escaping @Sendable (URLRequest) -> (Int, [String: String], Data)) -> (provider: PlexProvider, session: StubSession) {
        PlexStub.provider { request in
            if request.route == "/library/metadata/300" { return try Self.json("episode") }
            if request.route == "/video/:/transcode/universal/decision" { return decision(request) }
            return Stub.empty(204)
        }
    }

    private static func queryItems(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    private static func stream(
        _ p: PlexProvider, _ delivery: DeliveryRequest = .direct, source: String = "4000", session: String? = "sess-1",
        audio: Int? = nil, subtitle: Int? = nil, start: Int = 0
    ) -> StreamRequest {
        StreamRequest(item: ref(p), sourceID: source, playSessionID: session, delivery: delivery, audioIndex: audio, subtitleIndex: subtitle, startMs: start)
    }

    @Test func profileExtraDeclaresHDAudioAndChannels() {
        let e = PlexPlayback.profileExtra(Self.profile())
        #expect(e.contains("videoCodec=hevc,av1"))
        #expect(e.contains("truehd") && e.contains("dca-ma"))
        #expect(e.contains("name=audio.channels&value=8"))
        #expect(e.contains("container=mkv&videoCodec"))
    }

    @Test func decision1000IsDirectPlay() async throws {
        let (p, session) = Self.provider { _ in (try? Self.json("decision-direct")) ?? Stub.empty(500) }
        let info = try await p.playbackInfo(Self.ref(p), profile: Self.profile())
        let offer = try #require(info.offers.first)
        #expect(offer.source.id == "4000")
        #expect(offer.policy == ServerPolicy(directPlayAllowed: true, directStreamAllowed: true, transcodeAllowed: true, serverReasons: []))
        #expect(UUID(uuidString: try #require(info.playSessionID)) != nil)

        let request = try #require(session.requests(to: "/video/:/transcode/universal/decision").first)
        #expect(request.httpMethod == "GET")
        #expect(request.param("path") == "/library/metadata/300")
        #expect(request.param("mediaIndex") == "0")
        #expect(request.param("partIndex") == "0")
        #expect(request.param("protocol") == "http")
        #expect(request.param("directPlay") == "1")
        #expect(request.param("directStream") == "1")
        #expect(request.param("hasMDE") == "1")
        #expect(request.param("X-Plex-Client-Profile-Extra") == PlexPlayback.profileExtra(Self.profile()))
        #expect(request.value(forHTTPHeaderField: "X-Plex-Token") == "srv")
    }

    @Test func notDirectPlayKeepsTheServerReason() async throws {
        let (p, _) = Self.provider { _ in (try? Self.json("decision-transcode")) ?? Stub.empty(500) }
        let offer = try #require(try await p.playbackInfo(Self.ref(p), profile: Self.profile()).offers.first)
        #expect(!offer.policy.directPlayAllowed)
        #expect(offer.policy.transcodeAllowed)
        #expect(offer.policy.serverReasons == ["Direct play not available; Conversion OK.", "Direct play not available; Conversion OK."])
    }

    @Test func blockedDecisionCodesForbidStreamAndTranscode() async throws {
        let (p, _) = Self.provider { _ in (try? Self.json("decision-blocked")) ?? Stub.empty(500) }
        let offer = try #require(try await p.playbackInfo(Self.ref(p), profile: Self.profile()).offers.first)
        #expect(!offer.policy.directPlayAllowed)
        #expect(!offer.policy.directStreamAllowed)
        #expect(!offer.policy.transcodeAllowed)
        #expect(offer.policy.serverReasons.count == 3)
        #expect(offer.policy.serverReasons[0].hasPrefix("Conversion not allowed"))

        for code in [4000, 4001] {
            let (q, _) = Self.provider { _ in Stub.json(["MediaContainer": ["generalDecisionCode": code]]) }
            let blocked = try #require(try await q.playbackInfo(Self.ref(q), profile: Self.profile()).offers.first)
            #expect(!blocked.policy.directStreamAllowed && !blocked.policy.transcodeAllowed)
        }
        let (r, _) = Self.provider { _ in Stub.json(["MediaContainer": ["generalDecisionCode": 3000]]) }
        let open = try #require(try await r.playbackInfo(Self.ref(r), profile: Self.profile()).offers.first)
        #expect(open.policy.directStreamAllowed && open.policy.transcodeAllowed)
    }

    @Test func decisionEndpointFailureIsPermissiveWithAReason() async throws {
        let (p, _) = Self.provider { _ in Stub.empty(500) }
        let offer = try #require(try await p.playbackInfo(Self.ref(p), profile: Self.profile()).offers.first)
        #expect(offer.policy.directPlayAllowed && offer.policy.directStreamAllowed && offer.policy.transcodeAllowed)
        let reason = try #require(offer.policy.serverReasons.first)
        #expect(offer.policy.serverReasons.count == 1)
        #expect(reason.hasPrefix("decision endpoint unavailable: "))
        #expect(!reason.contains("srv"))
    }

    @Test func unauthorizedDecisionFails() async throws {
        let (p, _) = Self.provider { _ in Stub.empty(401) }
        let error = await thrownError { try await p.playbackInfo(Self.ref(p), profile: Self.profile()) }
        #expect(error == .unauthorized)
        let (q, _) = Self.provider { _ in Stub.empty(403) }
        let forbidden = await thrownError { try await q.playbackInfo(Self.ref(q), profile: Self.profile()) }
        guard case .forbidden = forbidden else { Issue.record("expected forbidden, got \(String(describing: forbidden))"); return }
    }

    @Test func directPlayUsesThePartKeyAndExternalSubtitleKeys() async throws {
        let (p, session) = Self.provider { _ in Stub.empty(500) }
        let target = try await p.stream(Self.stream(p))
        #expect(target.url.absoluteString == "http://pms.test/library/parts/5000/1712000000/file.mkv")
        #expect(target.headers == p.authHeaders())
        #expect(target.headers["X-Plex-Token"] == "srv")
        #expect(!target.url.absoluteString.contains("srv"))
        #expect(session.requests.allSatisfy { $0.httpMethod == "GET" })
        // Only the sidecar subtitle has a key; it has no index, so 10_000 + id.
        let subtitle = try #require(target.externalSubtitles.first)
        #expect(target.externalSubtitles.count == 1)
        #expect(subtitle.streamIndex == 10_077)
        #expect(subtitle.url.absoluteString == "http://pms.test/library/streams/77")
        #expect(subtitle.language == "en")
        #expect(subtitle.title == "English Forced (SRT External)")
    }

    @Test func transcodePersistsStreamSelectionThenStartsHLS() async throws {
        let (p, session) = Self.provider { _ in Stub.empty(500) }
        let delivery = DeliveryRequest.transcode(video: .h264, audio: nil, maxBitrate: 8_000_000, maxWidth: 1280, audioChannels: 2, burnSubtitle: 3)
        let target = try await p.stream(Self.stream(p, delivery, audio: 2, subtitle: 3, start: 90_500))

        let put = try #require(session.requests(to: "/library/parts/5000").first)
        #expect(put.httpMethod == "PUT")
        #expect(put.param("audioStreamID") == "3")
        #expect(put.param("subtitleStreamID") == "4")
        #expect(put.value(forHTTPHeaderField: "X-Plex-Token") == "srv")

        #expect(target.url.path == "/video/:/transcode/universal/start.m3u8")
        #expect(Self.queryItems(target.url) == [
            "path": "/library/metadata/300", "mediaIndex": "0", "partIndex": "0", "protocol": "hls", "fastSeek": "1",
            "directPlay": "0", "directStream": "0", "directStreamAudio": "1", "videoQuality": "100", "subtitles": "burn",
            "offset": "90", "session": "sess-1", "X-Plex-Session-Identifier": "sess-1",
            "maxVideoBitrate": "8000", "videoResolution": "1280x720",
        ])
        #expect(!target.url.absoluteString.contains("srv"))
        #expect(target.headers["X-Plex-Token"] == "srv")
    }

    @Test func remuxCopiesVideoAndSelectsNoSubtitleByDefault() async throws {
        let (p, session) = Self.provider { _ in Stub.empty(500) }
        let target = try await p.stream(Self.stream(p, .remux(container: "mpegts"), session: nil))
        let put = try #require(session.requests(to: "/library/parts/5000").first)
        #expect(put.param("audioStreamID") == nil)
        #expect(put.param("subtitleStreamID") == "0")
        let q = Self.queryItems(target.url)
        #expect(q["directStream"] == "1" && q["subtitles"] == "auto" && q["offset"] == "0")
        #expect(q["maxVideoBitrate"] == nil && q["videoResolution"] == nil)
        #expect(q["session"] != nil && q["session"] == q["X-Plex-Session-Identifier"])
    }

    @Test func versionGoneIsNotFound() async throws {
        let (p, session) = Self.provider { _ in Stub.empty(500) }
        let error = await thrownError { try await p.stream(Self.stream(p, .remux(container: "mpegts"), source: "9999")) }
        guard case .notFound(let text) = error else { Issue.record("wrong error \(String(describing: error))"); return }
        #expect(text.contains(FlickCode.playVersionGone.id))
        #expect(session.requests(to: "/library/parts/5000").isEmpty)
    }

    @Test func timelineStateMapping() async throws {
        let cases: [(ReportKind, PlaybackState, String)] = [
            (.start, .playing, "playing"), (.progress, .playing, "playing"), (.progress, .paused, "paused"),
            (.progress, .buffering, "buffering"), (.progress, .stopped, "stopped"),
            (.stop, .playing, "stopped"), (.stop, .paused, "stopped"),
        ]
        for (kind, state, expected) in cases {
            let (p, session) = Self.provider { _ in Stub.empty(500) }
            let report = PlaybackReport(
                kind: kind, item: Self.ref(p), sourceID: "4000", playSessionID: "sess-1", state: state,
                positionMs: 12_345, durationMs: 2_700_000, delivery: .directPlay
            )
            try await p.report(report)
            let request = try #require(session.requests.first)
            #expect(request.httpMethod == "GET")
            #expect(request.route == "/:/timeline")
            #expect(request.param("state") == expected, "\(kind) \(state)")
            #expect(request.param("ratingKey") == "300")
            #expect(request.param("key") == "/library/metadata/300")
            #expect(request.param("time") == "12345")
            #expect(request.param("hasMDE") == "1")
            #expect(request.param("duration") == "2700000")
            #expect(request.param("X-Plex-Session-Identifier") == "sess-1")
        }
        let (p, session) = Self.provider { _ in Stub.empty(204) }
        try await p.report(PlaybackReport(kind: .progress, item: Self.ref(p), sourceID: "4000", state: .playing, positionMs: 1, delivery: .directPlay))
        let bare = try #require(session.requests.first)
        #expect(bare.param("duration") == nil && bare.param("X-Plex-Session-Identifier") == nil)
    }

    @Test func tokenizedURLAddsXPlexToken() async throws {
        let (p, _) = Self.provider { _ in Stub.empty(500) }
        let target = try await p.stream(Self.stream(p))
        let query = Self.queryItems(target.tokenizedURL)
        #expect(query["X-Plex-Token"] == "srv")
        #expect(target.tokenizedURL.path == target.url.path)
        #expect(target.tokenizedURL.absoluteString.hasPrefix(target.url.absoluteString))

        let transcode = try await p.stream(Self.stream(p, .remux(container: "mpegts")))
        let q = Self.queryItems(transcode.tokenizedURL)
        #expect(q["X-Plex-Token"] == "srv" && q["protocol"] == "hls")
        #expect(transcode.tokenizedURL.absoluteString.components(separatedBy: "X-Plex-Token").count == 2)

        // A URL that already carries a token is not given a second one.
        let again = p.tokenized(target.tokenizedURL)
        #expect(again == target.tokenizedURL)
        #expect(again.absoluteString.components(separatedBy: "X-Plex-Token").count == 2)
    }
}
