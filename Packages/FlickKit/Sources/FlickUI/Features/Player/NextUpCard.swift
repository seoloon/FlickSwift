import SwiftUI
import FlickCore

/// Up Next (`NextUp` in `PlayerView.tsx`): a 336 pt card at the bottom
/// right, over the bar's band, that comes in from 40 pt to the right on the
/// panel spring (260 / 30). The next episode's thumbnail, "Up next" and
/// "S1 E2 · Title"; then Next Episode, which fills over the countdown (the
/// next episode starts when it is full), and View Credits, which closes the
/// card and its countdown. Same card as the menu (D10). The remote lands on
/// Next Episode.
struct NextUpCard: View {
    var next: MediaItem
    /// Seconds left before the next episode starts; `nil` without a countdown.
    var countdown: Int?
    /// *Countdown*: the seconds the button takes to fill.
    var total: Int
    var focus: FocusState<PlayerFocus?>.Binding
    /// A panel is open: Next Episode shows without taking the remote.
    var held = false
    /// Shows the player's controls: the remote goes back to the timeline as the card leaves (`TakesRemoteFocus`).
    var showControls: () -> Void
    var onPlay: () -> Void
    var onDismiss: () -> Void

    @MainActor static var width: CGFloat { 336.ui }

    @Environment(\.frostedGlass) private var frosted
    @Environment(\.metrics) private var metrics
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How full Next Episode is, 0…1.
    @State private var filled = 0.0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.radius3XL, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    Color.white.opacity(0.1)
                    if let art = next.images.thumb ?? next.images.backdrop {
                        ArtworkImage(art, size: .card)
                    }
                }
                .frame(width: 112.ui, height: 63.ui)
                .clipShape(RoundedRectangle(cornerRadius: metrics.radiusXL, style: .continuous))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Up next"))
                        .font(.flick(size: 11, weight: .semibold))
                        .tracking(0.3)
                        .textCase(.uppercase)
                        .foregroundStyle(.white.opacity(0.55))
                    Text(verbatim: Self.title(next))
                        .font(.flick(size: 14, weight: .semibold))
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                FlickButton(L("Next Episode"), icon: "play", iconFilled: true, variant: .primary, size: .sm,
                            fill: countdown == nil ? nil : filled, action: onPlay)
                    .focused(focus, equals: .nextUp)
                    .modifier(TakesRemoteFocus(focus: focus, as: .nextUp, held: held, show: showControls))
                FlickButton(L("View Credits"), variant: .ghost, size: .sm, action: onDismiss)
            }
        }
        .padding(12)
        .frame(width: Self.width)
        .background { MenuCard(shape: shape, frosted: frosted, shadowRadius: 30, shadowOpacity: 0.9) }
        .foregroundStyle(.white)
        .modifier(MenuFocusSection())
        .accessibilityElement(children: .contain)
        .onChange(of: countdown, initial: true) { _, left in fill(left) }
    }

    /// "S1 E2 · Title" (`episodeLabel(next) · next.title`); the title alone
    /// when the server gives no numbers.
    static func title(_ item: MediaItem) -> String {
        let label = Format.episodeLabel(item)
        return label.isEmpty ? item.title : "\(label) · \(item.title)"
    }

    /// The fill follows the countdown second by second, linearly (the
    /// desktop's one linear tween over *Countdown*): full as the next
    /// episode starts. Without motion it steps.
    private func fill(_ left: Int?) {
        guard let left, total > 0 else { return filled = 0 }
        let target = min(1, Double(total - left + 1) / Double(total))
        let animation = Motion.reduced(.linear(duration: 1), intensity: intensity, reduceMotion: reduceMotion)
        withAnimation(animation) { filled = target }
    }
}
