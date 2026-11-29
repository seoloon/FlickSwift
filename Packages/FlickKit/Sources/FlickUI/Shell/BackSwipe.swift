import CoreGraphics

/// The interactive swipe back (iPhone, iPad): where it may start, how far
/// the page has followed the finger, and whether letting go leaves the page.
struct BackSwipe: Equatable {
    /// The band along the left edge where the swipe starts (shelves keep their own scrolls).
    static let edge: CGFloat = 20
    /// Fraction of the width past which letting go goes back.
    static let distance: CGFloat = 0.35
    /// Points per second: a flick goes back whatever the distance.
    static let velocity: CGFloat = 800

    static func starts(at x: CGFloat, canGoBack: Bool) -> Bool {
        canGoBack && x >= 0 && x <= edge
    }

    /// Rightward more than up or down: a vertical drag in the band stays a scroll.
    static func isHorizontal(_ translation: CGSize) -> Bool {
        abs(translation.height) < translation.width
    }

    /// 0…1, how far across the page has gone.
    static func progress(translation: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        return min(max(translation / width, 0), 1)
    }

    static func commits(translation: CGFloat, velocity: CGFloat, width: CGFloat) -> Bool {
        progress(translation: translation, width: width) > distance || velocity > Self.velocity
    }
}
