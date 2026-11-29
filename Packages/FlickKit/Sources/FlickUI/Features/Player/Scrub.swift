/// A swipe on the Siri Remote's touch surface moving a preview playhead
/// (tvOS, `RemoteTouchSurface`): select seeks to `targetMs`, Back drops it.
/// The whole width of the surface is five minutes; it never goes past the
/// start or the end. Pure, so it is tested everywhere.
struct Scrub: Equatable, Sendable {
    /// Where the playhead was when the swipe began.
    var originMs: Int
    var targetMs: Int

    /// A swipe across the whole surface.
    static let fullSwipeMs = 300_000

    /// The target moved by `dx` surface widths, within the title. Without a
    /// duration nothing moves.
    func moved(byFraction dx: Double, durationMs: Int?) -> Scrub {
        guard let durationMs else { return self }
        var next = self
        next.targetMs = min(durationMs, max(0, targetMs + Int((dx * Double(Self.fullSwipeMs)).rounded())))
        return next
    }
}
