import Foundation

// Playback contracts between providers, the decision engine and the player.
// Port of `DESK/crates/core/src/playback.rs`; JSON keeps the desktop's tags
// (`type` for delivery, `mode` for the output plans) in camelCase.

/// Server-side view of a source: what the server allows for this user/network.
public struct ServerPolicy: Hashable, Codable, Sendable {
    public var directPlayAllowed: Bool
    public var directStreamAllowed: Bool
    public var transcodeAllowed: Bool
    /// Raw reasons reported by the server when it would not direct play.
    public var serverReasons: [String]

    public init(directPlayAllowed: Bool, directStreamAllowed: Bool, transcodeAllowed: Bool, serverReasons: [String] = []) {
        self.directPlayAllowed = directPlayAllowed
        self.directStreamAllowed = directStreamAllowed
        self.transcodeAllowed = transcodeAllowed
        self.serverReasons = serverReasons
    }

    public static let permissive = ServerPolicy(directPlayAllowed: true, directStreamAllowed: true, transcodeAllowed: true)
}

public struct SourceOffer: Hashable, Codable, Sendable {
    public var source: MediaSource
    public var policy: ServerPolicy

    public init(source: MediaSource, policy: ServerPolicy) {
        self.source = source
        self.policy = policy
    }
}

public struct PlaybackInfo: Hashable, Codable, Sendable {
    public var item: ItemRef
    public var offers: [SourceOffer]
    /// Session id the server wants echoed back in reports (Jellyfin).
    public var playSessionID: String?

    public init(item: ItemRef, offers: [SourceOffer], playSessionID: String? = nil) {
        self.item = item
        self.offers = offers
        self.playSessionID = playSessionID
    }
}

/// How bytes travel from the server. Tagged by `type`
/// (`{"type":"transcode","video":"hevc",…}`), like the desktop.
public enum DeliveryRequest: Hashable, Codable, Sendable {
    /// Original file, untouched.
    case direct
    /// Streams copied into another container (no re-encode).
    case remux(container: String)
    /// Server re-encodes. `nil` fields are copied. `burnSubtitle` burns that
    /// subtitle stream into the video (only when unavoidable).
    case transcode(video: VideoCodec?, audio: AudioCodec?, maxBitrate: Int?, maxWidth: Int?, audioChannels: Int?, burnSubtitle: Int?)

    private enum CodingKeys: String, CodingKey {
        case type, container, video, audio, maxBitrate, maxWidth, audioChannels, burnSubtitle
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "direct": self = .direct
        case "remux": self = .remux(container: try c.decode(String.self, forKey: .container))
        case "transcode":
            self = .transcode(
                video: try c.decodeIfPresent(VideoCodec.self, forKey: .video),
                audio: try c.decodeIfPresent(AudioCodec.self, forKey: .audio),
                maxBitrate: try c.decodeIfPresent(Int.self, forKey: .maxBitrate),
                maxWidth: try c.decodeIfPresent(Int.self, forKey: .maxWidth),
                audioChannels: try c.decodeIfPresent(Int.self, forKey: .audioChannels),
                burnSubtitle: try c.decodeIfPresent(Int.self, forKey: .burnSubtitle)
            )
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown delivery `\(other)`")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .direct:
            try c.encode("direct", forKey: .type)
        case .remux(let container):
            try c.encode("remux", forKey: .type)
            try c.encode(container, forKey: .container)
        case let .transcode(video, audio, maxBitrate, maxWidth, audioChannels, burnSubtitle):
            try c.encode("transcode", forKey: .type)
            try c.encode(video, forKey: .video)
            try c.encode(audio, forKey: .audio)
            try c.encode(maxBitrate, forKey: .maxBitrate)
            try c.encode(maxWidth, forKey: .maxWidth)
            try c.encode(audioChannels, forKey: .audioChannels)
            try c.encode(burnSubtitle, forKey: .burnSubtitle)
        }
    }
}

public struct StreamRequest: Hashable, Codable, Sendable {
    public var item: ItemRef
    public var sourceID: String
    public var playSessionID: String?
    public var delivery: DeliveryRequest
    public var audioIndex: Int?
    public var subtitleIndex: Int?
    public var startMs: Int

    public init(item: ItemRef, sourceID: String, playSessionID: String? = nil, delivery: DeliveryRequest, audioIndex: Int? = nil, subtitleIndex: Int? = nil, startMs: Int = 0) {
        self.item = item
        self.sourceID = sourceID
        self.playSessionID = playSessionID
        self.delivery = delivery
        self.audioIndex = audioIndex
        self.subtitleIndex = subtitleIndex
        self.startMs = startMs
    }
}

/// A URL the player can open. mpv keeps `headers` (auth stays out of the URL);
/// AVPlayer and AirPlay receivers cannot send headers, so they use
/// `tokenizedURL` (`api_key=` / `X-Plex-Token=`, both masked by `Redact.tokens`).
public struct StreamTarget: Hashable, Codable, Sendable {
    public var url: URL
    public var headers: [String: String]
    public var tokenizedURL: URL
    /// External subtitle files to side-load (`sub-add`).
    public var externalSubtitles: [ExternalSubtitle]

    public init(url: URL, headers: [String: String] = [:], tokenizedURL: URL? = nil, externalSubtitles: [ExternalSubtitle] = []) {
        self.url = url
        self.headers = headers
        self.tokenizedURL = tokenizedURL ?? url
        self.externalSubtitles = externalSubtitles
    }
}

public struct ExternalSubtitle: Hashable, Codable, Sendable {
    public var streamIndex: Int
    public var url: URL
    public var title: String?
    public var language: String?

    public init(streamIndex: Int, url: URL, title: String? = nil, language: String? = nil) {
        self.streamIndex = streamIndex
        self.url = url
        self.title = title
        self.language = language
    }
}

public enum PlaybackState: String, Hashable, Codable, Sendable {
    case playing, paused, buffering, stopped
}

public enum ReportKind: String, Hashable, Codable, Sendable {
    case start, progress, stop
}

public enum DeliveryKind: String, Hashable, Codable, Sendable {
    case directPlay, directStream, transcode
}

/// Progress report sent to the server (resume point, "now playing", scrobble).
public struct PlaybackReport: Hashable, Codable, Sendable {
    public var kind: ReportKind
    public var item: ItemRef
    public var sourceID: String
    public var playSessionID: String?
    public var state: PlaybackState
    public var positionMs: Int
    public var durationMs: Int?
    public var delivery: DeliveryKind
    public var audioIndex: Int?
    public var subtitleIndex: Int?
    public var volume: Int
    public var muted: Bool

    public init(kind: ReportKind, item: ItemRef, sourceID: String, playSessionID: String? = nil, state: PlaybackState, positionMs: Int, durationMs: Int? = nil, delivery: DeliveryKind, audioIndex: Int? = nil, subtitleIndex: Int? = nil, volume: Int = 100, muted: Bool = false) {
        self.kind = kind
        self.item = item
        self.sourceID = sourceID
        self.playSessionID = playSessionID
        self.state = state
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.delivery = delivery
        self.audioIndex = audioIndex
        self.subtitleIndex = subtitleIndex
        self.volume = volume
        self.muted = muted
    }
}

// MARK: - Decision (output of the decision engine, shown in the tech overlay)

/// User-facing summary of the strategy.
public enum StrategyLabel: String, Hashable, Codable, Sendable {
    /// File played untouched; local output needs no conversion.
    case directPlay
    /// Server remuxes (container change only).
    case directStream
    /// File played untouched but converted locally (tone-map, downmix, audio decode instead of bitstream).
    case localDecode
    /// Server re-encodes.
    case serverTranscode
}

/// Tagged by `mode`; the tone-map case is `toneMapToSdr`, as on the desktop.
public enum VideoOutputPlan: Hashable, Codable, Sendable {
    /// SDR content to an SDR (or HDR-composited) output.
    case sdr
    /// HDR metadata signalled to an HDR-active display.
    case hdrPassthrough(format: String)
    /// HDR content tone-mapped for an SDR display.
    case toneMapToSDR(reason: String)
    /// Dolby Vision RPU applied locally, output as HDR10/PQ or SDR. This is
    /// *not* Dolby Vision signalling to the display.
    case dolbyVisionReshape(output: String)
    /// Server re-encodes; output depends on server capabilities.
    case serverDetermined

    private enum CodingKeys: String, CodingKey { case mode, format, reason, output }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .mode) {
        case "sdr": self = .sdr
        case "hdrPassthrough": self = .hdrPassthrough(format: try c.decode(String.self, forKey: .format))
        case "toneMapToSdr": self = .toneMapToSDR(reason: try c.decode(String.self, forKey: .reason))
        case "dolbyVisionReshape": self = .dolbyVisionReshape(output: try c.decode(String.self, forKey: .output))
        case "serverDetermined": self = .serverDetermined
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .mode, in: c, debugDescription: "unknown video plan `\(other)`")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .sdr: try c.encode("sdr", forKey: .mode)
        case .hdrPassthrough(let format):
            try c.encode("hdrPassthrough", forKey: .mode)
            try c.encode(format, forKey: .format)
        case .toneMapToSDR(let reason):
            try c.encode("toneMapToSdr", forKey: .mode)
            try c.encode(reason, forKey: .reason)
        case .dolbyVisionReshape(let output):
            try c.encode("dolbyVisionReshape", forKey: .mode)
            try c.encode(output, forKey: .output)
        case .serverDetermined: try c.encode("serverDetermined", forKey: .mode)
        }
    }
}

/// Tagged by `mode`.
public enum AudioOutputPlan: Hashable, Codable, Sendable {
    /// Compressed bitstream sent to the receiver: the source track untouched,
    /// or (`reencoded`) multichannel PCM encoded to AC3 for S/PDIF (lossy).
    case bitstream(format: BitstreamFormat, device: String, reencoded: Bool)
    /// Decoded to PCM locally.
    case pcm(sourceChannels: Int, outputChannels: Int, downmix: Bool, spatialLost: Bool)
    case serverDetermined
    case none

    private enum CodingKeys: String, CodingKey { case mode, format, device, reencoded, sourceChannels, outputChannels, downmix, spatialLost }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .mode) {
        case "bitstream":
            self = .bitstream(
                format: try c.decode(BitstreamFormat.self, forKey: .format),
                device: try c.decode(String.self, forKey: .device),
                reencoded: try c.decode(Bool.self, forKey: .reencoded)
            )
        case "pcm":
            self = .pcm(
                sourceChannels: try c.decode(Int.self, forKey: .sourceChannels),
                outputChannels: try c.decode(Int.self, forKey: .outputChannels),
                downmix: try c.decode(Bool.self, forKey: .downmix),
                spatialLost: try c.decode(Bool.self, forKey: .spatialLost)
            )
        case "serverDetermined": self = .serverDetermined
        case "none": self = .none
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .mode, in: c, debugDescription: "unknown audio plan `\(other)`")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .bitstream(format, device, reencoded):
            try c.encode("bitstream", forKey: .mode)
            try c.encode(format, forKey: .format)
            try c.encode(device, forKey: .device)
            try c.encode(reencoded, forKey: .reencoded)
        case let .pcm(sourceChannels, outputChannels, downmix, spatialLost):
            try c.encode("pcm", forKey: .mode)
            try c.encode(sourceChannels, forKey: .sourceChannels)
            try c.encode(outputChannels, forKey: .outputChannels)
            try c.encode(downmix, forKey: .downmix)
            try c.encode(spatialLost, forKey: .spatialLost)
        case .serverDetermined: try c.encode("serverDetermined", forKey: .mode)
        case .none: try c.encode("none", forKey: .mode)
        }
    }
}

/// Tagged by `mode`.
public enum SubtitlePlan: Hashable, Codable, Sendable {
    case none
    /// Rendered locally over the video.
    case local(index: Int, external: Bool)
    /// Burned by the server (forces a video transcode).
    case burnIn(index: Int)

    private enum CodingKeys: String, CodingKey { case mode, index, external }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .mode) {
        case "none": self = .none
        case "local": self = .local(index: try c.decode(Int.self, forKey: .index), external: try c.decode(Bool.self, forKey: .external))
        case "burnIn": self = .burnIn(index: try c.decode(Int.self, forKey: .index))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .mode, in: c, debugDescription: "unknown subtitle plan `\(other)`")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .none: try c.encode("none", forKey: .mode)
        case let .local(index, external):
            try c.encode("local", forKey: .mode)
            try c.encode(index, forKey: .index)
            try c.encode(external, forKey: .external)
        case .burnIn(let index):
            try c.encode("burnIn", forKey: .mode)
            try c.encode(index, forKey: .index)
        }
    }
}

public enum ReasonSeverity: String, Hashable, Codable, Sendable {
    case info, degraded, blocking
}

/// One explainable step of the decision, shown in diagnostics.
public struct DecisionReason: Hashable, Codable, Sendable {
    public var code: String
    public var severity: ReasonSeverity
    public var message: String

    public init(code: String, severity: ReasonSeverity, message: String) {
        self.code = code
        self.severity = severity
        self.message = message
    }
}

/// Which playback engine the decision runs on (Apple addition).
public enum EngineKind: String, Hashable, Codable, Sendable {
    case mpv, native
}

public struct PlaybackDecision: Hashable, Codable, Sendable {
    public var label: StrategyLabel
    public var sourceID: String
    public var delivery: DeliveryRequest
    public var videoStream: Int?
    public var audioStream: Int?
    public var video: VideoOutputPlan
    public var audio: AudioOutputPlan
    public var subtitles: SubtitlePlan
    /// Whether video decoding is expected to be hardware-accelerated.
    public var hardwareDecode: Bool?
    public var engine: EngineKind
    public var reasons: [DecisionReason]

    public init(label: StrategyLabel, sourceID: String, delivery: DeliveryRequest, videoStream: Int? = nil, audioStream: Int? = nil, video: VideoOutputPlan, audio: AudioOutputPlan, subtitles: SubtitlePlan, hardwareDecode: Bool? = nil, engine: EngineKind = .mpv, reasons: [DecisionReason] = []) {
        self.label = label
        self.sourceID = sourceID
        self.delivery = delivery
        self.videoStream = videoStream
        self.audioStream = audioStream
        self.video = video
        self.audio = audio
        self.subtitles = subtitles
        self.hardwareDecode = hardwareDecode
        self.engine = engine
        self.reasons = reasons
    }
}
