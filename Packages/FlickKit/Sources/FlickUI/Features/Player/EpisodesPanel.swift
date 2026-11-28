import SwiftUI
import FlickCore

/// The episodes of the series being watched, one season at a time
/// (`EpisodesPanel.tsx`), in the same card as the player menu (D10):
/// season pills when there are several, then the episodes with their
/// thumbnail and progress, "Now playing" on the current one and a check on
/// the watched ones. Picking one switches the playback to it in place.
///
/// The remote lands on the current episode. The list scrolls past 45 % of
/// the window (`listHeight`).
struct EpisodesPanel: View {
    var series: ItemRef
    var season: ItemRef?
    var currentID: ItemRef
    /// The episodes scroll past this height.
    var listHeight: CGFloat = 360
    var onPick: (ItemRef) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.frostedGlass) private var frosted
    @Environment(\.metrics) private var metrics
    @FocusState private var focus: ItemRef?
    @State private var seasons: [MediaItem]?
    /// A season picked with the pills; else the current episode's, else the first.
    @State private var chosen: ItemRef?
    @State private var episodes: [ItemRef: [MediaItem]] = [:]

    private var shown: ItemRef? { chosen ?? season ?? seasons?.first?.id }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.radius2XL, style: .continuous)
        VStack(alignment: .leading, spacing: 4) {
            if let seasons, seasons.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(seasons, id: \.id) { s in
                            SeasonPill(title: s.title, selected: s.id == shown) { chosen = s.id }
                        }
                    }
                    .padding(4)
                }
                .scrollIndicators(.hidden)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(L("Seasons"))
            }
            list
        }
        .padding(6)
        .frame(maxWidth: 448.ui)
        .background { MenuCard(shape: shape, frosted: frosted) }
        .foregroundStyle(.white)
        .modifier(MenuFocusSection())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Episodes"))
        .task(id: series) {
            seasons = (try? await app.catalog.children(series, kind: .series)) ?? []
        }
        .task(id: shown) {
            guard let shown, episodes[shown] == nil else { return }
            episodes[shown] = (try? await app.catalog.children(shown, kind: .season)) ?? []
        }
    }

    @ViewBuilder private var list: some View {
        let rows = shown.flatMap { episodes[$0] }?.map(app.overridden)
        ScrollViewReader { reader in
            CappedScroll(maxHeight: listHeight, rows: rows.map { max($0.count, 1) * 2 }) {
                if let rows {
                    ForEach(rows, id: \.id) { episode in
                        EpisodeRow(episode: episode, current: episode.id == currentID) { onPick(episode.id) }
                            .focused($focus, equals: episode.id)
                            .id(episode.id)
                    }
                    if rows.isEmpty { note(L("No episodes.")) }
                } else {
                    note(L("Loading…"))
                }
            }
            .onChange(of: rows?.map(\.id), initial: true) { _, ids in
                // The current episode first: in view, and under the remote.
                guard let ids, ids.contains(currentID) else { return }
                reader.scrollTo(currentID, anchor: .center)
                #if os(tvOS)
                // Elsewhere rows only take focus with Full Keyboard Access:
                // asking would only take it from the player.
                focus = currentID
                #endif
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.flick(size: 13))
            .foregroundStyle(.white.opacity(0.55))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
    }
}

/// A season pill (`SeasonChip`): white under focus, white 20 % when
/// selected, a faint fill under the pointer.
private struct SeasonPill: View {
    var title: String
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) { EmptyView() }
            .buttonStyle(Style(title: title, selected: selected))
            .flickFocusable(activate: action)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private struct Style: ButtonStyle {
        var title: String
        var selected: Bool

        func makeBody(configuration: Configuration) -> some View {
            FlickFocusHover { focused, hovering in
                Text(verbatim: title)
                    .font(.flick(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .foregroundStyle(focused ? Color.black : .white.opacity(selected || hovering ? 1 : 0.6))
                    .background(Capsule().fill(.white.opacity(focused ? 1 : selected ? 0.2 : hovering ? 0.1 : 0)))
                    .contentShape(Capsule())
                    .scaleEffect(focused ? 1.04 : 1)
                    .flickAnimation(Motion.focus, value: focused)
                    .flickAnimation(.easeOut(duration: 0.2), value: selected || hovering)
            }
        }
    }
}

/// One episode (`EpisodeRow`): the thumbnail with its progress, "Now
/// playing" or "Episode n" with the runtime, the title, a check once watched.
private struct EpisodeRow: View {
    var episode: MediaItem
    var current: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) { EmptyView() }
            .buttonStyle(Style(episode: episode, current: current))
            .flickFocusable(activate: action)
            .accessibilityLabel(Text(verbatim: episode.title))
            .accessibilityValue(Self.heading(episode, current: current))
            .accessibilityAddTraits(current ? .isSelected : [])
    }

    /// "Now playing", else "Episode 3" (or "Episode"), then " · 42:10".
    static func heading(_ episode: MediaItem, current: Bool) -> String {
        let head = current ? L("Now playing") : episode.episode?.episodeNumber.map { L("Episode \($0)") } ?? L("Episode")
        guard let runtime = episode.runtimeMs, runtime > 0 else { return head }
        return "\(head) · \(Format.clock(ms: runtime))"
    }

    private struct Style: ButtonStyle {
        var episode: MediaItem
        var current: Bool

        func makeBody(configuration: Configuration) -> some View {
            FlickFocusHover { focused, hovering in
                Face(episode: episode, current: current, focused: focused, hovering: hovering)
            }
        }
    }

    private struct Face: View {
        var episode: MediaItem
        var current: Bool
        var focused: Bool
        var hovering: Bool
        @Environment(\.metrics) private var metrics

        private var progress: Double {
            guard !episode.user.played, let runtime = episode.runtimeMs, runtime > 0 else { return 0 }
            return min(1, Double(episode.user.positionMs) / Double(runtime))
        }

        var body: some View {
            HStack(spacing: 12) {
                ZStack(alignment: .bottomLeading) {
                    Color.white.opacity(0.1)
                    if let art = episode.images.thumb ?? episode.images.backdrop {
                        ArtworkImage(art, size: .card)
                    }
                    if progress > 0 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(.black.opacity(0.5))
                                Rectangle().fill(.white).frame(width: geo.size.width * progress)
                            }
                        }
                        .frame(height: 4)
                    }
                }
                .frame(width: 112.ui, height: 63.ui)
                .clipShape(RoundedRectangle(cornerRadius: metrics.radiusLG, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: EpisodeRow.heading(episode, current: current))
                        .font(.flick(size: 11, weight: .semibold))
                        .tracking(0.3)
                        .textCase(.uppercase)
                        .foregroundStyle(focused ? Color.black.opacity(0.55) : .white.opacity(0.55))
                    Text(verbatim: episode.title)
                        .font(.flick(size: 13, weight: .semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if episode.user.played && !current {
                    Image(systemName: "checkmark")
                        .font(.flick(size: 13, weight: .heavy))
                        .opacity(0.6)
                        .accessibilityLabel(L("Watched"))
                }
            }
            .padding(8)
            .foregroundStyle(focused ? Color.black : .white)
            .background {
                RoundedRectangle(cornerRadius: metrics.radiusXL, style: .continuous)
                    .fill(.white.opacity(focused ? 1 : hovering ? 0.1 : 0))
            }
            .contentShape(Rectangle())
            .scaleEffect(focused ? 1.02 : 1)
            .zIndex(focused ? 1 : 0)
            .flickAnimation(Motion.focus, value: focused)
            .flickAnimation(.easeOut(duration: 0.2), value: hovering)
        }
    }
}
