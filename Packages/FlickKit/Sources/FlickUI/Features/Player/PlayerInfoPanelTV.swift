#if os(tvOS)
import SwiftUI
import FlickCore
import FlickPlayer

/// tvOS: the player's info panel, a glass band across the top of the screen
/// (40 % of its height) that stands in for the menu. Down on the timeline
/// opens it (`PlayerModel.handle`); only Back closes it, so up from the
/// tabs never leaves it by mistake.
/// Its tabs are Info (title, episode, overview, "Ends at"), Audio, Subtitles
/// and Playback, whose pages are the menu's (`PlayerMenuPages`). Select
/// opens a tab; Back on a Playback page returns to its list.
struct PlayerInfoPanelTV: View {
    enum Tab: Hashable, Sendable, CaseIterable {
        case info, audio, subtitles, playback

        var title: String {
            switch self {
            case .info: L("Info")
            case .audio: L("Audio")
            case .subtitles: L("Subtitles")
            case .playback: L("Playback")
            }
        }

        /// The tab a menu page belongs to (a demo launch opens on a page, `PlayerDemo.openMenu`).
        init(_ page: PlayerMenu.Page) {
            switch page {
            case .root: self = .info
            case .audio: self = .audio
            case .subtitles: self = .subtitles
            case .video, .resolution, .quality, .info: self = .playback
            }
        }
    }

    let model: PlayerModel
    var focus: FocusState<PlayerFocus?>.Binding
    /// The panel's height: 40 % of the screen.
    var height: CGFloat

    @Environment(AppModel.self) private var app
    @Environment(\.frostedGlass) private var frosted
    @Environment(\.metrics) private var metrics
    @State private var tab: Tab
    @FocusState private var rows: MenuFocus?
    /// The Playback page left for: its row takes focus on the way back.
    @State private var cameFrom: PlayerMenu.Page?
    /// A slider of the right column has focus (`ArrowsHeldKey`): the list on
    /// the left is out of reach, so left lowers the value instead of moving there.
    @State private var arrowsHeld = false

    init(model: PlayerModel, focus: FocusState<PlayerFocus?>.Binding, height: CGFloat) {
        self.model = model
        self.focus = focus
        self.height = height
        _tab = State(initialValue: Tab(model.menuPage))
    }

    /// The width of a list or of the overview.
    private var column: CGFloat { 720.ui }

    /// What a list may take under the tabs before it scrolls.
    private var listHeight: CGFloat { max(120.ui, height - 140.ui) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.radius2XL, style: .continuous)
        VStack(alignment: .leading, spacing: 12.ui) {
            tabs
            content
                .font(.flick(size: 13))
                // One region across the panel: down from any tab (Playback, far right) reaches the rows.
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()
        }
        .padding(16.ui)
        .frame(maxWidth: .infinity, maxHeight: height, alignment: .topLeading)
        .clipShape(shape)
        .background { MenuCard(shape: shape, frosted: frosted) }
        .foregroundStyle(.white)
        .flickAnimation(Motion.panel, value: tab)
        .flickAnimation(Motion.panel, value: model.menuPage)
        // Focus stays in the panel while it is open; the bar beneath is disabled (`PlayerScreen`).
        .focusSection()
        .accessibilityElement(children: .contain)
        .onAppear { focus.wrappedValue = .infoTab(tab) }
        // Up from the content reaches the tabs at the tab under it (Playback above
        // Volume Boost): it lands on the open tab instead. Along the tabs, as pressed.
        .onChange(of: focus.wrappedValue) { was, now in
            guard was == nil, case .infoTab(let reached)? = now, reached != tab else { return }
            focus.wrappedValue = .infoTab(tab)
        }
    }

    private var tabs: some View {
        HStack(spacing: 8.ui) {
            ForEach(Tab.allCases, id: \.self) { each in
                Button { open(each) } label: { Text(each.title) }
                    .buttonStyle(TextTabStyleTV(active: each == tab))
                    // As wide as its title: the underline would stretch each tab to a quarter of the panel.
                    .fixedSize()
                    .focused(focus, equals: .infoTab(each))
                    .accessibilityAddTraits(each == tab ? .isSelected : [])
            }
        }
        .tvFocusRow()
    }

    private func open(_ next: Tab) {
        model.poke()
        cameFrom = nil
        model.menuPage = .root
        tab = next
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .info: info.frame(maxWidth: column, alignment: .leading)
        case .audio:
            // Side by side: the tracks keep the panel's whole height, the settings use the width beside them.
            columns {
                TrackPage(model: model, kind: .audio, listHeight: listHeight, focus: $rows)
            } side: {
                BoostBlock(model: model)
                DelayRow(model: model, kind: .audio)
            }
        case .subtitles:
            columns {
                SubtitlePage(model: model, listHeight: listHeight, focus: $rows)
            } side: {
                DelayRow(model: model, kind: .subtitles)
            }
        case .playback: playback
        }
    }

    /// A list on the left, its settings (or its page) on the right.
    private func columns(sideWidth: CGFloat? = nil, @ViewBuilder list: () -> some View,
                         @ViewBuilder side: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 48.ui) {
            list()
                .frame(maxWidth: column)
                .disabled(arrowsHeld)
                .environment(\.heldAside, arrowsHeld)
            VStack(alignment: .leading, spacing: 0) { side() }
                .frame(maxWidth: sideWidth ?? 480.ui, alignment: .leading)
                .focusSection()
        }
        .onPreferenceChange(ArrowsHeldKey.self) { held in
            MainActor.assumeIsolated { arrowsHeld = held }
        }
    }

    // MARK: Info

    @ViewBuilder private var info: some View {
        // Scrolls line by line: each paragraph of the overview takes focus (`readableLine`).
        ScrollView {
        VStack(alignment: .leading, spacing: 8.ui) {
            if let item = model.item {
                Text(item.episode.flatMap(\.seriesTitle) ?? item.title)
                    .font(.flick(size: 28, weight: .bold))
                    .lineLimit(1)
                if let subtitle = PlayerBottomBar.subtitle(item) {
                    Text(subtitle)
                        .font(.flick(size: 18))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                if let overview = item.overview, !overview.isEmpty {
                    ForEach(Array(overview.split(whereSeparator: \.isNewline).enumerated()), id: \.offset) { _, paragraph in
                        Text(paragraph)
                            .font(.flick(size: 18))
                            .lineSpacing(4.ui)
                            .foregroundStyle(.white.opacity(0.8))
                            .readableLine()
                    }
                }
            }
            if let duration = model.timeline.durationMs, duration > 0 {
                Text(L("Ends at \(Format.endTime(leftMs: duration - model.positionMs))"))
                    .font(.flick(size: 16).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .padding(.horizontal, 12.ui)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: Playback

    /// The menu's other pages: Video (several video tracks), Display
    /// resolution, Network limit, Playback Info.
    private static let playbackPages: Set<PlayerMenu.Page> = [.video, .resolution, .quality, .info]

    /// The list stays on the left; the page picked opens beside it, on the
    /// right (select a row, then right into the page). Back closes the page,
    /// back on its row.
    @ViewBuilder private var playback: some View {
        let page = model.menuPage
        let list = PlayerMenu.rows(tracks: model.snapshot?.tracks ?? [], decision: model.snapshot?.decision, settings: app.settings,
                                   source: model.session.source, subtitle: model.subtitleStream)
            .filter { Self.playbackPages.contains($0.page) }
        columns(sideWidth: column) {
            VStack(spacing: 2) {
                ForEach(list, id: \.page) { row in
                    MenuRow(row.label, action: { model.poke(); cameFrom = row.page; model.menuPage = row.page }) { focused in
                        Text(row.label).fontWeight(.medium).fixedSize()
                        Spacer(minLength: 8)
                        Text(row.value)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .foregroundStyle(focused ? Color.black.opacity(0.55) : .white.opacity(0.55))
                        Image(systemName: "chevron.right").font(.flick(size: 13, weight: .semibold))
                            // Full while its page is open beside it.
                            .opacity(page == row.page ? 1 : 0.5)
                    }
                    .focused($rows, equals: .page(row.page))
                    .accessibilityValue(row.value)
                    .accessibilityAddTraits(page == row.page ? .isSelected : [])
                }
            }
        } side: {
            switch page {
            case .video: TrackPage(model: model, kind: .video, listHeight: listHeight, focus: $rows)
            case .resolution: ResolutionPage(model: model, listHeight: listHeight, focus: $rows)
            case .quality: QualityPage(model: model, listHeight: listHeight, focus: $rows)
            case .info: PlaybackInfoPage(model: model, listHeight: listHeight, focus: $rows)
            case .root, .audio, .subtitles: EmptyView()
            }
        }
        // The page closed under the remote (Back): its row takes the focus.
        .onChange(of: page) { _, now in
            if now == .root, let cameFrom { rows = .page(cameFrom) }
        }
    }
}
#endif
