import SwiftUI
import FlickCore

/// A TMDB picture (`"w342/abc.jpg"`) from its public host, through the cache.
struct TMDBImage: View {
    var rest: String
    @Environment(\.imageLoader) private var loader
    @State private var loaded: CGImage?

    var body: some View {
        // The frame comes from the base colour alone (see `ArtworkImage`).
        Theme.card
            .overlay {
                if let loaded {
                    Positioned(image: loaded, contentMode: .fill, anchor: .center).transition(.opacity)
                }
            }
            .clipped()
        .task(id: rest) {
            loaded = nil
            guard let image = await Self.load(rest, loader: loader), !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) { loaded = image }
        }
    }

    /// The decoded picture, or `nil` when it cannot be had (no loader, network
    /// error, undecodable bytes, cancelled).
    static func load(_ rest: String, loader: ImageLoader?) async -> CGImage? {
        guard let loader, let data = try? await loader.tmdb(rest), !Task.isCancelled else { return nil }
        return await ArtworkImage.decode(data, maxPixels: 1280)
    }
}

/// A title of a person's filmography that is not on the servers: TMDB
/// poster, title, year and role. Focusable like a card, with nothing to open.
/// Port of `KnownForCard.tsx`.
struct KnownForCard: View {
    var credit: KnownFor
    @Environment(\.metrics) private var metrics

    private var label: String { credit.year.map { "\(credit.title) (\($0))" } ?? credit.title }
    private var summary: String { [credit.year.map(String.init), credit.role].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }

    var body: some View {
        Button {} label: { EmptyView() }
            .buttonStyle(Style(credit: credit, summary: summary))
            .flickFocusable {}
            .remembersRemoteFocus()
            .frame(width: metrics.posterWidth)
            .accessibilityLabel(L("\(label), not on your servers"))
    }

    private struct Style: ButtonStyle {
        var credit: KnownFor
        var summary: String

        func makeBody(configuration: Configuration) -> some View {
            FlickFocusHover { focused, hovering in
                Face(credit: credit, summary: summary, focused: focused, hovering: hovering)
                    .scaleEffect(CardFocusTV.drawn ? (configuration.isPressed ? 0.97 : focused ? 1.08 : hovering ? 1.03 : 1) : 1)
                    .flickAnimation(Motion.focus, value: focused)
                    .flickAnimation(Motion.focus, value: hovering)
                    .flickAnimation(Motion.focus, value: configuration.isPressed)
            }
        }
    }

    private struct Face: View {
        var credit: KnownFor
        var summary: String
        var focused: Bool
        var hovering: Bool

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            let drawn = focused && CardFocusTV.drawn
            VStack(alignment: .leading, spacing: 12) {
                Color.white.opacity(0.06)
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay {
                        if let poster = credit.poster {
                            TMDBImage(rest: "w342\(poster)").opacity(0.8)
                        } else {
                            Text(String(credit.title.prefix(1)))
                                .font(.flick(size: 30, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.4))
                        }
                    }
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(drawn ? Color.white : .white.opacity(hovering ? 0.2 : 0.06), lineWidth: drawn ? 3.ui : 1) }
                    .shadow(color: .black.opacity(drawn ? 0.7 : 0.45), radius: drawn ? 22 : 14, y: drawn ? 16 : 10)
                    .tvCardFocus(focused: focused, shape: shape)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: credit.title).font(.flick(size: 15, weight: .semibold)).foregroundStyle(focused || hovering ? Color.white : .white.opacity(0.85))
                    if !summary.isEmpty {
                        Text(verbatim: summary).font(.flick(size: 13)).foregroundStyle(.white.opacity(focused ? 0.75 : 0.5))
                    }
                }
                .lineLimit(1)
                .padding(.horizontal, 2)
                #if os(tvOS)
                .modifier(TVCardLabel(focused: focused))
                #endif
            }
            .contentShape(Rectangle())
        }
    }
}
