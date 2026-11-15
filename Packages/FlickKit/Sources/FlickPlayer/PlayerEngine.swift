import Foundation
import QuartzCore
import FlickCore

/// One playback engine (mpv or AVPlayer) behind the session, on the main
/// actor. `stats()` and `liveTiming()` are synchronous property reads made on
/// the main actor. Only work that can block (opening a title, commands that
/// wait on the core, shutting it down) stays off main: `MPVMetalLayer` makes
/// mpv's vo thread wait on the main thread, so the main thread must never
/// wait on mpv's vo thread, or both deadlock.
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
    /// Opens a title with the decision's per-file options.
    func load(_ load: EngineLoad) throws(FlickError)
    /// `.stop` is routed to `stop()`.
    func send(_ command: PlayerCommand) throws(FlickError)
    /// Applies settings that can change at runtime (styles, hwdec…). While a
    /// title plays (`playing` is its audio plan), the volume and the audio
    /// filters stay the session's. `pip: true` enlarges subtitles by
    /// `MPVOptions.pipSubtitleScale`.
    func apply(settings: Settings, playing: AudioOutputPlan?, pip: Bool)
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

    public init(target: StreamTarget, startMs: Int, decision: PlaybackDecision, settings: Settings, display: DisplayCapabilities? = nil, device: AudioDevice? = nil) {
        self.target = target
        self.startMs = startMs
        self.decision = decision
        self.settings = settings
        self.display = display
        self.device = device
    }
}

/// Creates the engine a decision asks for.
@MainActor
public protocol EngineFactory {
    func make(_ kind: EngineKind) throws(FlickError) -> any PlayerEngine
}
