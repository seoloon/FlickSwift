import CoreGraphics
import FlickPlayer

/// A double tap on the left or right third of the picture (iPhone and iPad):
/// −10 s / +10 s (`PlaybackFlow.seekStepMs`), and each tap that comes less
/// than `window` after the last one adds another 10 s. The player seeks once,
/// by the total, when the taps stop. Pure, tested everywhere.
struct TapSeek: Equatable {
    static let window: Duration = .milliseconds(600)

    var side: Side
    /// The jump so far, ≥ 0; `side` gives its direction.
    var totalMs: Int

    enum Side { case back, forward }

    /// The left third goes back, the right third forward; the middle is neither.
    static func zone(x: CGFloat, width: CGFloat) -> Side? {
        guard width > 0 else { return nil }
        if x < width / 3 { return .back }
        if x > width * 2 / 3 { return .forward }
        return nil
    }

    /// One more tap: within `window` of `last` it adds a step, else the count starts over at one step.
    func adding(tapAt: ContinuousClock.Instant, last: ContinuousClock.Instant?) -> TapSeek {
        let step = PlaybackFlow.seekStepMs
        guard let last, tapAt - last < Self.window else { return TapSeek(side: side, totalMs: step) }
        return TapSeek(side: side, totalMs: totalMs + step)
    }

    /// Where the jump lands from `fromMs`: never before 0 nor past the duration (when known).
    func target(fromMs: Int, durationMs: Int?) -> Int {
        let to = max(0, fromMs + (side == .forward ? totalMs : -totalMs))
        guard let durationMs, durationMs > 0 else { return to }
        return min(to, durationMs)
    }
}
