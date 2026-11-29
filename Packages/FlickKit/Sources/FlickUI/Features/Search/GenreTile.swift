import SwiftUI
import FlickCore

/// A genre as a tile: the poster of a random title of that genre, darkened
/// so the name stays legible. The poster is drawn once per session and only
/// asked for when the tile comes into view (the grid is lazy): a library
/// with 25 genres must not ask its servers 25 questions at once.
struct GenreTile: View {
    var kind: ItemKind
    var genre: String
    var cover: () async -> ImageRef?
    var open: () -> Void
    @Environment(\.metrics) private var metrics
    @State private var image: ImageRef?

    var body: some View {
        Button(action: open) {
            FlickFocusHover { focused, hovering in
                face(lifted: (focused || hovering) && CardFocusTV.drawn)
                    .tvCardFocus(focused: focused, shape: RoundedRectangle(cornerRadius: metrics.radiusXL, style: .continuous))
                    .scaleEffect(CardFocusTV.drawn ? (focused ? 1.06 : hovering ? 1.03 : 1) : 1)
                    .flickAnimation(Motion.focus, value: focused || hovering)
            }
        }
        .buttonStyle(FlickPressStyle(pressedScale: 0.97))
        .flickFocusable(activate: open)
        .remembersRemoteFocus()
        .accessibilityLabel(genre)
        .task { image = await cover() }
    }

    private func face(lifted: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.radiusXL, style: .continuous)
        return Color.clear
            .aspectRatio(16.0 / 10, contentMode: .fit)
            .overlay {
                ZStack {
                    Color.white.opacity(0.06)
                    if let image {
                        // The upper part of a poster: faces and titles, not the credits
                        // (the desktop's `object-position: 50% 30%`).
                        ArtworkImage(image, size: .large, anchor: UnitPoint(x: 0.5, y: 0.3))
                            .transition(.opacity)
                    }
                }
            }
            // Flat enough to read on any poster, heavier at the bottom edge.
            .overlay {
                LinearGradient(stops: [.init(color: .black.opacity(0.75), location: 0), .init(color: .black.opacity(0.5), location: 0.5),
                                       .init(color: .black.opacity(0.4), location: 1)],
                               startPoint: .bottom, endPoint: .top)
            }
            .overlay {
                Text(genre)
                    .font(.flick(size: 20, weight: .bold))
                    .tracking(-0.3)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .shadow(color: .black.opacity(0.6), radius: 6, y: 1)
                    .foregroundStyle(.white)
                    .padding(16)
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white.opacity(lifted ? 0.85 : 0.06), lineWidth: lifted ? 2 : 1) }
            .shadow(color: .black.opacity(lifted ? 0.85 : 0.6), radius: lifted ? 28 : 12, y: lifted ? 18 : 8)
            .contentShape(shape)
            .zIndex(lifted ? 1 : 0)
    }
}
