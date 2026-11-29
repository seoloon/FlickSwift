import SwiftUI
import FlickCore

/// "Cast & Crew": round portraits with the name and the role. Port of `Cast`
/// in `Detail.tsx`. Each person opens their page (`personPath`), remembering
/// the title it was opened from (`from`).
struct CastRow: View {
    var credits: [Credit]
    /// The title whose cast this is.
    var from: ItemRef?
    @Environment(\.metrics) private var metrics

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("Cast & Crew"))
                .font(.flick(size: 21, weight: .semibold))
                .tracking(-0.4)
                .padding(.horizontal, metrics.gutter)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 24.ui) {
                    ForEach(Array(credits.enumerated()), id: \.offset) { _, credit in
                        Person(credit: credit, from: from)
                    }
                }
                // Room for a lifted portrait and its shadow.
                .padding(.top, 20.ui)
                .padding(.bottom, 32.ui)
            }
            .contentMargins(.horizontal, metrics.gutter, for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollEdgeFade(.horizontal, size: metrics.gutter)
            .tvFocusSection()
        }
    }

    private struct Person: View {
        var credit: Credit
        var from: ItemRef?
        @Environment(Router.self) private var router: Router?

        var body: some View {
            Button(action: open) { EmptyView() }
                .buttonStyle(FaceStyle(credit: credit))
                .flickFocusable(activate: open)
                .remembersRemoteFocus()
                .accessibilityLabel(credit.name)
                .accessibilityValue(credit.character ?? credit.role.label)
        }

        private func open() { router?.go(.person(credit.person, name: credit.name, from: from)) }
    }

    /// The portrait at the Frame scale. Focus is unmistakable from the sofa:
    /// the portrait lifts, takes a white ring and a deeper shadow, and its
    /// name turns full white while the others stay muted. Always drawn, tvOS
    /// included: the system's lift (`CardFocusTV.native`) put a rounded square
    /// platter around the round portrait.
    private struct FaceStyle: ButtonStyle {
        var credit: Credit

        func makeBody(configuration: Configuration) -> some View {
            FlickFocusHover { focused, hovering in
                let lifted = focused || hovering
                let drawn = focused
                VStack(spacing: 10.ui) {
                    ZStack {
                        if credit.image != nil {
                            ArtworkImage(credit.image, size: .card)  // ~245 px on a 2x screen: .tiny (160) was soft
                        } else {
                            Color.white.opacity(0.08)
                            Text(verbatim: String(credit.name.prefix(1)))
                                .font(.flick(size: 28, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.5))
                        }
                    }
                    .frame(width: 96.ui, height: 96.ui)
                    .clipShape(Circle())
                    .overlay {
                        Circle().strokeBorder(drawn ? Color.white : .white.opacity(hovering ? 0.3 : 0.1), lineWidth: drawn ? 3.ui : 1)
                    }
                    .shadow(color: .black.opacity(drawn ? 0.7 : 0.5), radius: drawn ? 22 : 14, y: drawn ? 16 : 10)
                    .scaleEffect(configuration.isPressed ? 1.02 : focused ? 1.12 : hovering ? 1.04 : 1)
                    VStack(spacing: 2) {
                        Text(credit.name)
                            .font(.flick(size: 14, weight: .semibold))
                            .foregroundStyle(lifted ? Color.white : .white.opacity(0.85))
                            .lineLimit(2)
                        Text(credit.character ?? credit.role.label)
                            .font(.flick(size: 12))
                            .foregroundStyle(lifted ? Color.white.opacity(0.75) : Theme.mutedForeground)
                            .lineLimit(2)
                    }
                    .multilineTextAlignment(.center)
                    .lineSpacing(0)
                    #if os(tvOS)
                    .modifier(TVCardLabel(focused: focused))
                    #else
                    .offset(y: focused ? 8.ui : 0)
                    #endif
                }
                .frame(width: 120.ui)
                .contentShape(Rectangle())
                .flickAnimation(Motion.focus, value: focused)
                .flickAnimation(Motion.focus, value: hovering)
                .flickAnimation(Motion.focus, value: configuration.isPressed)
            }
        }
    }
}

extension PersonRole {
    /// "Actor", "Guest star": how a credit without a character names its job.
    var label: String {
        switch self {
        case .actor: L("Actor")
        case .director: L("Director")
        case .writer: L("Writer")
        case .producer: L("Producer")
        case .composer: L("Composer")
        case .guestStar: L("Guest star")
        case .other: L("Crew")
        }
    }
}
