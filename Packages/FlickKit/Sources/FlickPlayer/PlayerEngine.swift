import Foundation
import QuartzCore
import FlickCore

/// One playback engine (mpv or AVPlayer) behind the session, on the main
/// actor. `stats()` and `liveTiming()` are synchronous reads on the main
/// actor. Work that can block stays off main: `MPVMetalLayer` makes mpv's vo
/// thread wait on the main thread, so the main thread must never wait on mpv,
/// or both deadlock. For mpv that is every libmpv call (R-T10-1: a
/// synchronous call waits on the core, which can wait on the vo thread), so
/// `MPVEngine` answers `stats()` and `liveTiming()` from caches and runs
/// every libmpv call on its own queue.
@MainActor
public protocol PlayerEngine: AnyObject {
    var kind: EngineKind { get }
    /// Events in order, until `shutdown`. Single consumer: the session
    /// iterates it once; a fallback creates a new engine and iterates that
    /// engine's stream, never this one again.
    var events: AsyncStream<EngineEvent> { get }
    /// The layer the picture is drawn into, placed by `PlayerSurface`.
    var videoLayer: CALayer { get }
    /// `nil`: this engine offers no Picture in Picture.
    var pictureInPicture: PictureInPictureSource? { get }
    /// The per-file options of the current title, as Technical Details shows
    /// them (auth headers `<redacted>`). Empty for an engine without options.
    var appliedOptions: [AppliedOption] { get }
    /// Opens a title with the decision's per-file options.
    func load(_ load: EngineLoad) throws(FlickError)
    /// `.stop` is routed to `stop()`.
    func send(_ command: PlayerCommand) throws(FlickError)
    /// Applies settings that can change at runtime (styles, hwdec…). While a
    /// title plays (`playing` is its audio plan), the volume and the audio
    /// filters stay the session's. `pip: true` enlarges subtitles by
    /// `MPVOptions.pipSubtitleScale`.
    func apply(settings: Settings, playing: AudioOutputPlan?, pip: Bool)
    /// Runtime reconciliation (`Reconcile.video`): the stream contradicted the
    /// plan, so the picture goes out as `plan` says, while playing. mpv sets
    /// its `target-*` properties (the session reloads the title instead when
    /// `MPVAbilities.colorspaceHintAtRuntime` is false); AVPlayer follows the
    /// stream by itself and does nothing.
    func correctVideoOutput(_ plan: VideoOutputPlan, display: DisplayCapabilities?)
    /// Runtime reconciliation (`Reconcile.bitstreamFailed`): the receiver
    /// refused the bitstream, so decode to PCM. mpv: `audio-spdif=`,
    /// `audio-exclusive`, then `ao-reload`, as the desktop. AVPlayer has no
    /// bitstream path and does nothing.
    func fallBackToPCM(exclusive: Bool)
    /// Measured values for Technical Details, read on demand.
    func stats() -> LiveStats
    /// Unthrottled timing; `nil` without a loaded title.
    func liveTiming() -> LiveTiming?
    /// Stops the current title and keeps the engine ready for the next.
    func stop()
    /// Stops and releases the engine; `events` then finishes.
    func shutdown()
}

/// What `PlayerEngine.load` needs: the stream and the decision it was opened for.
public struct EngineLoad: Sendable {
    public var target: StreamTarget
    public var startMs: Int
    public var decision: PlaybackDecision
    public var settings: Settings
    public var display: DisplayCapabilities?
    public var device: AudioDevice?
    /// The version the decision was made for. AVPlayer matches its media
    /// selection options to these server streams (D22); mpv reads the
    /// container indexes itself and ignores it.
    public var source: MediaSource?

    public init(target: StreamTarget, startMs: Int, decision: PlaybackDecision, settings: Settings, display: DisplayCapabilities? = nil, device: AudioDevice? = nil, source: MediaSource? = nil) {
        self.target = target
        self.startMs = startMs
        self.decision = decision
        self.settings = settings
        self.display = display
        self.device = device
        self.source = source
    }
}

/// Creates the engine a decision asks for.
@MainActor
public protocol EngineFactory {
    func make(_ kind: EngineKind) throws(FlickError) -> any PlayerEngine
}
