import FlickCore
import FlickPlayback

/// The title being played: the desktop's `Session`.
@MainActor
final class Current {
    let provider: any PlaybackProvider
    let request: PlayRequest
    /// The settings as given; `settings` is what plays (a silent request
    /// does not report).
    let requestedSettings: Settings
    let settings: Settings
    let displayID: String?
    let purpose: PlaybackPurpose
    let offer: SourceOffer
    let playSessionID: String?
    var decision: PlaybackDecision
    let delivery: DeliveryKind
    let target: StreamTarget
    let display: DisplayCapabilities?
    let device: AudioDevice?
    let sourceAudioChannels: Int
    let spatialAudio: Bool
    let startMs: Int
    /// This title is the mpv relaunch of a system player failure.
    let isNativeFallback: Bool

    var started = false
    var fileLoaded = false
    var tracksApplied = false
    var pendingExternalSubtitle: String?
    var videoReconciled = false
    var hwdecChecked = false
    var audioFallbackDone = false
    var nativeFailureHandled = false
    var lastReport: Duration

    init(provider: any PlaybackProvider, request: PlayRequest, requestedSettings: Settings, settings: Settings, displayID: String?, purpose: PlaybackPurpose, offer: SourceOffer, playSessionID: String?, decision: PlaybackDecision, target: StreamTarget, display: DisplayCapabilities?, device: AudioDevice?, sourceAudioChannels: Int, spatialAudio: Bool, startMs: Int, isNativeFallback: Bool, lastReport: Duration) {
        self.provider = provider
        self.request = request
        self.requestedSettings = requestedSettings
        self.settings = settings
        self.displayID = displayID
        self.purpose = purpose
        self.offer = offer
        self.playSessionID = playSessionID
        self.decision = decision
        self.delivery =
            switch decision.delivery {
            case .direct: .directPlay
            case .remux: .directStream
            case .transcode: .transcode
            }
        self.target = target
        self.display = display
        self.device = device
        self.sourceAudioChannels = sourceAudioChannels
        self.spatialAudio = spatialAudio
        self.startMs = startMs
        self.isNativeFallback = isNativeFallback
        self.lastReport = lastReport
    }
}
