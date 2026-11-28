import Foundation

// User settings. One struct, persisted as JSON by FlickStorage, edited by the
// Settings screens, consumed by the decision engine and the player.
//
// Every field has a default so older settings files keep loading: a missing
// (or null) key keeps the default, at every level, like the desktop's
// `#[serde(default)]`. JSON keys are the desktop's.

public struct Settings: Hashable, Codable, Sendable {
    public var general = GeneralSettings()
    public var appearance = AppearanceSettings()
    public var playback = PlaybackSettings()
    public var audio = AudioSettings()
    public var video = VideoSettings()
    public var subtitles = SubtitleSettings()
    public var network = NetworkSettings()
    public var cache = CacheSettings()
    public var controller = ControllerSettings()
    public var notifications = NotificationSettings()
    public var privacy = PrivacySettings()
    public var flickSync = FlickSyncSettings()
    public var downloads = DownloadSettings()
    public var advanced = AdvancedSettings()

    public init() {}

    enum CodingKeys: String, CodingKey {
        case general, appearance, playback, audio, video, subtitles, network, cache, controller, notifications, privacy, downloads, advanced
        case flickSync = "flicksync"
    }

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&general, .general)
        try c.fill(&appearance, .appearance)
        try c.fill(&playback, .playback)
        try c.fill(&audio, .audio)
        try c.fill(&video, .video)
        try c.fill(&subtitles, .subtitles)
        try c.fill(&network, .network)
        try c.fill(&cache, .cache)
        try c.fill(&controller, .controller)
        try c.fill(&notifications, .notifications)
        try c.fill(&privacy, .privacy)
        try c.fill(&flickSync, .flickSync)
        try c.fill(&downloads, .downloads)
        try c.fill(&advanced, .advanced)
    }
}

public struct GeneralSettings: Hashable, Codable, Sendable {
    /// BCP-47 UI language; `nil` follows the OS.
    public var language: String? = nil
    public var startInMaxiFrame = false
    /// Look for a new release at launch and offer to install it.
    public var checkForUpdates = true

    public init() {}

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&language, .language)
        try c.fill(&startInMaxiFrame, .startInMaxiFrame)
        try c.fill(&checkForUpdates, .checkForUpdates)
    }
}

public enum Density: String, Hashable, Codable, Sendable, CaseIterable {
    case compact, comfortable
}

public struct AppearanceSettings: Hashable, Codable, Sendable {
    /// Accent colour as `#rrggbb`.
    public var accent = "#e8b04b"
    /// 0 = no motion (also honoured from the OS "reduce motion"), 1 = full.
    public var animationIntensity = 1.0
    /// Strength of the adaptive artwork background, 0...1.
    public var backgroundIntensity = 0.6
    public var blur = true
    public var density = Density.comfortable

    public init() {}

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&accent, .accent)
        try c.fill(&animationIntensity, .animationIntensity)
        try c.fill(&backgroundIntensity, .backgroundIntensity)
        try c.fill(&blur, .blur)
        try c.fill(&density, .density)
    }
}

public enum ResumeBehavior: String, Hashable, Codable, Sendable, CaseIterable {
    case ask, resume, startOver
}

public enum SkipMode: String, Hashable, Codable, Sendable, CaseIterable {
    case off
    /// Show a "Skip" button while the marker is active.
    case button
    /// Skip automatically (with a short toast).
    case auto
}

/// Which engine plays a title (spec §4.2): the system player when it can, or mpv always.
public enum PlayerEngineChoice: String, Hashable, Codable, Sendable, CaseIterable {
    case automatic
    case alwaysMPV = "alwaysMpv"
}

public struct PlaybackSettings: Hashable, Codable, Sendable {
    /// Upper bound for streaming bitrate (bits/s). `nil` = original quality.
    public var maxBitrate: Int? = nil
    /// Allow the server to remux when it refuses direct play.
    public var allowDirectStream = true
    /// Allow server transcoding at all. When false, unplayable = error.
    public var allowTranscode = true
    /// Prefer a server transcode over CPU decoding when the GPU cannot decode
    /// a source at or above this height (e.g. 2160 on a weak device).
    public var transcodeWithoutHwdecMinHeight: Int? = nil
    public var resume = ResumeBehavior.ask
    public var autoplayNext = true
    public var autoplayCountdownSecs = 5
    /// Take the window fullscreen when a playback starts.
    public var fullscreenOnPlay = false
    public var skipIntro = SkipMode.button
    public var skipCredits = SkipMode.button
    /// Progress report interval to the server.
    public var reportIntervalSecs = 10
    public var preferredAudioLanguages: [String] = []
    public var playerEngine = PlayerEngineChoice.automatic

    public init() {}

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&maxBitrate, .maxBitrate)
        try c.fill(&allowDirectStream, .allowDirectStream)
        try c.fill(&allowTranscode, .allowTranscode)
        try c.fill(&transcodeWithoutHwdecMinHeight, .transcodeWithoutHwdecMinHeight)
        try c.fill(&resume, .resume)
        try c.fill(&autoplayNext, .autoplayNext)
        try c.fill(&autoplayCountdownSecs, .autoplayCountdownSecs)
        try c.fill(&fullscreenOnPlay, .fullscreenOnPlay)
        try c.fill(&skipIntro, .skipIntro)
        try c.fill(&skipCredits, .skipCredits)
        try c.fill(&reportIntervalSecs, .reportIntervalSecs)
        try c.fill(&preferredAudioLanguages, .preferredAudioLanguages)
        try c.fill(&playerEngine, .playerEngine)
    }
}

/// Widest picture worth sending at a bitrate, so a capped transcode drops
/// resolution instead of starving a 4K picture. Thresholds follow common
/// real-time encoder ladders (H.264/HEVC): ≈ 25 Mb/s for 4K, 6 for 1080p,
/// 3 for 720p, 1.5 for 480p. `nil` = no reason to downscale.
public func maxWidthForBitrate(_ bitsPerSec: Int) -> Int? {
    switch bitsPerSec {
    case 25_000_000...: nil
    case 6_000_000...: 1920
    case 3_000_000...: 1280
    case 1_500_000...: 854
    default: 640
    }
}

public enum ChannelOverride: String, Hashable, Codable, Sendable, CaseIterable {
    /// Follow the OS speaker configuration.
    case auto
    case stereo
    case surround51
    case surround71

    public var channels: Int? {
        switch self {
        case .auto: nil
        case .stereo: 2
        case .surround51: 6
        case .surround71: 8
        }
    }
}

public enum Normalization: String, Hashable, Codable, Sendable, CaseIterable {
    case off
    /// Dynamic range compression for night listening.
    case nightMode
    /// EBU R128 loudness normalisation.
    case loudness
}

public struct AudioSettings: Hashable, Codable, Sendable {
    /// Output device id; `nil` = OS default device.
    public var device: String? = nil
    public var channels = ChannelOverride.auto
    /// Master switch for bitstreaming.
    public var passthrough = false
    /// Formats the user allows to bitstream (intersected with the probe).
    public var passthroughFormats = BitstreamFormat.all
    /// Exclusive mode for PCM too (bit-perfect, blocks other apps).
    public var exclusive = false
    public var normalization = Normalization.off
    /// Encode multichannel PCM to AC3 for S/PDIF receivers (lossy).
    public var ac3Reencode = false
    public var volume = 100
    /// Amplify beyond 100 % (quiet mixes, laptop speakers). Decoded audio only:
    /// bitstreamed tracks reach the receiver untouched.
    public var volumeBoost = false
    /// Gain while boosting, in percent of the original level (110...300).
    public var volumeBoostPercent = 150

    public init() {}

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&device, .device)
        try c.fill(&channels, .channels)
        try c.fill(&passthrough, .passthrough)
        try c.fill(&passthroughFormats, .passthroughFormats)
        try c.fill(&exclusive, .exclusive)
        try c.fill(&normalization, .normalization)
        try c.fill(&ac3Reencode, .ac3Reencode)
        try c.fill(&volume, .volume)
        try c.fill(&volumeBoost, .volumeBoost)
        try c.fill(&volumeBoostPercent, .volumeBoostPercent)
    }
}

public enum HardwareDecoding: String, Hashable, Codable, Sendable, CaseIterable {
    /// Whitelisted hardware decoders, CPU fallback.
    case auto
    case off
}

public enum HDRMode: String, Hashable, Codable, Sendable, CaseIterable {
    /// HDR passthrough when the display is in HDR mode, tone-map otherwise.
    case auto
    /// Always tone-map to SDR.
    case forceSDR = "forceSdr"
}

public enum ToneMapping: String, Hashable, Codable, Sendable, CaseIterable {
    case auto, bt2390, spline, hable, mobius, clip

    public var mpvName: String {
        switch self {
        case .auto: "auto"
        case .bt2390: "bt.2390"
        case .spline: "spline"
        case .hable: "hable"
        case .mobius: "mobius"
        case .clip: "clip"
        }
    }
}

public enum Deinterlace: String, Hashable, Codable, Sendable, CaseIterable {
    case auto, on, off
}

public enum FrameSync: String, Hashable, Codable, Sendable, CaseIterable {
    /// Audio clock master (mpv default), occasional frame drop/repeat.
    case audio
    /// Resample audio to the display refresh for judder-free motion.
    case displayResample
}

public struct VideoSettings: Hashable, Codable, Sendable {
    /// Display limits offered, in lines. The last one means "no limit".
    public static let maxResolutions = [360, 480, 720, 1080, 1440, 2160]

    public var hardwareDecoding = HardwareDecoding.auto
    public var hdr = HDRMode.auto
    public var toneMapping = ToneMapping.auto
    /// Per-scene peak detection for tone mapping (costs GPU time).
    public var hdrPeakDetection = true
    public var deinterlace = Deinterlace.auto
    public var frameSync = FrameSync.audio
    /// Motion interpolation (requires display-resample).
    public var interpolation = false
    /// Tallest picture the player draws, in lines (360...2160). Client-side
    /// only: the download is untouched, the picture is scaled down before
    /// display to spare the GPU. 2160 = no limit.
    public var maxResolution = VideoSettings.maxResolutions[VideoSettings.maxResolutions.count - 1]
    /// Switch the display's frame rate and dynamic range to the title's (spec §4.2).
    public var matchDisplay = false

    public init() {}

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&hardwareDecoding, .hardwareDecoding)
        try c.fill(&hdr, .hdr)
        try c.fill(&toneMapping, .toneMapping)
        try c.fill(&hdrPeakDetection, .hdrPeakDetection)
        try c.fill(&deinterlace, .deinterlace)
        try c.fill(&frameSync, .frameSync)
        try c.fill(&interpolation, .interpolation)
        try c.fill(&maxResolution, .maxResolution)
        try c.fill(&matchDisplay, .matchDisplay)
    }
}

public enum SubtitleMode: String, Hashable, Codable, Sendable, CaseIterable {
    case off
    /// Only forced tracks (signs/foreign dialogue).
    case forcedOnly
    /// Forced tracks, plus full subtitles when audio is not in a preferred language.
    case smart
    case always
}

public struct SubtitleSettings: Hashable, Codable, Sendable {
    public var mode = SubtitleMode.smart
    public var languages: [String] = []
    /// System font family; empty = the platform's default subtitle font.
    /// Replaces the former `font` field, which is ignored when read.
    public var fontFamily = ""
    public var bold = true
    /// Relative size, 1.0 = default.
    public var scale = 1.0
    public var color = "#ffffff"
    public var background = "#000000"
    public var backgroundOpacity = 0.0
    public var outline = 1.6
    /// Vertical position, 100 = bottom.
    public var position = 100
    /// Override ASS styling with the settings above.
    public var overrideASS = false

    public init() {}

    enum CodingKeys: String, CodingKey {
        case mode, languages, fontFamily, bold, scale, color, background, backgroundOpacity, outline, position
        case overrideASS = "overrideAss"
    }

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&mode, .mode)
        try c.fill(&languages, .languages)
        try c.fill(&fontFamily, .fontFamily)
        try c.fill(&bold, .bold)
        try c.fill(&scale, .scale)
        try c.fill(&color, .color)
        try c.fill(&background, .background)
        try c.fill(&backgroundOpacity, .backgroundOpacity)
        try c.fill(&outline, .outline)
        try c.fill(&position, .position)
        try c.fill(&overrideASS, .overrideASS)
    }
}

/// What belongs to a person rather than to the device (multi-user
/// profiles): languages, subtitle look, autoplay and skipping, quality cap,
/// motion. Everything else (audio output, decoding, network, cache,
/// controller…) stays shared.
public struct PersonalSettings: Hashable, Codable, Sendable {
    public var subtitles: SubtitleSettings
    public var preferredAudioLanguages: [String]
    public var autoplayNext: Bool
    public var autoplayCountdownSecs: Int
    public var skipIntro: SkipMode
    public var skipCredits: SkipMode
    public var maxBitrate: Int?
    public var resume: ResumeBehavior
    public var accent: String
    public var animationIntensity: Double
    public var backgroundIntensity: Double

    /// The personal part of the default settings.
    public init() {
        self.init(settings: Settings())
    }

    public init(settings s: Settings) {
        subtitles = s.subtitles
        preferredAudioLanguages = s.playback.preferredAudioLanguages
        autoplayNext = s.playback.autoplayNext
        autoplayCountdownSecs = s.playback.autoplayCountdownSecs
        skipIntro = s.playback.skipIntro
        skipCredits = s.playback.skipCredits
        maxBitrate = s.playback.maxBitrate
        resume = s.playback.resume
        accent = s.appearance.accent
        animationIntensity = s.appearance.animationIntensity
        backgroundIntensity = s.appearance.backgroundIntensity
    }

    public func apply(to s: inout Settings) {
        s.subtitles = subtitles
        s.playback.preferredAudioLanguages = preferredAudioLanguages
        s.playback.autoplayNext = autoplayNext
        s.playback.autoplayCountdownSecs = autoplayCountdownSecs
        s.playback.skipIntro = skipIntro
        s.playback.skipCredits = skipCredits
        s.playback.maxBitrate = maxBitrate
        s.playback.resume = resume
        s.appearance.accent = accent
        s.appearance.animationIntensity = animationIntensity
        s.appearance.backgroundIntensity = backgroundIntensity
    }

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&subtitles, .subtitles)
        try c.fill(&preferredAudioLanguages, .preferredAudioLanguages)
        try c.fill(&autoplayNext, .autoplayNext)
        try c.fill(&autoplayCountdownSecs, .autoplayCountdownSecs)
        try c.fill(&skipIntro, .skipIntro)
        try c.fill(&skipCredits, .skipCredits)
        try c.fill(&maxBitrate, .maxBitrate)
        try c.fill(&resume, .resume)
        try c.fill(&accent, .accent)
        try c.fill(&animationIntensity, .animationIntensity)
        try c.fill(&backgroundIntensity, .backgroundIntensity)
    }
}

/// Splits settings edited while a profile is active: the personal part goes
/// to the profile; the rest becomes the new shared base, which keeps its own
/// personal values (the defaults new profiles start from).
public func splitSettings(effective: Settings, base: Settings) -> (shared: Settings, personal: PersonalSettings) {
    var shared = effective
    PersonalSettings(settings: base).apply(to: &shared)
    return (shared, PersonalSettings(settings: effective))
}

public enum IPFamily: String, Hashable, Codable, Sendable, CaseIterable {
    case any
    case v4Only
    case v6Only
}

public struct NetworkSettings: Hashable, Codable, Sendable {
    public var concurrentRequests = 6
    public var timeoutSecs = 15
    /// Read-ahead buffer, in MiB.
    public var bufferMib = 150
    public var proxy: String? = nil
    public var ipFamily = IPFamily.any
    /// Accept invalid/self-signed TLS certificates for *all* servers.
    /// Explicit opt-in for LAN servers with self-signed certificates; the UI
    /// shows a permanent warning while enabled.
    public var allowInvalidCertificates = false

    public init() {}

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&concurrentRequests, .concurrentRequests)
        try c.fill(&timeoutSecs, .timeoutSecs)
        try c.fill(&bufferMib, .bufferMib)
        try c.fill(&proxy, .proxy)
        try c.fill(&ipFamily, .ipFamily)
        try c.fill(&allowInvalidCertificates, .allowInvalidCertificates)
    }
}

public struct CacheSettings: Hashable, Codable, Sendable {
    public var imageCacheMib = 1024
    public var metadataTTLSecs = 300

    public init() {}

    enum CodingKeys: String, CodingKey {
        case imageCacheMib
        case metadataTTLSecs = "metadataTtlSecs"
    }

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&imageCacheMib, .imageCacheMib)
        try c.fill(&metadataTTLSecs, .metadataTTLSecs)
    }
}

public struct ControllerSettings: Hashable, Codable, Sendable {
    public var enabled = true
    public var deadzone = 0.35
    /// Swap A/B (Nintendo layout).
    public var swapConfirm = false

    public init() {}

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&enabled, .enabled)
        try c.fill(&deadzone, .deadzone)
        try c.fill(&swapConfirm, .swapConfirm)
    }
}

public struct NotificationSettings: Hashable, Codable, Sendable {
    public var nextEpisode = true
    public var serverOffline = true

    public init() {}

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&nextEpisode, .nextEpisode)
        try c.fill(&serverOffline, .serverOffline)
    }
}

public struct PrivacySettings: Hashable, Codable, Sendable {
    /// Report playback progress to servers (disabling breaks resume sync).
    public var reportProgress = true

    public init() {}

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&reportProgress, .reportProgress)
    }
}

/// Watch together. FlickSync is optional: with no invitation link saved the
/// feature is hidden and the rest of Flick is unaffected. The link (address +
/// key) lives in the Keychain, never here.
public struct FlickSyncSettings: Hashable, Codable, Sendable {
    public var enabled = true
    /// Shown to the other participants; defaults to the profile or account name.
    public var displayName: String? = nil

    public init() {}

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&enabled, .enabled)
        try c.fill(&displayName, .displayName)
    }
}

/// FlickDD downloads (D-C5-6). Not a desktop setting: the iOS "Download over cellular".
public struct DownloadSettings: Hashable, Codable, Sendable {
    /// Also on cellular and Low Data Mode networks; Wi-Fi only by default.
    public var cellular = false

    public init() {}

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&cellular, .cellular)
    }
}

/// One raw mpv option, encoded like the desktop's `(String, String)` tuple: `["name", "value"]`.
public struct MPVOption: Hashable, Codable, Sendable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }

    public init(from decoder: any Decoder) throws {
        var c = try decoder.unkeyedContainer()
        name = try c.decode(String.self)
        value = try c.decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(name)
        try c.encode(value)
    }
}

public struct AdvancedSettings: Hashable, Codable, Sendable {
    /// Extra raw mpv options, applied last. Power users only.
    public var extraMPVOptions: [MPVOption] = []
    public var logLevel = "info"
    public var showDebugOverlay = false

    public init() {}

    enum CodingKeys: String, CodingKey {
        case logLevel, showDebugOverlay
        case extraMPVOptions = "extraMpvOptions"
    }

    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try c.fill(&extraMPVOptions, .extraMPVOptions)
        try c.fill(&logLevel, .logLevel)
        try c.fill(&showDebugOverlay, .showDebugOverlay)
    }
}
