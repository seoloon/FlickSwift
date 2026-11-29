#if os(tvOS)
import SwiftUI
import FlickCore

/// tvOS: a series' seasons as a row of text tabs above the episodes (not the
/// glass `Segmented`). The open one is underlined; focus paints a tab white.
/// Select opens a season.
struct SeasonTabsTV: View {
    var seasons: [Choice<ItemRef>]
    @Binding var selection: ItemRef
    @Environment(\.metrics) private var metrics

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8.ui) {
                ForEach(seasons, id: \.value) { season in
                    Button { selection = season.value } label: { Text(season.label) }
                        .buttonStyle(TextTabStyleTV(active: season.value == selection))
                        .accessibilityAddTraits(season.value == selection ? .isSelected : [])
                }
            }
            .padding(.vertical, 12.ui)
        }
        .contentMargins(.horizontal, metrics.gutter, for: .scrollContent)
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Seasons"))
        // The whole width: up from any episode reaches the tabs.
        .tvFocusSection()
    }
}

/// A text tab (seasons, the player's info panel): the open one underlined,
/// the focused one a white pill.
struct TextTabStyleTV: ButtonStyle {
    var active: Bool

    func makeBody(configuration: Configuration) -> some View {
        FlickInteractive { focused in
            VStack(spacing: 6.ui) {
                configuration.label
                    .font(.flick(size: 20, weight: .semibold))
                    .foregroundStyle(focused ? Color.black : .white.opacity(active ? 1 : 0.6))
                    .padding(.horizontal, 20.ui)
                    .padding(.vertical, 10.ui)
                    .background(focused ? Color.white : .clear, in: Capsule())
                Rectangle()
                    .fill(active ? Color.white : .clear)
                    .frame(height: 3.ui)
                    .padding(.horizontal, 20.ui)
            }
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .flickAnimation(Motion.focus, value: focused)
            .flickAnimation(Motion.focus, value: configuration.isPressed)
        }
    }
}

/// tvOS: the overview of the episode the remote is on, under the shelf (two lines).
struct EpisodeSummaryTV: View {
    var episodes: [MediaItem]
    @Environment(AmbientState.self) private var ambient: AmbientState?
    @Environment(\.metrics) private var metrics

    /// The focused card tells the ambience which item it is (`MediaCard`).
    private var focusedEpisode: MediaItem? { episodes.first { $0.id == ambient?.item } }

    var body: some View {
        Text(focusedEpisode?.overview ?? "")
            .font(.flick(size: 16)).lineSpacing(4)
            .foregroundStyle(.white.opacity(0.75))
            .lineLimit(2, reservesSpace: true)
            .frame(maxWidth: 896.ui, alignment: .leading)
            .padding(.horizontal, metrics.gutter)
            .padding(.top, -16.ui)
            .accessibilityHidden(focusedEpisode?.overview == nil)
    }
}
#endif
