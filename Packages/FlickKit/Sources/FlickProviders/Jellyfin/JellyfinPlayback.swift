import Foundation
import FlickCore
import FlickNet

/// PlaybackInfo negotiation, stream URLs and progress reports.
/// Port of `DESK/crates/providers/jellyfin/src/playback.rs`.
extension JellyfinProvider {
    // MARK: Negotiation

    private func negotiate(_ item: String, _ body: PlaybackInfoRequest) async throws(FlickError) -> PlaybackInfoResponse {
        var request = request("POST", "Items/\(item)/PlaybackInfo", [("userId", descriptor.user.id)])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do { request.httpBody = try JSONEncoder().encode(body) } catch { throw .invalid("The playback request could not be built.") }
        let info: PlaybackInfoResponse = try await http.json(for: request)
        if let code = info.errorCode {
            // e.g. NotAllowed (parental control), NoCompatibleStream, RateLimitExceeded
            switch code {
            case "NotAllowed":
                throw .forbidden(FlickCode.authPlaybackDenied.tag("The server does not allow this account to play media."))
            default:
                throw .playback(FlickCode.playRefused.tag("The server refused to start the playback (\(code))."))
            }
        }
        return info
    }

    private func requestBody(profile: JSONValue, maxBitrate: Int?) -> PlaybackInfoRequest {
        PlaybackInfoRequest(userId: descriptor.user.id, maxStreamingBitrate: maxBitrate, deviceProfile: profile)
    }

    private static func policy(_ src: MediaSourceInfo) -> ServerPolicy {
        ServerPolicy(
            directPlayAllowed: src.supportsDirectPlay, directStreamAllowed: src.supportsDirectStream,
            transcodeAllowed: src.supportsTranscoding, serverReasons: src.transcodeReasons
        )
    }

    // MARK: PlaybackProvider

    public func playbackInfo(_ id: ItemRef, profile: ClientProfile) async throws -> PlaybackInfo {
        try checkServer(id)
        let body = requestBody(profile: JellyfinDeviceProfile.make(profile), maxBitrate: profile.maxBitrate)
        let info = try await negotiate(id.key, body)
        return PlaybackInfo(
            item: id,
            offers: info.mediaSources.map { SourceOffer(source: JellyfinMap.source($0), policy: Self.policy($0)) },
            playSessionID: info.playSessionId
        )
    }

    public func stream(_ request: StreamRequest) async throws -> StreamTarget {
        try checkServer(request.item)
        let headers = ["Authorization": identity.header(token: token)]
        switch request.delivery {
        case .direct:
            var query: Query = [("static", "true"), ("mediaSourceId", request.sourceID)]
            if let session = request.playSessionID { query.append(("PlaySessionId", session)) }
            let url = url("Videos/\(request.item.key)/stream", query)
            // Sidecar subtitle files are not in the container: side-load them.
            let item = try? await self.item(request.item)
            let externals = item?.sources.first { $0.id == request.sourceID }?.subtitles.filter(\.external) ?? []
            let subtitles = externals.map { s in
                let path = s.deliveryPath ?? "Videos/\(request.item.key)/\(request.sourceID)/Subtitles/\(s.index)/0/Stream.srt"
                return ExternalSubtitle(streamIndex: s.index, url: self.url(path), title: s.title, language: s.language)
            }
            return StreamTarget(url: url, headers: headers, tokenizedURL: tokenized(url), externalSubtitles: subtitles)

        case .remux, .transcode:
            let videoCopy: Bool, audioCopy: Bool
            let maxBitrate: Int?, maxWidth: Int?
            let wanted: (VideoCodec?, AudioCodec?, Int?)
            let remux: Bool
            switch request.delivery {
            case let .transcode(video, audio, bitrate, width, channels, _):
                (videoCopy, audioCopy, maxBitrate, maxWidth, wanted, remux) = (video == nil, audio == nil, bitrate, width, (video, audio, channels), false)
            default:
                (videoCopy, audioCopy, maxBitrate, maxWidth, wanted, remux) = (true, true, nil, nil, (nil, nil, nil), true)
            }
            let profile = Self.transcodeProfile(maxBitrate: maxBitrate, maxWidth: maxWidth, wanted: wanted)
            var body = requestBody(profile: JellyfinDeviceProfile.make(profile), maxBitrate: maxBitrate)
            body.enableDirectPlay = false
            body.enableDirectStream = remux
            body.allowVideoStreamCopy = videoCopy
            body.allowAudioStreamCopy = audioCopy
            body.mediaSourceId = request.sourceID
            body.audioStreamIndex = request.audioIndex
            body.subtitleStreamIndex = request.subtitleIndex
            body.startTimeTicks = request.startMs * JellyfinMap.ticksPerMs
            let info = try await negotiate(request.item.key, body)
            guard let source = info.mediaSources.first(where: { $0.id == request.sourceID }) ?? info.mediaSources.first else {
                throw FlickError.playback(FlickCode.playNoVersion.tag("The server returned no playable version of this title."))
            }
            guard let path = source.transcodingUrl else {
                let reasons = "[" + source.transcodeReasons.map { "\"\($0)\"" }.joined(separator: ", ") + "]"
                throw FlickError.playback(FlickCode.playNoStream.tag("The server offered no way to stream this title (\(reasons)). Allow transcoding in Settings › Playback."))
            }
            let url = url(path)
            return StreamTarget(url: url, headers: headers, tokenizedURL: tokenized(url))
        }
    }

    /// The same URL with `api_key=`, for players that cannot send headers
    /// (AVPlayer, AirPlay receivers). `Redact.tokens` masks the key. A URL
    /// that already has a key (Jellyfin 10.9+ puts `ApiKey=` in
    /// `TranscodingUrl`; names compare case-insensitively) is left as is.
    private func tokenized(_ url: URL) -> URL {
        let present = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains {
            let name = $0.name.lowercased()
            return name == "api_key" || name == "apikey"
        } ?? false
        return present ? url : url.appendingQuery([("api_key", token)])
    }

    /// Profile for transcode requests: the transcoding profile is what matters;
    /// direct play entries are irrelevant because direct play is disabled.
    /// `maxWidth` makes the server scale down (16:9 height implied). `wanted`
    /// narrows the output codecs and channels when the caller asks for specific
    /// ones (a receiver that only decodes H.264 and stereo AAC).
    static func transcodeProfile(maxBitrate: Int?, maxWidth: Int?, wanted: (video: VideoCodec?, audio: AudioCodec?, channels: Int?)) -> ClientProfile {
        let audio: [AudioCodec]
        switch wanted.audio {
        case .some(let a) where a == .aac || a == .ac3 || a == .eac3: audio = [a]
        default: audio = [.aac, .ac3, .eac3]
        }
        return ClientProfile(
            name: "Flick (transcode)",
            maxBitrate: maxBitrate,
            videoCodecs: wanted.video.map { [$0] } ?? [.hevc, .h264],
            audioCodecs: audio,
            containers: ["ts"],
            subtitleFormats: [.srt, .ass, .webVTT],
            maxWidth: maxWidth ?? 7680,
            maxHeight: maxWidth.map { $0 * 9 / 16 } ?? 4320,
            maxAudioChannels: wanted.channels ?? 8
        )
    }

    public func report(_ report: PlaybackReport) async throws {
        try checkServer(report.item)
        let eventName: String? = switch (report.kind, report.state) {
        case (.progress, .paused): "pause"
        case (.progress, _): "timeupdate"
        default: nil
        }
        let playMethod = switch report.delivery {
        case .directPlay: "DirectPlay"
        case .directStream: "DirectStream"
        case .transcode: "Transcode"
        }
        let body = PlaybackProgressInfo(
            itemId: report.item.key, mediaSourceId: report.sourceID, playSessionId: report.playSessionID,
            positionTicks: report.positionMs * JellyfinMap.ticksPerMs, isPaused: report.state == .paused,
            isMuted: report.muted, volumeLevel: report.volume,
            playMethod: playMethod,
            audioStreamIndex: report.audioIndex, subtitleStreamIndex: report.subtitleIndex ?? -1, eventName: eventName
        )
        let path = switch report.kind {
        case .start: "Sessions/Playing"
        case .progress: "Sessions/Playing/Progress"
        case .stop: "Sessions/Playing/Stopped"
        }
        var request = request("POST", path)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do { request.httpBody = try JSONEncoder().encode(body) } catch { throw FlickError.invalid("The report could not be built.") }
        _ = try await http.data(for: request)
    }

    public func subtitleFile(_ item: ItemRef, sourceID: String, index: Int) async -> URL? {
        url("Videos/\(item.key)/\(sourceID)/Subtitles/\(index)/0/Stream.srt")
    }

    // MARK: Segments and prerolls

    /// Intro/credits markers. Servers older than 10.10 have no segments API:
    /// no markers, not an error.
    public func markers(_ id: ItemRef) async throws -> [Marker] {
        try checkServer(id)
        do {
            let r: QueryResult<MediaSegmentDto> = try await get("MediaSegments/\(id.key)")
            return r.items.compactMap(JellyfinMap.marker)
        } catch .notFound {
            return []
        }
    }

    /// Intro providers (Cinema Mode, neXroll) answer here; a server without
    /// any returns an empty list.
    public func prerolls(_ id: ItemRef) async throws -> [ItemRef] {
        try checkServer(id)
        do {
            let r: QueryResult<BaseItemDto> = try await get("Users/\(descriptor.user.id)/Items/\(id.key)/Intros")
            return r.items.filter { $0.id != id.key }.map { ItemRef(server: server, key: $0.id) }
        } catch .notFound {
            return []
        }
    }
}
