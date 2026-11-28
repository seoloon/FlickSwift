/// A command for the playing engine. Port of `PlayerCommand` in
/// `DESK/crates/player/src/lib.rs`; `mpv_id` becomes `engineID`. Ranges are
/// the desktop's, clamped by the engine (volume 0...150, speed 0.25...4).
public enum PlayerCommand: Hashable, Sendable {
    case setPause(Bool)
    case togglePause
    case seekAbsolute(ms: Int)
    case seekRelative(ms: Int)
    case setVolume(Double)
    case setMute(Bool)
    /// `engineID == nil` disables the track type (subtitles off).
    case selectTrack(TrackType, engineID: Int?)
    case setSpeed(Double)
    case setSubtitleDelay(ms: Int)
    case setAudioDelay(ms: Int)
    /// True: the picture fills the view, its black bars cropped; false: the whole picture.
    case setFill(Bool)
    /// Engines route `send(.stop)` to `PlayerEngine.stop()`.
    case stop
}
