import FlickCore
import FlickPlayback

/// The title being played: the desktop's `Session`.
@MainActor
final class Current {
    let provider: any PlaybackProvider
    let request: PlayRequest
    /// The settings as given, then as changed while playing
    /// (`applySettings`): a relaunch of the title starts from them.
    /// `settings` is what this start plays (a silent request does not report).
    var requestedSettings: Settings
    let settings: Settings
    let displayID: String?
    let purpose: PlaybackPurpose
    /// The player screen that started it (`PlayerSession.owner`): its
    /// relaunches keep it.
    let owner: PlaybackOwner?
    let offer: SourceOffer
    /// What the decision was made from: Picture in Picture replays it for
    /// another purpose (`pictureInPictureRoute`).
    let input: DecisionInput
    let playSessionID: String?
    var decision: PlaybackDecision
    let delivery: DeliveryKind
    let target: StreamTarget
    let display: DisplayCapabilities?
    let device: AudioDevice?
    let sourceAudioChannels: Int
    let spatialAudio: Bool
    let startMs: Int
    /// Set once the system player failed on this title: every restart of
    /// the title (reload, purpose switch) is decided with *Always mpv* and
    /// carries this reason, so the fallback happens once per title.
    let nativeFailure: DecisionReason?
    var isNativeFallback: Bool { nativeFailure != nil }

    var started = false
    var fileLoaded = false
    var tracksApplied = false
    var pendingExternalSubtitle: String?
    var videoReconciled = false
    var hwdecChecked = false
    var audioFallbackDone = false
    /// The fallback to mpv is queued (a second error of the same engine waits for it).
    var nativeFailureHandled = false
    var lastReport: Duration

    init(provider: any PlaybackProvider, request: PlayRequest, requestedSettings: Settings, settings: Settings, displayID: String?, purpose: PlaybackPurpose, owner: PlaybackOwner?, offer: SourceOffer, input: DecisionInput, playSessionID: String?, decision: PlaybackDecision, target: StreamTarget, display: DisplayCapabilities?, device: AudioDevice?, sourceAudioChannels: Int, spatialAudio: Bool, startMs: Int, nativeFailure: DecisionReason?, lastReport: Duration) {
        self.provider = provider
        self.request = request
        self.requestedSettings = requestedSettings
        self.settings = settings
        self.displayID = displayID
        self.purpose = purpose
        self.owner = owner
        self.offer = offer
        self.input = input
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
        self.nativeFailure = nativeFailure
        self.lastReport = lastReport
    }
}
