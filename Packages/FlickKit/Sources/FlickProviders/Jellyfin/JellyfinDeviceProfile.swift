import Foundation
import FlickCore

/// `DeviceProfile` generation. Port of `DESK/crates/providers/jellyfin/src/profile.rs`.
///
/// Jellyfin decides DirectPlay/DirectStream/Transcode by matching sources
/// against the profile the client sends. A browser-like profile is the #1
/// cause of needless transcoding; ours advertises everything the local
/// engine decodes and every HDR range it can render (passthrough or local
/// tone mapping), so the server only transcodes when *its* policy requires it.
/// Unused until playback negotiation (chantier 2).
public enum JellyfinDeviceProfile {
    private static func videoCodec(_ c: VideoCodec) -> String? {
        switch c {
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

    private static func audioCodecs(_ c: AudioCodec) -> [String] {
        switch c {
        case .aac: ["aac"]
        case .ac3: ["ac3"]
        case .eac3: ["eac3"]
        // Jellyfin reports DTS-HD as codec "dts" with a profile.
        case .dts, .dtsHD: ["dts", "dca"]
        case .trueHD: ["truehd", "mlp"]
        case .flac: ["flac"]
        case .alac: ["alac"]
        case .opus: ["opus"]
        case .vorbis: ["vorbis"]
        case .mp3: ["mp3", "mp2"]
        case .pcm: ["pcm_s16le", "pcm_s24le", "pcm_s32le", "pcm_f32le", "pcm_bluray", "pcm_dvd"]
        case .other: []
        }
    }

    private static func subtitleFormats(_ f: SubtitleFormat) -> [String] {
        switch f {
        case .srt: ["srt", "subrip"]
        case .ass: ["ass", "ssa"]
        case .webVTT: ["vtt"]
        case .pgs: ["pgssub", "pgs"]
        case .vobSub: ["dvdsub", "vobsub"]
        case .dvb: ["dvbsub"]
        case .other: []
        }
    }

    /// All `VideoRangeType`s we render: HDR ones via passthrough or tone mapping.
    private static let ranges = "SDR|HDR10|HDR10Plus|HLG|DOVI|DOVIWithHDR10|DOVIWithHLG|DOVIWithSDR|DOVIWithHDR10Plus|DOVIWithEL|DOVIWithELHDR10Plus"

    public static func make(_ p: ClientProfile) -> JSONValue {
        let video = p.videoCodecs.compactMap(videoCodec)
        let audio = p.audioCodecs.flatMap(audioCodecs)
        let bitmap: Set<String> = ["pgssub", "pgs", "dvdsub", "vobsub", "dvbsub"]
        let subtitleProfiles: [JSONValue] = p.subtitleFormats.flatMap(subtitleFormats).flatMap { f -> [JSONValue] in
            let embed: JSONValue = ["Format": .string(f), "Method": "Embed"]
            // Bitmap formats cannot be delivered as sidecar files by Jellyfin.
            return bitmap.contains(f) ? [embed] : [embed, ["Format": .string(f), "Method": "External"]]
        }
        let codecProfiles: [JSONValue] = ["hevc", "av1", "vp9"].filter(video.contains).map { c in
            [
                "Type": "Video",
                "Codec": .string(c),
                "Conditions": [["Condition": "EqualsAny", "Property": "VideoRangeType", "Value": .string(ranges), "IsRequired": false]],
            ]
        }
        let transcodeVideo = p.videoCodecs.contains(.hevc) ? "hevc,h264" : "h264"
        return [
            "Name": .string(p.name),
            "MaxStreamingBitrate": .int(p.maxBitrate ?? 1_000_000_000),
            "MaxStaticBitrate": 1_000_000_000,
            "MusicStreamingTranscodingBitrate": 384_000,
            "DirectPlayProfiles": [
                ["Container": .string(p.containers.joined(separator: ",")), "Type": "Video", "VideoCodec": .string(video.joined(separator: ",")), "AudioCodec": .string(audio.joined(separator: ","))],
                ["Container": "mp3,flac,aac,m4a,ogg,opus,wav,alac,dts,ac3,eac3,truehd", "Type": "Audio"],
            ],
            "TranscodingProfiles": [
                [
                    "Container": "ts", "Type": "Video", "Protocol": "hls", "Context": "Streaming",
                    "VideoCodec": .string(transcodeVideo), "AudioCodec": "aac,ac3,eac3",
                    "MaxAudioChannels": .string(String(p.maxAudioChannels)),
                    "MinSegments": 1, "BreakOnNonKeyFrames": true, "CopyTimestamps": false,
                ],
                ["Container": "mp3", "Type": "Audio", "Protocol": "http", "Context": "Streaming", "AudioCodec": "mp3"],
            ],
            "ContainerProfiles": [],
            "CodecProfiles": .array(codecProfiles),
            "SubtitleProfiles": .array(subtitleProfiles),
        ]
    }
}
