/// Stable reason codes (`DecisionReason.code`). The UI maps them to
/// localized, user-friendly text and the Technical Details page shows them
/// raw. Port of `DESK/crates/playback/src/reasons.rs`, plus the engine step's.
public enum ReasonCode {
    public static let directPlay = "direct-play"
    public static let directStream = "direct-stream"
    public static let serverReason = "server-reason"
    public static let serverForcedTranscode = "server-forced-transcode"
    public static let noDelivery = "no-delivery"
    public static let bitrateLimit = "bitrate-limit"
    public static let transcodeNoHwdecPolicy = "transcode-no-hwdec-policy"

    public static let videoCodecUnsupported = "video-codec-unsupported"
    public static let hwdec = "hwdec"
    public static let swdec = "swdec"
    public static let hwdecDisabled = "hwdec-disabled"
    public static let hwdecUnknown = "hwdec-unknown"

    public static let hdrPassthrough = "hdr-passthrough"
    public static let hdrTonemap = "hdr-tonemap"
    public static let dvReshape = "dv-reshape"
    public static let dvFELIgnored = "dv-fel-ignored"

    public static let audioCodecUnsupported = "audio-codec-unsupported"
    public static let audioDeviceUnknown = "audio-device-unknown"
    public static let bitstream = "bitstream"
    public static let bitstreamDTSCore = "bitstream-dts-core"
    public static let ac3Reencode = "ac3-reencode"
    public static let bitstreamUnavailable = "bitstream-unavailable"
    public static let spatialNeedsBitstream = "spatial-needs-bitstream"
    public static let spatialLost = "spatial-lost"
    public static let downmix = "downmix"
    public static let pcm = "pcm"

    public static let subtitleLocal = "subtitle-local"
    public static let subtitleBurnIn = "subtitle-burn-in"

    // Engine choice step (Apple addition, D4 / D7).
    public static let engineMPV = "engine-mpv"
    public static let engineAlwaysMPV = "engine-always-mpv"
    public static let engineNativeDV = "engine-native-dv"
    public static let engineNativeHDR = "engine-native-hdr"
    public static let engineNativeAtmos = "engine-native-atmos"
    public static let engineNativePiP = "engine-native-pip"
    public static let engineNativeAirPlay = "engine-native-airplay"
    public static let engineNativeIneligible = "engine-native-ineligible"
    public static let airPlayServerHLS = "airplay-server-hls"
    public static let nativeAudioSystem = "native-audio-system"

    // Runtime reconciliation (`DESK/crates/player/src/reconcile.rs`).
    public static let metadataMismatch = "metadata-mismatch"
    public static let hwdecFallback = "hwdec-fallback"
    public static let bitstreamRuntimeFailure = "bitstream-runtime-failure"
    /// The system player failed while playing; the title went on in mpv
    /// (`FlickCode.plrNative`). Apple addition.
    public static let nativeFailed = "native-failed"
}
