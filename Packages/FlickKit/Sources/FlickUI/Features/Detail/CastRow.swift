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
                LazyHStack(alignment: .top, spacing: 24) {
                    ForEach(Array(credits.enumerated()), id: \.offset) { _, credit in
                        Person(credit: credit, from: from)
                    }
                }
                .padding(.top, 20)
                .padding(.bottom, 32)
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
            Button(action: open) { face }
                .buttonStyle(FlickPressStyle(pressedScale: 0.97))
                .flickFocusable(activate: open)
                .remembersRemoteFocus()
                .accessibilityLabel(credit.name)
                .accessibilityValue(credit.character ?? credit.role.label)
        }

        private func open() { router?.go(.person(credit.person, name: credit.name, from: from)) }

        private var face: some View {
            VStack(spacing: 10) {
                ZStack {
                    if credit.image != nil {
                        ArtworkImage(credit.image, size: .tiny)
                    } else {
                        Color.white.opacity(0.08)
                        Text(String(credit.name.prefix(1)))
                            .font(.flick(size: 28, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
                .frame(width: 96, height: 96)
                .clipShape(Circle())
                .overlay { Circle().strokeBorder(.white.opacity(0.1), lineWidth: 1) }
                .shadow(color: .black.opacity(0.5), radius: 14, y: 10)
                VStack(spacing: 2) {
                    Text(credit.name)
                        .font(.flick(size: 14, weight: .semibold))
                        .lineLimit(2)
                    Text(credit.character ?? credit.role.label)
                        .font(.flick(size: 12))
                        .foregroundStyle(Theme.mutedForeground)
                        .lineLimit(2)
                }
                .multilineTextAlignment(.center)
                .lineSpacing(0)
            }
            .frame(width: 112)
            .contentShape(Rectangle())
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
