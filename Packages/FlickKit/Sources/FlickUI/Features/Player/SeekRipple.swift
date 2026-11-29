import SwiftUI

/// The double tap's jump on the picture (iPhone and iPad, `TapSeek`): a
/// white wave at 20 % over the third tapped, and the total so far
/// ("−30 s", "+30 s").
struct SeekRipple: View {
    let seek: TapSeek

    var body: some View {
        GeometryReader { geo in
            let third = geo.size.width / 3
            let forward = seek.side == .forward
            Text(label)
                .font(.flick(size: 17, weight: .semibold))
                .monospacedDigit()
                .frame(width: third, height: geo.size.height)
                .background {
                    // Centred on the screen's edge, it curves in over the third.
                    Ellipse()
                        .fill(.white.opacity(0.2))
                        .frame(width: third * 2, height: geo.size.height * 1.4)
                        .offset(x: forward ? third / 2 : -third / 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: forward ? .trailing : .leading)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var label: String {
        let seconds = seek.totalMs / 1000
        return seek.side == .forward ? L("+\(seconds) s") : L("−\(seconds) s")
    }
}
