import SwiftUI

/// Apple's minimum touch target. Pure maths, tested everywhere.
enum TouchTarget {
    static let minimum: CGFloat = 44

    /// Margin to add on each side of a control `size` long to reach `minimum` (0 when already there).
    static func padding(for size: CGFloat) -> CGFloat { max(0, (minimum - size) / 2) }
}

extension View {
    /// iPhone and iPad: the touch area grows to 44 pt around the drawn `drawn` size.
    /// The padding is cancelled by an equal negative one, so the frame (layout) and the
    /// drawing stay identical; only the hit shape grows. Identity elsewhere.
    @ViewBuilder func touchTarget(_ drawn: CGSize) -> some View {
        #if os(iOS)
        let h = TouchTarget.padding(for: drawn.width), v = TouchTarget.padding(for: drawn.height)
        self.padding(.horizontal, h).padding(.vertical, v).contentShape(Rectangle())
            .padding(.horizontal, -h).padding(.vertical, -v)
        #else
        self
        #endif
    }
}
