/// What an engine reports, in order, on `PlayerEngine.events`. The mpv side
/// mirrors `DESK/crates/player/src/engine.rs` (`EngineEvent` and the observed
/// properties, already decoded); AVPlayer maps its notifications onto it.
public enum EngineEvent: Sendable {
    /// Throttled by the engine (250 ms, `POSITION_INTERVAL`).
    case position(ms: Int)
    case duration(ms: Int)
    /// Read-ahead (mpv's `demuxer-cache-time`), throttled like the position.
    case buffered(ms: Int)
    case paused(Bool)
    /// Stalled waiting for data (mpv's `paused-for-cache`).
    case buffering(Bool)
    case endReached
    case tracks([Track])
    case chapters([Chapter])
    case volume(Double)
    case muted(Bool)
    case fileLoaded
    case playbackRestart
    /// The picture was (re)configured; `gamma` is the stream's real transfer
    /// function, the input of `Reconcile.video`.
    case videoReconfig(gamma: String)
    /// Decoder in use (mpv's `hwdec-current`), the input of `Reconcile.hwdec`.
    case hwdec(String)
    /// The audio output could not open (typically a refused bitstream).
    case audioOutputFailed(String)
    /// The file ended on an error; emitted only then. `nil`: mpv gave no
    /// error text (the session shows its generic message). A normal end is
    /// `endReached`; a stop comes from `PlayerEngine.stop()`, not from here.
    case endFileError(String?)
    case shutdown
}
