import FlickCore

/// The client profile sent to servers so they never transcode "because they
/// do not know this client". It advertises what the *engine* decodes (FFmpeg
/// inside MPVKit), not what the GPU accelerates: CPU decoding is still local
/// playback, and the policy for "too heavy without GPU" lives in `decide`.
/// Port of `DESK/crates/playback/src/profile.rs`.
public enum ClientProfiles {
    public static let containers = [
        "mkv", "webm", "mp4", "m4v", "mov", "ts", "mpegts", "m2ts", "avi", "flv", "wmv", "asf", "ogg", "ogv", "3gp", "mpg", "mpeg", "vob",
    ]

    public static func make(caps: CapabilityReport, settings: Settings) -> ClientProfile {
        ClientProfile(
            name: "Flick (MPVKit)",
            maxBitrate: settings.playback.maxBitrate,
            videoCodecs: caps.video.softwareCodecs,
            audioCodecs: [.aac, .ac3, .eac3, .dts, .dtsHD, .trueHD, .flac, .alac, .opus, .vorbis, .mp3, .pcm],
            containers: containers,
            subtitleFormats: [.srt, .ass, .webVTT, .pgs, .vobSub, .dvb],
            maxWidth: 7680,
            maxHeight: 4320,
            // Decoding handles any layout up to 7.1; the output stage downmixes
            // locally, so the server must not downmix on our behalf.
            maxAudioChannels: 8
        )
    }
}
