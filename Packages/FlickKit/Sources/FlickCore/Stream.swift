import Foundation

// Technical description of media files: sources (files/versions) and their
// elementary streams. This is what the playback decision engine reasons on.

/// A codec name: a known unit case encodes as its lowercase name, `other`
/// as `{"other": name}` (serde's externally tagged enum).
private enum OtherKey: String, CodingKey { case other }

public enum VideoCodec: Hashable, Codable, Sendable {
    case h264, hevc, av1, vp9, vp8, mpeg2, mpeg4, vc1
    case other(String)

    private static let known: [(String, VideoCodec)] = [
        ("h264", .h264), ("hevc", .hevc), ("av1", .av1), ("vp9", .vp9),
        ("vp8", .vp8), ("mpeg2", .mpeg2), ("mpeg4", .mpeg4), ("vc1", .vc1),
    ]

    /// Parses the codec names used by FFmpeg, Jellyfin and Plex.
    public static func parse(_ s: String) -> VideoCodec {
        switch s.asciiLowercased() {
        case "h264", "avc", "avc1": .h264
        case "hevc", "h265", "hvc1", "hev1", "dvhe", "dvh1": .hevc
        case "av1", "av01": .av1
        case "vp9": .vp9
        case "vp8": .vp8
        case "mpeg2video", "mpeg2": .mpeg2
        case "mpeg4", "msmpeg4v3", "xvid", "divx": .mpeg4
        case "vc1", "wvc1": .vc1
        case let other: .other(other)
        }
    }

    public var label: String {
        switch self {
        case .h264: "H.264"
        case .hevc: "HEVC"
        case .av1: "AV1"
        case .vp9: "VP9"
        case .vp8: "VP8"
        case .mpeg2: "MPEG-2"
        case .mpeg4: "MPEG-4"
        case .vc1: "VC-1"
        case .other(let s): s
        }
    }

    public init(from decoder: any Decoder) throws {
        self = try decodeCodec(decoder, known: Self.known, other: VideoCodec.other)
    }

    public func encode(to encoder: any Encoder) throws {
        try encodeCodec(encoder, name: Self.known.first { $0.1 == self }?.0, other: { if case .other(let s) = self { s } else { nil } }())
    }
}

public enum AudioCodec: Hashable, Codable, Sendable {
    case aac, ac3, eac3, dts
    /// DTS-HD (High Resolution or Master Audio); core is plain DTS.
    case dtsHD
    case trueHD, flac, alac, opus, vorbis, mp3, pcm
    case other(String)

    private static let known: [(String, AudioCodec)] = [
        ("aac", .aac), ("ac3", .ac3), ("eac3", .eac3), ("dts", .dts), ("dtshd", .dtsHD), ("truehd", .trueHD),
        ("flac", .flac), ("alac", .alac), ("opus", .opus), ("vorbis", .vorbis), ("mp3", .mp3), ("pcm", .pcm),
    ]

    /// Parses a codec name plus optional profile (Jellyfin reports DTS-HD as
    /// codec `dts` + profile `DTS-HD MA`; Plex as `dca` + profile `ma`).
    public static func parse(_ codec: String, profile: String?) -> AudioCodec {
        let profile = (profile ?? "").asciiLowercased()
        switch codec.asciiLowercased() {
        case "aac": return .aac
        case "ac3", "a52": return .ac3
        case "eac3", "e-ac-3", "ec3": return .eac3
        case "dts", "dca":
            // Jellyfin: "DTS-HD MA", "DTS-HD HRA", "DTS:X", "DTS Express";
            // Plex: "ma", "hra", "x", "express".
            let hd = ["ma", "hra", "x", "express"].contains(profile)
                || ["dts-hd", "dts:x", "express"].contains { profile.contains($0) }
            return hd ? .dtsHD : .dts
        case "dtshd", "dts-hd": return .dtsHD
        case "truehd", "mlp": return .trueHD
        case "flac": return .flac
        case "alac": return .alac
        case "opus": return .opus
        case "vorbis": return .vorbis
        case "mp3", "mp2": return .mp3
        case let c where c.hasPrefix("pcm") || c == "lpcm": return .pcm
        case let other: return .other(other)
        }
    }

    public var label: String {
        switch self {
        case .aac: "AAC"
        case .ac3: "Dolby Digital"
        case .eac3: "Dolby Digital Plus"
        case .dts: "DTS"
        case .dtsHD: "DTS-HD"
        case .trueHD: "Dolby TrueHD"
        case .flac: "FLAC"
        case .alac: "ALAC"
        case .opus: "Opus"
        case .vorbis: "Vorbis"
        case .mp3: "MP3"
        case .pcm: "PCM"
        case .other(let s): s
        }
    }

    /// Codecs that can be carried as an IEC 61937 bitstream to an AV receiver.
    public var bitstreamFormat: BitstreamFormat? {
        switch self {
        case .ac3: .ac3
        case .eac3: .eac3
        case .dts: .dts
        case .dtsHD: .dtsHD
        case .trueHD: .trueHD
        default: nil
        }
    }

    public init(from decoder: any Decoder) throws {
        self = try decodeCodec(decoder, known: Self.known, other: AudioCodec.other)
    }

    public func encode(to encoder: any Encoder) throws {
        try encodeCodec(encoder, name: Self.known.first { $0.1 == self }?.0, other: { if case .other(let s) = self { s } else { nil } }())
    }
}

private func decodeCodec<C>(_ decoder: any Decoder, known: [(String, C)], other: (String) -> C) throws -> C {
    if let single = try? decoder.singleValueContainer(), let name = try? single.decode(String.self) {
        guard let codec = known.first(where: { $0.0 == name })?.1 else {
            throw DecodingError.dataCorruptedError(in: single, debugDescription: "unknown codec `\(name)`")
        }
        return codec
    }
    let keyed = try decoder.container(keyedBy: OtherKey.self)
    return other(try keyed.decode(String.self, forKey: .other))
}

private func encodeCodec(_ encoder: any Encoder, name: String?, other: String?) throws {
    if let name {
        var single = encoder.singleValueContainer()
        try single.encode(name)
    } else {
        var keyed = encoder.container(keyedBy: OtherKey.self)
        try keyed.encode(other ?? "", forKey: .other)
    }
}

/// Compressed formats that can be sent untouched ("bitstreamed") over
/// S/PDIF or HDMI. Names match mpv's `--audio-spdif` values.
public enum BitstreamFormat: String, Hashable, Comparable, Codable, Sendable, CaseIterable {
    case ac3
    case eac3
    case dts
    case dtsHD = "dts-hd"
    case trueHD = "truehd"

    /// Every format, in the desktop's order.
    public static let all: [BitstreamFormat] = allCases

    /// Value for mpv's `--audio-spdif`.
    public var mpvName: String { rawValue }

    /// S/PDIF (IEC 60958) only has the bandwidth for AC3 and DTS core.
    /// E-AC3 needs 4x rate and DTS-HD/TrueHD need HDMI HBR (8ch @ 192 kHz).
    public var fitsSPDIF: Bool {
        self == .ac3 || self == .dts
    }

    public static func < (lhs: BitstreamFormat, rhs: BitstreamFormat) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

/// Object-based / immersive audio carried inside a codec.
public enum SpatialAudio: String, Hashable, Codable, Sendable {
    /// Atmos in TrueHD or in E-AC3 (JOC). Only reproducible via bitstream to
    /// an Atmos-capable receiver; local decoding yields the channel bed only.
    case dolbyAtmos = "dolby-atmos"
    /// DTS:X inside DTS-HD MA. Same constraint as Atmos.
    case dtsX = "dts-x"
}

public enum DolbyVisionCompat: String, Hashable, Codable, Sendable {
    /// Profile 5: IPTPQc2, no fallback layer. Wrong colours if not reshaped.
    case none
    /// Profile 8.1 / 7: HDR10-compatible base layer.
    case hdr10
    /// Profile 8.2: SDR-compatible base layer.
    case sdr
    /// Profile 8.4: HLG-compatible base layer.
    case hlg
}

/// Tagged by `kind` (`{"kind":"dolby-vision","profile":8,…}`), like the desktop.
public enum DynamicRange: Hashable, Codable, Sendable {
    case sdr
    case hdr10
    case hdr10Plus
    case hlg
    /// `enhancementLayer`: profile 7 enhancement layer present (FEL/MEL).
    case dolbyVision(profile: Int?, compat: DolbyVisionCompat, enhancementLayer: Bool)
    case unknown

    public var isHDR: Bool {
        switch self {
        case .sdr, .unknown: false
        default: true
        }
    }

    public var label: String {
        switch self {
        case .sdr: "SDR"
        case .hdr10: "HDR10"
        case .hdr10Plus: "HDR10+"
        case .hlg: "HLG"
        case .dolbyVision: "Dolby Vision"
        case .unknown: "Unknown"
        }
    }

    /// Parses Jellyfin's `VideoRangeType`.
    public static func fromJellyfinRangeType(_ s: String) -> DynamicRange {
        func dv(_ compat: DolbyVisionCompat, _ el: Bool) -> DynamicRange {
            .dolbyVision(profile: nil, compat: compat, enhancementLayer: el)
        }
        switch s {
        case "SDR": return .sdr
        case "HDR10": return .hdr10
        case "HDR10Plus": return .hdr10Plus
        case "HLG": return .hlg
        case "DOVI": return dv(.none, false)
        case "DOVIWithHDR10", "DOVIWithHDR10Plus": return dv(.hdr10, false)
        case "DOVIWithSDR": return dv(.sdr, false)
        case "DOVIWithHLG": return dv(.hlg, false)
        case "DOVIWithEL", "DOVIWithELHDR10Plus": return dv(.hdr10, true)
        default: return .unknown
        }
    }

    private enum CodingKeys: String, CodingKey { case kind, profile, compat, enhancementLayer }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "sdr": self = .sdr
        case "hdr10": self = .hdr10
        case "hdr10-plus": self = .hdr10Plus
        case "hlg": self = .hlg
        case "dolby-vision":
            self = .dolbyVision(
                profile: try c.decodeIfPresent(Int.self, forKey: .profile),
                compat: try c.decode(DolbyVisionCompat.self, forKey: .compat),
                enhancementLayer: try c.decode(Bool.self, forKey: .enhancementLayer)
            )
        case "unknown": self = .unknown
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "unknown dynamic range `\(other)`")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .sdr: try c.encode("sdr", forKey: .kind)
        case .hdr10: try c.encode("hdr10", forKey: .kind)
        case .hdr10Plus: try c.encode("hdr10-plus", forKey: .kind)
        case .hlg: try c.encode("hlg", forKey: .kind)
        case .unknown: try c.encode("unknown", forKey: .kind)
        case let .dolbyVision(profile, compat, enhancementLayer):
            try c.encode("dolby-vision", forKey: .kind)
            try c.encode(profile, forKey: .profile)
            try c.encode(compat, forKey: .compat)
            try c.encode(enhancementLayer, forKey: .enhancementLayer)
        }
    }
}

public struct VideoStream: Hashable, Codable, Sendable {
    public var index: Int
    public var codec: VideoCodec
    public var profile: String?
    public var level: Double?
    public var width: Int
    public var height: Int
    public var bitDepth: Int?
    public var frameRate: Double?
    public var bitrate: Int?
    public var range: DynamicRange
    public var interlaced: Bool
    public var title: String?
    public var isDefault: Bool

    public init(index: Int, codec: VideoCodec, profile: String? = nil, level: Double? = nil, width: Int, height: Int, bitDepth: Int? = nil, frameRate: Double? = nil, bitrate: Int? = nil, range: DynamicRange, interlaced: Bool = false, title: String? = nil, isDefault: Bool = false) {
        self.index = index
        self.codec = codec
        self.profile = profile
        self.level = level
        self.width = width
        self.height = height
        self.bitDepth = bitDepth
        self.frameRate = frameRate
        self.bitrate = bitrate
        self.range = range
        self.interlaced = interlaced
        self.title = title
        self.isDefault = isDefault
    }

    /// Human resolution class ("4K", "1080p"...), based on width so that
    /// scope (2.39:1) encodes are not misclassified.
    public var resolutionLabel: String {
        let (w, h) = (width, height)
        if w >= 7000 { return "8K" }
        if w >= 3200 || h >= 2000 { return "4K" }
        if w >= 2200 || h >= 1300 { return "1440p" }
        if w >= 1700 || h >= 1000 { return "1080p" }
        if w >= 1100 || h >= 700 { return "720p" }
        return "SD"
    }
}

public struct AudioStream: Hashable, Codable, Sendable {
    public var index: Int
    public var codec: AudioCodec
    public var profile: String?
    public var channels: Int
    public var channelLayout: String?
    public var sampleRate: Int?
    public var bitrate: Int?
    public var spatial: SpatialAudio?
    public var language: String?
    public var title: String?
    public var isDefault: Bool
    public var isCommentary: Bool

    public init(index: Int, codec: AudioCodec, profile: String? = nil, channels: Int, channelLayout: String? = nil, sampleRate: Int? = nil, bitrate: Int? = nil, spatial: SpatialAudio? = nil, language: String? = nil, title: String? = nil, isDefault: Bool = false, isCommentary: Bool = false) {
        self.index = index
        self.codec = codec
        self.profile = profile
        self.channels = channels
        self.channelLayout = channelLayout
        self.sampleRate = sampleRate
        self.bitrate = bitrate
        self.spatial = spatial
        self.language = language
        self.title = title
        self.isDefault = isDefault
        self.isCommentary = isCommentary
    }

    public var channelsLabel: String {
        switch channels {
        case 1: "Mono"
        case 2: "Stereo"
        case 3: "2.1"
        case 6: "5.1"
        case 7: "6.1"
        case 8: "7.1"
        case let n: "\(n)ch"
        }
    }
}

public enum SubtitleFormat: String, Hashable, Codable, Sendable {
    /// Text formats rendered locally.
    case srt
    case ass
    case webVTT = "webvtt"
    /// Bitmap formats (Blu-ray PGS, DVD VobSub, DVB).
    case pgs
    case vobSub = "vobsub"
    case dvb
    case other

    public static func parse(_ s: String) -> SubtitleFormat {
        switch s.asciiLowercased() {
        case "srt", "subrip": .srt
        case "ass", "ssa": .ass
        case "vtt", "webvtt": .webVTT
        case "pgs", "pgssub", "hdmv_pgs_subtitle": .pgs
        case "vobsub", "dvdsub", "dvd_subtitle": .vobSub
        case "dvbsub", "dvb_subtitle": .dvb
        default: .other
        }
    }

    public var isBitmap: Bool {
        self == .pgs || self == .vobSub || self == .dvb
    }
}

public struct SubtitleStream: Hashable, Codable, Sendable {
    public var index: Int
    public var format: SubtitleFormat
    public var language: String?
    public var title: String?
    public var forced: Bool
    public var hearingImpaired: Bool
    public var isDefault: Bool
    /// Sidecar file served separately by the server (not muxed in the container).
    public var external: Bool
    /// Provider-internal path used to fetch an external subtitle. Never encoded.
    public var deliveryPath: String? = nil

    enum CodingKeys: String, CodingKey {
        case index, format, language, title, forced, hearingImpaired, isDefault, external
    }

    public init(index: Int, format: SubtitleFormat, language: String? = nil, title: String? = nil, forced: Bool = false, hearingImpaired: Bool = false, isDefault: Bool = false, external: Bool = false, deliveryPath: String? = nil) {
        self.index = index
        self.format = format
        self.language = language
        self.title = title
        self.forced = forced
        self.hearingImpaired = hearingImpaired
        self.isDefault = isDefault
        self.external = external
        self.deliveryPath = deliveryPath
    }
}

/// One playable version of an item (a file, or one "version" of a movie).
public struct MediaSource: Hashable, Codable, Sendable {
    public var id: String
    public var name: String?
    public var container: String?
    public var sizeBytes: Int?
    public var bitrate: Int?
    public var durationMs: Int?
    public var video: [VideoStream]
    public var audio: [AudioStream]
    public var subtitles: [SubtitleStream]

    public init(id: String, name: String? = nil, container: String? = nil, sizeBytes: Int? = nil, bitrate: Int? = nil, durationMs: Int? = nil, video: [VideoStream] = [], audio: [AudioStream] = [], subtitles: [SubtitleStream] = []) {
        self.id = id
        self.name = name
        self.container = container
        self.sizeBytes = sizeBytes
        self.bitrate = bitrate
        self.durationMs = durationMs
        self.video = video
        self.audio = audio
        self.subtitles = subtitles
    }

    public var primaryVideo: VideoStream? {
        video.first { $0.isDefault } ?? video.first
    }

    public var defaultAudio: AudioStream? {
        audio.first { $0.isDefault } ?? audio.first
    }
}
