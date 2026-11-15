import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// Port of `DESK/crates/providers/jellyfin/src/playback.rs` and the playback methods of `provider.rs`.
@Suite struct JellyfinPlaybackTests {
    private static func fixture(_ name: String) throws -> Data { try JellyfinMapTests.fixture(name) }

    private static func response(_ name: String) throws -> (Int, [String: String], Data) {
        (200, ["Content-Type": "application/json"], try fixture(name))
    }

    private static func profile() -> ClientProfile {
        ClientProfile(
            name: "t", maxBitrate: 40_000_000, videoCodecs: [.h264, .hevc], audioCodecs: [.aac, .eac3],
            containers: ["mkv", "mp4"], subtitleFormats: [.srt], maxWidth: 3840, maxHeight: 2160, maxAudioChannels: 6
        )
    }

    private static func ref(_ p: JellyfinProvider, _ key: String = "m1") -> ItemRef { ItemRef(server: p.descriptor.id, key: key) }

    private static func body(_ request: URLRequest) throws -> [String: Any] {
        let data = try #require(request.httpBody)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func playbackInfoPostsTheDeviceProfileAndMapsThePolicy() async throws {
        let (p, session) = Stub.provider { _ in try Self.response("playback-info-refused") }
        let info = try await p.playbackInfo(Self.ref(p), profile: Self.profile())
        let request = try #require(session.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.route == "/Items/m1/PlaybackInfo")
        #expect(request.param("userId") == "u1")
        #expect(request.value(forHTTPHeaderField: "Authorization") == Stub.identity.header(token: "tok"))
        let body = try Self.body(request)
        #expect(body["UserId"] as? String == "u1")
        #expect(body["MaxStreamingBitrate"] as? Int == 40_000_000)
        #expect(body["EnableDirectPlay"] as? Bool == true)
        #expect(body["EnableTranscoding"] as? Bool == true)
        #expect(body["AutoOpenLiveStream"] as? Bool == true)
        #expect(body["StartTimeTicks"] is NSNull)
        let profile = try #require(body["DeviceProfile"] as? [String: Any])
        #expect(profile["Name"] as? String == "t")

        #expect(info.playSessionID == "sess-2")
        let offer = try #require(info.offers.first)
        #expect(offer.source.id == "src1")
        #expect(offer.policy == ServerPolicy(directPlayAllowed: false, directStreamAllowed: false, transcodeAllowed: true, serverReasons: ["ContainerNotSupported", "AudioCodecNotSupported"]))
    }

    @Test func notAllowedIsPlaybackDenied() async throws {
        let (p, _) = Stub.provider { _ in try Self.response("playback-info-not-allowed") }
        do {
            _ = try await p.playbackInfo(Self.ref(p), profile: Self.profile())
            Issue.record("expected an error")
        } catch let error as FlickError {
            guard case .forbidden(let text) = error else { Issue.record("wrong error \(error)"); return }
            #expect(text.contains(FlickCode.authPlaybackDenied.id))
            #expect(text.contains("The server does not allow this account to play media."))
        }
    }

    @Test func otherErrorCodesAreRefusedWithTheCode() async throws {
        let (p, _) = Stub.provider { _ in Stub.json(["ErrorCode": "NoCompatibleStream"]) }
        do {
            _ = try await p.playbackInfo(Self.ref(p), profile: Self.profile())
            Issue.record("expected an error")
        } catch let error as FlickError {
            guard case .playback(let text) = error else { Issue.record("wrong error \(error)"); return }
            #expect(text.contains(FlickCode.playRefused.id))
            #expect(text.contains("The server refused to start the playback (NoCompatibleStream)."))
        }
    }

    /// A server whose item detail carries the direct fixture's source.
    private static func directProvider() throws -> (provider: JellyfinProvider, session: StubSession) {
        let fixture = try JSONSerialization.jsonObject(with: fixture("playback-info-direct")) as? [String: Any] ?? [:]
        let item = try JSONSerialization.data(withJSONObject: ["Id": "m1", "Name": "Example Movie", "Type": "Movie", "MediaSources": fixture["MediaSources"] ?? []])
        return Stub.provider { request in
            request.route == "/Items/m1" ? (200, ["Content-Type": "application/json"], item) : Stub.empty(404)
        }
    }

    private static func request(_ p: JellyfinProvider, _ delivery: DeliveryRequest = .direct, start: Int = 0, audio: Int? = nil, subtitle: Int? = nil) -> StreamRequest {
        StreamRequest(item: ref(p), sourceID: "src1", playSessionID: "sess-1", delivery: delivery, audioIndex: audio, subtitleIndex: subtitle, startMs: start)
    }

    @Test func directStreamIsStaticWithSourceAndSessionAndNoTokenInTheURL() async throws {
        let (p, _) = try Self.directProvider()
        let target = try await p.stream(Self.request(p))
        #expect(target.url.path == "/Videos/m1/stream")
        let parts = try #require(URLComponents(url: target.url, resolvingAgainstBaseURL: false))
        let query = Dictionary(uniqueKeysWithValues: (parts.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(query == ["static": "true", "mediaSourceId": "src1", "PlaySessionId": "sess-1"])
        #expect(!target.url.absoluteString.contains("tok"))
        #expect(target.headers == ["Authorization": Stub.identity.header(token: "tok")])
    }

    @Test func tokenizedURLAddsApiKey() async throws {
        let (p, _) = try Self.directProvider()
        let target = try await p.stream(Self.request(p))
        let parts = try #require(URLComponents(url: target.tokenizedURL, resolvingAgainstBaseURL: false))
        #expect(parts.queryItems?.first { $0.name == "api_key" }?.value == "tok")
        #expect(parts.queryItems?.first { $0.name == "static" }?.value == "true")
        #expect(target.tokenizedURL.path == target.url.path)
    }

    @Test func externalSubtitlesUseTheDeliveryPathOrStreamSrt() async throws {
        let (p, _) = try Self.directProvider()
        let target = try await p.stream(Self.request(p))
        #expect(target.externalSubtitles.map(\.streamIndex) == [2, 3])
        #expect(target.externalSubtitles[0].url.absoluteString == "http://jf.test/Videos/m1/src1/Subtitles/2/0/Stream.vtt")
        #expect(target.externalSubtitles[0].language == "fra")
        #expect(target.externalSubtitles[1].url.absoluteString == "http://jf.test/Videos/m1/src1/Subtitles/3/0/Stream.srt")
        #expect(await p.subtitleFile(Self.ref(p), sourceID: "src1", index: 3)?.absoluteString == "http://jf.test/Videos/m1/src1/Subtitles/3/0/Stream.srt")
    }

    @Test func transcodeRenegotiatesWithoutDirectPlayAndUsesTranscodingUrl() async throws {
        let (p, session) = Stub.provider { _ in try Self.response("playback-info-transcode") }
        let delivery = DeliveryRequest.transcode(video: .h264, audio: nil, maxBitrate: 8_000_000, maxWidth: 1280, audioChannels: 2, burnSubtitle: nil)
        let target = try await p.stream(Self.request(p, delivery, start: 90_000, audio: 1, subtitle: 4))
        let body = try Self.body(try #require(session.requests.first))
        #expect(body["EnableDirectPlay"] as? Bool == false)
        #expect(body["EnableDirectStream"] as? Bool == false)
        #expect(body["AllowVideoStreamCopy"] as? Bool == false)
        #expect(body["AllowAudioStreamCopy"] as? Bool == true)
        #expect(body["StartTimeTicks"] as? Int == 900_000_000)
        #expect(body["SubtitleStreamIndex"] as? Int == 4)
        #expect(body["AudioStreamIndex"] as? Int == 1)
        #expect(body["MediaSourceId"] as? String == "src1")
        #expect(body["MaxStreamingBitrate"] as? Int == 8_000_000)
        let profile = try #require(body["DeviceProfile"] as? [String: Any])
        let transcoding = try #require((profile["TranscodingProfiles"] as? [[String: Any]])?.first)
        #expect(transcoding["Container"] as? String == "ts")
        #expect(transcoding["VideoCodec"] as? String == "h264")
        #expect(transcoding["MaxAudioChannels"] as? String == "2")

        #expect(target.url.absoluteString == "http://jf.test/videos/m1/master.m3u8?MediaSourceId=src1&PlaySessionId=sess-3&VideoCodec=h264")
        #expect(target.tokenizedURL.absoluteString.hasSuffix("&api_key=tok"))
        #expect(target.headers["Authorization"] != nil)
        #expect(target.externalSubtitles.isEmpty)

        // A remux keeps direct stream on and copies both streams.
        _ = try await p.stream(Self.request(p, .remux(container: "ts")))
        let remux = try Self.body(try #require(session.requests.last))
        #expect(remux["EnableDirectStream"] as? Bool == true)
        #expect(remux["AllowVideoStreamCopy"] as? Bool == true)
        #expect(remux["SubtitleStreamIndex"] is NSNull)
    }

    /// Jellyfin 10.9+ already puts `ApiKey=` in `TranscodingUrl`: no second
    /// key is appended, whatever the case of its name.
    @Test func tokenizedURLKeepsTheKeyTheServerAlreadyPutInIt() async throws {
        for name in ["ApiKey", "api_key", "APIKEY"] {
            let json = """
            {"PlaySessionId": "sess-3", "MediaSources": [{"Id": "src1", "Container": "mkv",
             "SupportsDirectPlay": false, "SupportsDirectStream": false, "SupportsTranscoding": true,
             "TranscodingUrl": "/videos/m1/master.m3u8?MediaSourceId=src1&\(name)=srv", "MediaStreams": []}]}
            """
            let (p, _) = Stub.provider { _ in (200, ["Content-Type": "application/json"], Data(json.utf8)) }
            let target = try await p.stream(Self.request(p, .remux(container: "ts")))
            let items = URLComponents(url: target.tokenizedURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let keys = items.filter { ["api_key", "apikey"].contains($0.name.lowercased()) }
            #expect(keys.map(\.value) == ["srv"], "\(name): \(keys)")
        }
    }

    @Test func missingTranscodingUrlIsNoStream() async throws {
        let (p, _) = Stub.provider { _ in try Self.response("playback-info-refused") }
        do {
            _ = try await p.stream(Self.request(p, .remux(container: "ts")))
            Issue.record("expected an error")
        } catch let error as FlickError {
            guard case .playback(let text) = error else { Issue.record("wrong error \(error)"); return }
            #expect(text.contains(FlickCode.playNoStream.id))
            #expect(text.contains("The server offered no way to stream this title ([\"ContainerNotSupported\", \"AudioCodecNotSupported\"]). Allow transcoding in Settings › Playback."))
        }
    }

    @Test func reportsHitTheRightEndpointWithTicks() async throws {
        let (p, session) = Stub.provider { _ in Stub.empty() }
        func report(_ kind: ReportKind, _ state: PlaybackState, subtitle: Int? = nil) -> PlaybackReport {
            PlaybackReport(kind: kind, item: Self.ref(p), sourceID: "src1", playSessionID: "sess-1", state: state, positionMs: 12_500, durationMs: 60_000, delivery: .directStream, audioIndex: 1, subtitleIndex: subtitle, volume: 80, muted: true)
        }
        try await p.report(report(.start, .playing))
        try await p.report(report(.progress, .playing, subtitle: 3))
        try await p.report(report(.progress, .paused))
        try await p.report(report(.stop, .stopped))
        #expect(session.requests.map(\.route) == ["/Sessions/Playing", "/Sessions/Playing/Progress", "/Sessions/Playing/Progress", "/Sessions/Playing/Stopped"])
        #expect(session.requests.allSatisfy { $0.httpMethod == "POST" })
        let bodies = try session.requests.map(Self.body)
        #expect(bodies[0]["PositionTicks"] as? Int == 125_000_000)
        #expect(bodies[0]["ItemId"] as? String == "m1")
        #expect(bodies[0]["MediaSourceId"] as? String == "src1")
        #expect(bodies[0]["PlaySessionId"] as? String == "sess-1")
        #expect(bodies[0]["PlayMethod"] as? String == "DirectStream")
        #expect(bodies[0]["VolumeLevel"] as? Int == 80)
        #expect(bodies[0]["IsMuted"] as? Bool == true)
        #expect(bodies[0]["CanSeek"] as? Bool == true)
        #expect(bodies[0]["SubtitleStreamIndex"] as? Int == -1)
        #expect(bodies[0]["EventName"] is NSNull)
        #expect(bodies[1]["EventName"] as? String == "timeupdate")
        #expect(bodies[1]["SubtitleStreamIndex"] as? Int == 3)
        #expect(bodies[1]["IsPaused"] as? Bool == false)
        #expect(bodies[2]["EventName"] as? String == "pause")
        #expect(bodies[2]["IsPaused"] as? Bool == true)
        #expect(bodies[3]["EventName"] is NSNull)
    }

    @Test func prerollsExcludeTheTitleItself() async throws {
        let (p, session) = Stub.provider { _ in Stub.json(["Items": [["Id": "m1", "Name": "Title", "Type": "Movie"], ["Id": "intro1", "Name": "Intro", "Type": "Video"]], "TotalRecordCount": 2]) }
        let rolls = try await p.prerolls(Self.ref(p))
        #expect(rolls.map(\.key) == ["intro1"])
        #expect(session.requests.first?.route == "/Users/u1/Items/m1/Intros")
    }
}
