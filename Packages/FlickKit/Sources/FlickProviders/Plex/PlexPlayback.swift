import Foundation
import FlickCore
import FlickNet

/// Decision, direct part URLs, universal transcoder and timeline reports.
/// Port of `DESK/crates/providers/plex/src/playback.rs`.
enum PlexPlayback {
    /// `X-Plex-Client-Profile-Extra` declaring what we direct-play. Plex's
    /// "Generic" base profile is conservative; without this the server would
    /// transcode HEVC/TrueHD/DTS for no reason.
    static func profileExtra(_ p: ClientProfile) -> String {
        let video = p.videoCodecs.compactMap { codec -> String? in
            switch codec {
            case .h264: "h264"
            case .hevc: "hevc"
            case .av1: "av1"
            case .vp9: "vp9"
            case .vp8: "vp8"
            case .mpeg2: "mpeg2video"
            case .mpeg4: "mpeg4"
            case .vc1: "vc1"
            case .other: nil
            }
        }
        let audio = p.audioCodecs.flatMap { codec -> [String] in
            switch codec {
            case .aac: ["aac"]
            case .ac3: ["ac3"]
            case .eac3: ["eac3"]
            case .dts, .dtsHD: ["dca", "dca-ma"]
            case .trueHD: ["truehd"]
            case .flac: ["flac"]
            case .alac: ["alac"]
            case .opus: ["opus"]
            case .vorbis: ["vorbis"]
            case .mp3: ["mp3"]
            case .pcm: ["pcm"]
            case .other: []
            }
        }
        return "add-direct-play-profile(type=videoProfile&container=\(p.containers.joined(separator: ","))&videoCodec=\(video.joined(separator: ","))&audioCodec=\(audio.joined(separator: ","))&subtitleCodec=*)"
            + "+add-transcode-target(type=videoProfile&context=streaming&protocol=hls&container=mpegts&videoCodec=hevc,h264&audioCodec=aac,ac3,eac3)"
            + "+add-limitation(scope=videoAudioCodec&scopeName=*&type=upperBound&name=audio.channels&value=\(p.maxAudioChannels))"
    }

    /// Plex selects streams by its own stream id; we address them by index.
    static func streamID(_ media: PlexMedia, index: Int?, type: Int) -> Int? {
        guard let index else { return nil }
        return media.parts.first?.streams.first { $0.streamType == type && $0.index == index }?.id
    }

    static func timelineState(_ r: PlaybackReport) -> String {
        if r.kind == .stop || r.state == .stopped { return "stopped" }
        switch r.state {
        case .paused: return "paused"
        case .buffering: return "buffering"
        default: return "playing"
        }
    }
}

extension PlexProvider: PlaybackProvider {
    private func decision(_ item: String, mediaIndex: Int, extra: String) async throws(FlickError) -> PlexDecision {
        let q: Query = [
            ("path", "/library/metadata/\(item)"), ("mediaIndex", String(mediaIndex)), ("partIndex", "0"),
            ("protocol", "http"), ("directPlay", "1"), ("directStream", "1"), ("hasMDE", "1"),
            ("X-Plex-Client-Profile-Extra", extra),
        ]
        let envelope: PlexEnvelope<PlexDecision> = try await get("video/:/transcode/universal/decision", q)
        return envelope.container
    }

    public func playbackInfo(_ id: ItemRef, profile: ClientProfile) async throws -> PlaybackInfo {
        try checkServer(id)
        let m = try await metadata(id.key)
        let extra = PlexPlayback.profileExtra(profile)
        var offers: [SourceOffer] = []
        for (i, media) in m.media.enumerated() {
            let policy: ServerPolicy
            do {
                let d = try await decision(id.key, mediaIndex: i, extra: extra)
                // 1000 = direct play OK. Anything else carries a server reason
                // (e.g. remote bitrate limits, Plex Pass requirement for remote).
                let direct = d.directPlay
                let reasons = [d.generalDecisionText, d.directPlayDecisionText, d.transcodeDecisionText, d.mdeDecisionText]
                    .compactMap { $0 }
                    .filter { !direct || !$0.contains("Direct play OK") }
                let blocked = d.generalDecisionCode.map { (2000..<3000).contains($0) || $0 >= 4000 } ?? false
                policy = ServerPolicy(directPlayAllowed: direct, directStreamAllowed: !blocked, transcodeAllowed: !blocked, serverReasons: reasons)
            } catch .unauthorized {
                throw FlickError.unauthorized
            } catch .forbidden(let text) {
                throw FlickError.forbidden(text)
            } catch {
                if Task.isCancelled { throw CancellationError() }
                var permissive = ServerPolicy.permissive
                permissive.serverReasons.append("decision endpoint unavailable: \(error.message)")
                policy = permissive
            }
            offers.append(SourceOffer(source: PlexMap.source(media), policy: policy))
        }
        return PlaybackInfo(item: id, offers: offers, playSessionID: UUID().uuidString.lowercased())
    }

    public func stream(_ request: StreamRequest) async throws -> StreamTarget {
        try checkServer(request.item)
        let m = try await metadata(request.item.key)
        guard let mediaIndex = m.media.firstIndex(where: { String($0.id) == request.sourceID }) else {
            throw FlickError.notFound(FlickCode.playVersionGone.tag("This version of the title is no longer on the server. Reopen the title and choose a version again."))
        }
        let media = m.media[mediaIndex]
        guard let part = media.parts.first else {
            throw FlickError.playback(FlickCode.playNoPart.tag("The Plex server lists no playable file for this title. Rescan the library on the server."))
        }
        let headers = authHeaders()
        switch request.delivery {
        case .direct:
            let subtitles = part.streams.filter { $0.streamType == 3 }.compactMap { s -> ExternalSubtitle? in
                guard let key = s.key else { return nil }
                return ExternalSubtitle(
                    streamIndex: s.index ?? 10_000 + s.id, url: url(key),
                    title: s.title ?? s.displayTitle, language: s.languageTag ?? s.languageCode
                )
            }
            let direct = url(part.key)
            return StreamTarget(url: direct, headers: headers, tokenizedURL: tokenized(direct), externalSubtitles: subtitles)

        case .remux, .transcode:
            // Stream selection for the transcoder is persisted on the part.
            var selection: Query = []
            if let audio = PlexPlayback.streamID(media, index: request.audioIndex, type: 2) {
                selection.append(("audioStreamID", String(audio)))
            }
            let subtitle = PlexPlayback.streamID(media, index: request.subtitleIndex, type: 3)
            selection.append(("subtitleStreamID", subtitle.map(String.init) ?? "0"))
            try await sendEmpty("PUT", "library/parts/\(part.id)", selection)

            var burn = false, copyVideo = true
            var maxKbps: Int?, maxWidth: Int?
            if case let .transcode(video, _, bitrate, width, _, burnSubtitle) = request.delivery {
                (burn, maxKbps, maxWidth, copyVideo) = (burnSubtitle != nil, bitrate.map { $0 / 1000 }, width, video == nil)
            }
            let session = request.playSessionID ?? UUID().uuidString.lowercased()
            var q: Query = [
                ("path", "/library/metadata/\(request.item.key)"), ("mediaIndex", String(mediaIndex)), ("partIndex", "0"),
                ("protocol", "hls"), ("fastSeek", "1"), ("directPlay", "0"), ("directStream", copyVideo ? "1" : "0"),
                ("directStreamAudio", "1"), ("videoQuality", "100"), ("subtitles", burn ? "burn" : "auto"),
                ("offset", String(request.startMs / 1000)), ("session", session), ("X-Plex-Session-Identifier", session),
            ]
            if let maxKbps { q.append(("maxVideoBitrate", String(maxKbps))) }
            // Without a target resolution Plex keeps the source size and
            // spends the capped bitrate on a starved 4K picture.
            if let maxWidth { q.append(("videoResolution", "\(maxWidth)x\(maxWidth * 9 / 16)")) }
            let start = url("video/:/transcode/universal/start.m3u8", q)
            return StreamTarget(url: start, headers: headers, tokenizedURL: tokenized(start))
        }
    }

    public func report(_ report: PlaybackReport) async throws {
        try checkServer(report.item)
        var q: Query = [
            ("ratingKey", report.item.key), ("key", "/library/metadata/\(report.item.key)"),
            ("state", PlexPlayback.timelineState(report)), ("time", String(report.positionMs)), ("hasMDE", "1"),
        ]
        if let duration = report.durationMs { q.append(("duration", String(duration))) }
        if let session = report.playSessionID { q.append(("X-Plex-Session-Identifier", session)) }
        try await sendEmpty("GET", ":/timeline", q)
    }
}
