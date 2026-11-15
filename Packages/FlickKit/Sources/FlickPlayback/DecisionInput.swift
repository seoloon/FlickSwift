import FlickCore

/// What the MPVKit build can do on a platform, as measured by the Task 1
/// spike (D1). The decision engine takes it as input, so a later confirmation
/// on a device is a one-line change here plus one registry line. Until the
/// author confirms on his devices, iOS and tvOS stay `false` (D2).
public struct MPVAbilities: Hashable, Sendable {
    /// mpv drives an HDR (PQ/HLG) output on this platform.
    public var hdrOutput: Bool
    /// mpv's picture can go into system Picture in Picture.
    public var pictureInPicture: Bool
    /// The colourspace hint can change while playing (no reload needed).
    public var colorspaceHintAtRuntime: Bool
    /// FFmpeg has the `ac3` encoder (mpv's `lavcac3enc`), so multichannel PCM
    /// can be re-encoded to Dolby Digital for S/PDIF. MPVKit 1.1.0-n9.0.2 has
    /// none (spike, R-T1-1): without it the re-encode is never planned.
    public var ac3Encoder: Bool

    public init(hdrOutput: Bool, pictureInPicture: Bool, colorspaceHintAtRuntime: Bool, ac3Encoder: Bool = false) {
        self.hdrOutput = hdrOutput
        self.pictureInPicture = pictureInPicture
        self.colorspaceHintAtRuntime = colorspaceHintAtRuntime
        self.ac3Encoder = ac3Encoder
    }

    public static func current(_ os: OSKind) -> MPVAbilities {
        switch os {
        case .macOS: MPVAbilities(hdrOutput: true, pictureInPicture: false, colorspaceHintAtRuntime: true, ac3Encoder: false)
        case .iOS, .tvOS, .other: MPVAbilities(hdrOutput: false, pictureInPicture: false, colorspaceHintAtRuntime: false, ac3Encoder: false)
        }
    }
}

/// Why this playback is being decided.
public enum PlaybackPurpose: Hashable, Sendable {
    /// Plays in the app's own window.
    case local
    /// The user asked for system Picture in Picture.
    case pictureInPicture
    /// The video goes to an AirPlay receiver.
    case airPlay
}

/// Inputs of the engine choice step (Apple addition).
public struct EngineContext: Hashable, Sendable {
    public var choice: PlayerEngineChoice
    public var mpv: MPVAbilities
    public var purpose: PlaybackPurpose
    /// The engine choice step does not run: engine `.mpv`, no `engine-*`
    /// reason. Only `desktopParity` sets it, so a context is recognised by
    /// this marker, never by the values of its abilities.
    public private(set) var skipsEngineStep = false

    public init(choice: PlayerEngineChoice, mpv: MPVAbilities, purpose: PlaybackPurpose) {
        self.choice = choice
        self.mpv = mpv
        self.purpose = purpose
    }

    /// The desktop's world: mpv only, able to do everything the desktop's mpv
    /// does, playing locally. `hdrOutput` is `true`, so D5 never fires;
    /// `ac3Encoder` is `true`, as in the desktop's FFmpeg; and
    /// `skipsEngineStep` keeps the engine step out: the decision is the
    /// desktop's, engine `.mpv`, with no engine reason.
    public static let desktopParity: EngineContext = {
        var c = EngineContext(
            choice: .alwaysMPV,
            mpv: MPVAbilities(hdrOutput: true, pictureInPicture: true, colorspaceHintAtRuntime: true, ac3Encoder: true),
            purpose: .local
        )
        c.skipsEngineStep = true
        return c
    }()
}

/// Everything the engine looks at.
public struct DecisionInput: Hashable, Sendable {
    public var offer: SourceOffer
    public var caps: CapabilityReport
    /// OS id of the display the player window is on; `nil` = primary.
    public var displayID: String?
    public var settings: Settings
    public var audio: TrackRequest
    public var subtitle: TrackRequest
    /// Language the title was made in (ISO 639-1), if known.
    public var originalLanguage: String?
    public var engine: EngineContext

    public init(offer: SourceOffer, caps: CapabilityReport, displayID: String? = nil, settings: Settings, audio: TrackRequest = .auto, subtitle: TrackRequest = .auto, originalLanguage: String? = nil, engine: EngineContext) {
        self.offer = offer
        self.caps = caps
        self.displayID = displayID
        self.settings = settings
        self.audio = audio
        self.subtitle = subtitle
        self.originalLanguage = originalLanguage
        self.engine = engine
    }
}
