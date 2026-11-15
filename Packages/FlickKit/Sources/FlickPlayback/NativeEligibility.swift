import FlickCore

// D3: AVPlayer only takes what it opens as is. Apple addition, no desktop
// counterpart. The server is never asked to remux a file to make it
// eligible; only AirPlay makes the server work (D7, `EngineChoice`).

/// Why a decision cannot run on the system player.
public struct NativeIneligible: Error, Hashable, Sendable {
    /// The cause as a sentence: "DTS audio is not supported by the system player".
    public var message: String
    /// The same cause as a phrase that follows what the system player would
    /// have brought: "in MKV", "with DTS audio" ("Dolby Vision in MKV: …").
    public var context: String

    public init(message: String, context: String) {
        self.message = message
        self.context = context
    }
}

public enum NativeEligibility {
    static let containers: Set<String> = ["mp4", "m4v", "mov"]
    static let videoCodecs: Set<VideoCodec> = [.h264, .hevc]
    static let audioCodecs: Set<AudioCodec> = [.aac, .ac3, .eac3]

    /// D3, checked in this order (the first failure is reported):
    /// - container `mp4` / `m4v` / `mov` played as is, or an HLS stream made by
    ///   the server (`remux` to `hls`, or any transcode: both providers
    ///   transcode to HLS);
    /// - video H.264 or HEVC, after the delivery (a transcode's codec);
    /// - audio AAC, AC3 or E-AC3, after the delivery;
    /// - chosen subtitle: none, burned in by the server, or text embedded in
    ///   an MP4 played as is.
    public static func check(source: MediaSource, decision: PlaybackDecision) -> Result<Void, NativeIneligible> {
        let delivery = decision.delivery

        switch delivery {
        case .direct:
            if !isMP4Family(source.container) { return .failure(container(source.container)) }
        case .remux(let c):
            if c.lowercased() != "hls" && !isMP4Family(c) { return .failure(container(c)) }
        case .transcode:
            break
        }

        if let v = effectiveVideoCodec(source: source, decision: decision), !videoCodecs.contains(v) {
            return .failure(NativeIneligible(message: "\(v.label) video is not supported by the system player", context: "with \(v.label) video"))
        }
        if let a = effectiveAudioCodec(source: source, decision: decision), !audioCodecs.contains(a) {
            return .failure(NativeIneligible(message: "\(a.label) audio is not supported by the system player", context: "with \(a.label) audio"))
        }

        if case let .local(index, external) = decision.subtitles {
            let stream = source.subtitles.first { $0.index == index }
            let format = stream?.format ?? .other
            let name = label(format)
            if format.isBitmap || format == .ass {
                return .failure(NativeIneligible(message: "\(name) subtitles are not supported by the system player", context: "with \(name) subtitles"))
            }
            // The stream's own flag: a transcode side-loads embedded text
            // too (`external` in the plan), but that is a server stream.
            if stream?.external == true {
                return .failure(NativeIneligible(message: "External \(name) subtitles are not supported by the system player", context: "with external \(name) subtitles"))
            }
            if external || delivery != .direct {
                return .failure(NativeIneligible(message: "\(name) subtitles of a server stream are not supported by the system player", context: "with \(name) subtitles of a server stream"))
            }
        }
        return .success(())
    }

    /// Video codec the player receives: a transcode's target, else the source's.
    static func effectiveVideoCodec(source: MediaSource, decision: PlaybackDecision) -> VideoCodec? {
        if case .transcode(.some(let v), _, _, _, _, _) = decision.delivery { return v }
        return decision.videoStream.flatMap { i in source.video.first { $0.index == i } }?.codec
    }

    /// Audio codec the player receives: a transcode's target, else the source's.
    static func effectiveAudioCodec(source: MediaSource, decision: PlaybackDecision) -> AudioCodec? {
        if case .transcode(_, .some(let a), _, _, _, _) = decision.delivery { return a }
        return decision.audioStream.flatMap { i in source.audio.first { $0.index == i } }?.codec
    }

    /// Jellyfin may report the probe's list (`mov,mp4,m4a,3gp,3g2,mj2`).
    private static func isMP4Family(_ container: String?) -> Bool {
        guard let container else { return false }
        return container.lowercased().split(separator: ",").contains { containers.contains(String($0)) }
    }

    private static func container(_ container: String?) -> NativeIneligible {
        guard let name = container?.split(separator: ",").first.map({ $0.uppercased() }), !name.isEmpty else {
            return NativeIneligible(message: "An unknown container is not supported by the system player", context: "in an unknown container")
        }
        return NativeIneligible(message: "\(name) container is not supported by the system player", context: "in \(name)")
    }

    private static func label(_ format: SubtitleFormat) -> String {
        switch format {
        case .srt: "SRT"
        case .ass: "ASS"
        case .webVTT: "WebVTT"
        case .pgs: "PGS"
        case .vobSub: "VobSub"
        case .dvb: "DVB"
        case .other: "Text"
        }
    }
}
