import FlickCore
import FlickPlayer

/// The position the timeline shows, interpolated between the engine's
/// reports (every 250 ms) so it moves at display rate. Port of the position
/// side of `DESK/ui/src/features/player/store.ts` (`basePos`, `baseAt`,
/// `tick`, `apply`, `seekTo`). Times are durations on the injected clock
/// (`PlayerModel`'s stopwatch), so tests move it by hand.
struct PlaybackClock: Hashable, Sendable {
    /// Never run more than this ahead of the last report: a stalled engine
    /// shows a stopped timeline, not a moving one (`MAX_AHEAD_MS`).
    static let maxAheadMs = 1000
    /// A report this much behind the timeline while playing is stale (`STALE_MS`).
    static let staleMs = 500

    /// The last position reported (or sought), in ms.
    private(set) var basePos = 0
    /// When `basePos` was set.
    private(set) var baseAt: Duration = .zero
    private(set) var phase: Phase = .loading
    private(set) var durationMs: Int?

    /// The position shown at `now`: it moves only while playing, at most a
    /// second past the last report, never past the end.
    func position(now: Duration) -> Int {
        guard phase == .playing else { return basePos }
        let elapsed = max(0, Self.ms(now - baseAt))
        let p = basePos + min(elapsed, Self.maxAheadMs)
        return durationMs.map { $0 > 0 ? min(p, $0) : p } ?? p
    }

    /// A state report from the session. While playing, a report less than
    /// 500 ms behind the timeline never steps it back: state also changes for
    /// volume or mute, with a position up to 250 ms old.
    mutating func apply(state: PlayerSnapshot, now: Duration) {
        let shown = position(now: now)
        let staleBackstep = state.phase == .playing && phase == .playing && state.positionMs < shown && shown - state.positionMs < Self.staleMs
        basePos = staleBackstep ? shown : state.positionMs
        baseAt = now
        phase = state.phase
        if let duration = state.durationMs { durationMs = duration }
    }

    /// The optimistic seek: the timeline jumps before the engine answers,
    /// within the title.
    mutating func seek(to ms: Int, now: Duration) {
        let bounded = durationMs.map { $0 > 0 ? min(ms, $0) : ms } ?? ms
        basePos = max(0, bounded)
        baseAt = now
    }

    private static func ms(_ d: Duration) -> Int {
        let (seconds, attoseconds) = d.components
        return Int(seconds) * 1000 + Int(attoseconds / 1_000_000_000_000_000)
    }
}
