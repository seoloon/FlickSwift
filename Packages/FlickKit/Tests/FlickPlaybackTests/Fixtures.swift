import Foundation
import FlickCore
import FlickPlayback

// Fixtures of `DESK/crates/playback/src/tests.rs`, same names and values.
// They mirror real hardware observed during the desktop's validation (S/PDIF
// accepting AC3+DTS only, HDMI monitor accepting nothing, HDR-capable display
// with HDR off). Platform strings (display id, decoder API, mpv device name)
// are the Apple ones; no assertion depends on them.

func display(_ hdr: HDRState) -> DisplayCapabilities {
    DisplayCapabilities(
        id: "1",
        name: "Test TV",
        isPrimary: true,
        width: 3840,
        height: 2160,
        refreshHz: 60.0,
        bitsPerColor: 10,
        hdr: hdr,
        bounds: Rect(x: 0, y: 0, width: 3840, height: 2160)
    )
}

func device(_ id: String, _ channels: Int, _ formats: [BitstreamFormat]) -> AudioDevice {
    AudioDevice(
        id: id,
        mpvName: "coreaudio/\(id)",
        name: id,
        connection: .hdmi,
        channels: channels,
        channelLayout: nil,
        sampleRate: 48_000,
        passthrough: .probed(formats: formats)
    )
}

func hw(_ codec: VideoCodec, _ depth: Int) -> HardwareDecoder {
    HardwareDecoder(codec: codec, profile: "test", maxBitDepth: depth, api: "videotoolbox")
}

func caps(_ hdr: HDRState, _ devices: [AudioDevice], os: OSKind = .macOS) -> CapabilityReport {
    CapabilityReport(
        system: SystemCapabilities(os: os, osVersion: "test", arch: "arm64", cpuThreads: 8),
        displays: [display(hdr)],
        audio: AudioCapabilities(devices: devices, defaultDevice: devices.first?.id),
        video: VideoCapabilities(
            hardwareDecoders: [hw(.h264, 8), hw(.hevc, 10), hw(.av1, 10)],
            hardwareProbeOK: true,
            softwareCodecs: [.h264, .hevc, .av1, .vp9]
        ),
        probedAt: Date(timeIntervalSince1970: 0)
    )
}

func hdrOn() -> HDRState {
    .active(maxLuminance: 1000.0, minLuminance: 0.05, maxFullFrameLuminance: 600.0)
}

func video(_ codec: VideoCodec, _ w: Int, _ h: Int, _ depth: Int, _ range: DynamicRange) -> VideoStream {
    VideoStream(index: 0, codec: codec, width: w, height: h, bitDepth: depth, frameRate: 23.976, range: range, isDefault: true)
}

func audio(_ index: Int, _ codec: AudioCodec, _ channels: Int, _ lang: String, _ spatial: SpatialAudio?) -> AudioStream {
    AudioStream(
        index: index,
        codec: codec,
        channels: channels,
        sampleRate: 48_000,
        spatial: spatial,
        language: lang,
        isDefault: index == 1,
        isCommentary: false
    )
}

func subtitle(_ index: Int, _ format: SubtitleFormat, _ lang: String, _ forced: Bool) -> SubtitleStream {
    SubtitleStream(index: index, format: format, language: lang, forced: forced)
}

func offer(_ video: VideoStream, _ audio: [AudioStream], _ subtitles: [SubtitleStream]) -> SourceOffer {
    SourceOffer(
        source: MediaSource(
            id: "src",
            container: "mkv",
            bitrate: 60_000_000,
            durationMs: 7_200_000,
            video: [video],
            audio: audio,
            subtitles: subtitles
        ),
        policy: .permissive
    )
}

func input(_ offer: SourceOffer, _ caps: CapabilityReport, _ settings: Settings, audio: TrackRequest = .auto, subtitle: TrackRequest = .auto, originalLanguage: String? = nil, engine: EngineContext = .desktopParity) -> DecisionInput {
    DecisionInput(offer: offer, caps: caps, displayID: nil, settings: settings, audio: audio, subtitle: subtitle, originalLanguage: originalLanguage, engine: engine)
}

func run(_ offer: SourceOffer, _ caps: CapabilityReport, _ settings: Settings) throws -> PlaybackDecision {
    try DecisionEngine.decide(input(offer, caps, settings))
}

func has(_ d: PlaybackDecision, _ code: String) -> Bool {
    d.reasons.contains { $0.code == code }
}

func passthroughOn() -> Settings {
    var s = Settings()
    s.audio.passthrough = true
    return s
}
