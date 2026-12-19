import SwiftUI
import FlickCore
import FlickPlayer

/// The player's single settings menu (`PlayerMenu.tsx`, like Apple's
/// player): a root page with Audio, Subtitles, Video, Display resolution,
/// Network limit and Playback Info, each opening a page that slides in
/// (±48 pt, 4 pt blur, the panel spring) while the card's height follows.
///
/// A card anchored above the bottom bar on the right, `min(384, width − 64)`
/// wide: 2xl corners, 6 pt padding and xl rows, so every row stays
/// concentric with the card. Frosted glass tinted dark (D10); with
/// *Frosted glass* off, the desktop's 75 % black card.
///
/// Back or Left on a page returns to the root, on the row it came from
/// (`PlayerModel.handle`, `PlayerModel.menuPage`).
struct PlayerMenu: View {
    enum Page: Hashable, Sendable {
        case root, audio, subtitles, video, resolution, quality, info

        /// The page's header (`titles`).
        var title: String {
            switch self {
            case .root: ""
            case .audio: L("Audio")
            case .subtitles: L("Subtitles")
            case .video: L("Video")
            case .resolution: L("Display resolution")
            case .quality: L("Network limit")
            case .info: L("Playback Info")
            }
        }
    }

    /// A row of the root page.
    struct Row: Hashable, Sendable {
        var page: Page
        var label: String
        var value: String
    }

    let model: PlayerModel
    /// Lists scroll past this height (the desktop's 40 % of the window).
    var listHeight: CGFloat
    /// The room above the bar: a taller page scrolls (an iPhone in landscape
    /// with several audio tracks over the boost and delay rows).
    var maxHeight: CGFloat

    @Environment(AppModel.self) private var app
    @Environment(\.frostedGlass) private var frosted
    @Environment(\.metrics) private var metrics
    @FocusState private var focus: MenuFocus?
    /// The page the root was left for: its row takes focus on the way back.
    @State private var cameFrom: Page?
    /// The height of the page on screen; the card follows it.
    @State private var height: CGFloat?

    var body: some View {
        let page = model.menuPage
        let shape = RoundedRectangle(cornerRadius: metrics.radius2XL, style: .continuous)
        ScrollView {
        ZStack(alignment: .top) {
            content(page)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured in
                    // The page leaving keeps reporting while it slides out.
                    if page == model.menuPage { height = measured }
                }
                .id(page)
                .transition(.menuSlide(page == .root ? -48 : 48))
        }
        }
        .scrollDisabled((height ?? 0) <= maxHeight)
        .scrollIndicators(.hidden)
        .frame(height: height.map { min($0, maxHeight) }, alignment: .top)
        .padding(6)
        .frame(maxWidth: 384.ui)
        .clipShape(shape)
        .background { MenuCard(shape: shape, frosted: frosted) }
        .font(.flick(size: 13))
        .foregroundStyle(.white)
        .flickAnimation(Motion.panel, value: page)
        .flickAnimation(Motion.panel, value: height)
        // Focus stays in the card while it is open (the desktop's `FocusGroup
        // boundary`); on tvOS the bar beneath is also out of reach (`PlayerScreen`).
        .modifier(MenuFocusSection())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Playback settings"))
    }

    @ViewBuilder private func content(_ page: Page) -> some View {
        if page == .root {
            root
        } else {
            VStack(alignment: .leading, spacing: 2) {
                MenuRow(page.title, action: { model.menuPage = .root }) { _ in
                    Image(systemName: "chevron.left").font(.flick(size: 13, weight: .semibold)).opacity(0.6)
                    Text(page.title).fontWeight(.semibold)
                }
                .focused($focus, equals: .back)
                .accessibilityHint(L("Back"))
                MenuDivider()
                switch page {
                case .audio:
                    TrackPage(model: model, kind: .audio, listHeight: listHeight, focus: $focus)
                    MenuDivider()
                    BoostBlock(model: model)
                    DelayRow(model: model, kind: .audio)
                case .subtitles:
                    SubtitlePage(model: model, listHeight: listHeight, focus: $focus)
                    MenuDivider()
                    DelayRow(model: model, kind: .subtitles)
                case .video: TrackPage(model: model, kind: .video, listHeight: listHeight, focus: $focus)
                case .resolution: ResolutionPage(model: model, listHeight: listHeight, focus: $focus)
                case .quality: QualityPage(model: model, listHeight: listHeight, focus: $focus)
                case .info: PlaybackInfoPage(model: model, listHeight: listHeight * 1.05, focus: $focus)
                case .root: EmptyView()
                }
            }
        }
    }

    private var root: some View {
        let rows = Self.rows(tracks: model.snapshot?.tracks ?? [], decision: model.snapshot?.decision, settings: app.settings,
                             source: model.session.source, subtitle: model.subtitleStream)
        return VStack(spacing: 2) {
            ForEach(rows, id: \.page) { row in
                MenuRow(row.label, action: { open(row.page) }) { focused in
                    Text(row.label).fontWeight(.medium).fixedSize()
                    Spacer(minLength: 8)
                    Text(row.value)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(focused ? Color.black.opacity(0.55) : .white.opacity(0.55))
                    Image(systemName: "chevron.right").font(.flick(size: 13, weight: .semibold)).opacity(0.5)
                }
                .focused($focus, equals: .page(row.page))
                .accessibilityValue(row.value)
            }
        }
        .onAppear {
            // Back on the row the page was opened from; else the first.
            let target = cameFrom.flatMap { from in rows.first { $0.page == from } } ?? rows.first
            if let target { focus = .page(target.page) }
        }
    }

    /// Enters a page from the root; Back (whichever way) lands on its row.
    private func open(_ page: Page) {
        model.poke()
        cameFrom = page
        model.menuPage = page
    }
}

// MARK: - Rows and labels (pure)

extension PlayerMenu {
    /// The root page: Audio (its track, with ` · <boost> %` when the boost
    /// works), Subtitles ("Off"), Video only with several video tracks,
    /// Display resolution, Network limit, Playback Info (the strategy).
    /// Subtitles name the server's stream the session plays (`subtitle`, in
    /// `source`); without a source, the engine's selected track.
    nonisolated static func rows(tracks: [Track], decision: PlaybackDecision?, settings: FlickCore.Settings, source: MediaSource? = nil, subtitle: Int? = nil,
                     locale: Locale = .autoupdatingCurrent) -> [Row] {
        func selected(_ kind: TrackType) -> Track? { tracks.first { $0.kind == kind && $0.selected } }
        let videos = tracks.filter { $0.kind == .video }
        let audio = selected(.audio).map { label($0, locale: locale).title } ?? "—"
        let boost = settings.audio.volumeBoost && boostUnavailable(decision) == nil
        let subtitles: String =
            if let source {
                subtitle.flatMap { i in source.subtitles.first { $0.index == i } }.map { label($0, locale: locale).title } ?? L("Off")
            } else {
                selected(.sub).map { label($0, locale: locale).title } ?? L("Off")
            }
        let height = sourceHeight(tracks: tracks, source: source, decision: decision)
        let shown = Quality.displaySelected(settings.video.maxResolution, sourceHeight: height)
        var rows = [
            Row(page: .audio, label: L("Audio"), value: boost ? L("\(audio) · \(settings.audio.volumeBoostPercent) %") : audio),
            Row(page: .subtitles, label: L("Subtitles"), value: subtitles),
        ]
        if videos.count > 1, let video = selected(.video) ?? videos.first {
            rows.append(Row(page: .video, label: L("Video"), value: label(video, locale: locale).detail))
        }
        rows += [
            Row(page: .resolution, label: L("Display resolution"), value: Quality.displayTiers(sourceHeight: height).first { $0.height == shown }?.label ?? ""),
            Row(page: .quality, label: L("Network limit"), value: Quality.text(Quality.tier(for: settings.playback.maxBitrate))),
            Row(page: .info, label: L("Playback Info"), value: decision.map { Explain.strategy($0.label).title } ?? ""),
        ]
        return rows
    }

    /// The picture's height for the display limit: the video track playing
    /// (else the first), else the server's decided video stream.
    nonisolated static func sourceHeight(tracks: [Track], source: MediaSource?, decision: PlaybackDecision?) -> Int? {
        let videos = tracks.filter { $0.kind == .video }
        if let height = (videos.first { $0.selected } ?? videos.first)?.height { return height }
        guard let source else { return nil }
        let stream = decision?.videoStream.flatMap { i in source.video.first { $0.index == i } } ?? source.primaryVideo
        return stream?.height
    }

    /// Why *Volume Boost* cannot work now, `nil` when it can: an untouched
    /// bitstream reaches the receiver as it is (the desktop's hint), and the
    /// system player has no gain stage (D14).
    nonisolated static func boostUnavailable(_ decision: PlaybackDecision?) -> String? {
        guard let decision else { return nil }
        if case .bitstream(_, _, reencoded: false) = decision.audio { return L("Not available while your receiver decodes the sound.") }
        if decision.engine == .native { return L("Not available with the system player.") }
        return nil
    }

    /// Why *Audio delay* / *Subtitle delay* are off: mpv shifts them, the system player cannot.
    nonisolated static func delayUnavailable(_ decision: PlaybackDecision?) -> String? {
        decision?.engine == .native ? L("Not available with the system player.") : nil
    }

    /// A delay as the row shows it: "0 s", "+0.3 s", "−1.2 s".
    nonisolated static func delayLabel(seconds: Double) -> String {
        let tenths = Int((seconds * 10).rounded())
        if tenths == 0 { return "0 s" }
        return (tenths > 0 ? "+" : "−") + String(format: "%.1f s", Double(abs(tenths)) / 10)
    }

    /// The hint under *Volume Boost*.
    /// The desktop says "Louder than 100 %, without clipping." thanks to its
    /// `alimiter`; this build has none, so the gain can clip and the claim is
    /// dropped (ruling R-T15-1, after R-T1-1). Restore it with a limiter.
    nonisolated static func boostHint(_ decision: PlaybackDecision?) -> String {
        boostUnavailable(decision) ?? L("Louder than 100 %.")
    }

    /// `trackLabel`: the language in full and the title as the title (else
    /// "Track n"); codec, channels, size, Forced and External as the detail.
    nonisolated static func label(_ track: Track, locale: Locale = .autoupdatingCurrent) -> (title: String, detail: String) {
        let detail = [
            track.codec?.uppercased(),
            track.kind == .audio ? track.channels.map(Format.channels) : nil,
            track.kind == .video ? track.width.flatMap { w in track.height.map { "\(w)×\($0)" } } : nil,
            track.forced ? L("Forced") : nil,
            track.externalURL != nil ? L("External") : nil,
        ]
        return (title(language: track.language, title: track.title, number: track.engineID, locale: locale), join(detail))
    }

    /// The same for a server subtitle stream, with SDH for the hearing impaired.
    nonisolated static func label(_ stream: SubtitleStream, locale: Locale = .autoupdatingCurrent) -> (title: String, detail: String) {
        let detail = [
            stream.format == .other ? nil : stream.format.rawValue.uppercased(),
            stream.forced ? L("Forced") : nil,
            stream.hearingImpaired ? L("SDH") : nil,
            stream.external ? L("External") : nil,
        ]
        return (title(language: stream.language, title: stream.title, number: stream.index, locale: locale), join(detail))
    }

    private nonisolated static func title(language: String?, title: String?, number: Int, locale: Locale) -> String {
        let name = language.flatMap { $0.isEmpty ? nil : locale.localizedString(forIdentifier: $0) ?? $0.uppercased() }
        let parts = [name, title].compactMap { $0?.isEmpty == false ? $0 : nil }
        return parts.isEmpty ? L("Track \(number)") : parts.joined(separator: " — ")
    }

    private nonisolated static func join(_ parts: [String?]) -> String {
        parts.compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
    }
}

// MARK: - Shared pieces

/// What has focus in the menu.
enum MenuFocus: Hashable, Sendable {
    case page(PlayerMenu.Page)
    /// A page's header row (back to the root).
    case back
    case choice(String)
    /// Technical Details / Fewer Details.
    case details
}

/// A row of any page: white under focus with a slight lift, a faint fill
/// under the pointer (`Row`).
struct MenuRow<Label: View>: View {
    /// What VoiceOver reads: the style draws the row, so the button's own
    /// label is empty and replaced by this one (once, not with the drawn texts).
    var title: String
    var action: () -> Void
    @ViewBuilder var label: (_ focused: Bool) -> Label

    init(_ title: String, action: @escaping () -> Void, @ViewBuilder label: @escaping (_ focused: Bool) -> Label) {
        self.title = title
        self.action = action
        self.label = label
    }

    var body: some View {
        Button(action: action) { EmptyView() }
            .buttonStyle(MenuRowStyle(label: label))
            .flickFocusable(activate: action)
            .accessibilityLabel(title)
    }
}

private struct MenuRowStyle<Label: View>: ButtonStyle {
    var label: (_ focused: Bool) -> Label

    func makeBody(configuration: Configuration) -> some View {
        FlickFocusHover { focused, hovering in
            MenuRowFace(focused: focused, hovering: hovering) { label(focused) }
        }
    }
}

private struct MenuRowFace<Label: View>: View {
    var focused: Bool
    var hovering: Bool
    @ViewBuilder var label: Label
    @Environment(\.metrics) private var metrics

    var body: some View {
        HStack(spacing: 10) { label }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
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

/// A radio row: check mark, title and an optional detail line (`Choice`).
struct MenuChoice: View {
    var title: String
    var detail: String?
    var selected: Bool
    var action: () -> Void

    var body: some View {
        MenuRow(title, action: action) { focused in
            ZStack {
                if selected {
                    Image(systemName: "checkmark").font(.flick(size: 12, weight: .heavy)).transition(.scale)
                }
            }
            .frame(width: 16, height: 16)
            .flickAnimation(Motion.focus, value: selected)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium).lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.flick(size: 11))
                        .lineLimit(1)
                        .foregroundStyle(focused ? Color.black.opacity(0.55) : .white.opacity(0.55))
                }
            }
        }
        .accessibilityValue(detail ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// `focusSection()` where it exists (macOS, tvOS; not iOS / iPadOS).
struct MenuFocusSection: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content
        #else
        content.focusSection()
        #endif
    }
}

/// The hairline between a page's header and its content.
struct MenuDivider: View {
    var body: some View {
        Rectangle().fill(.white.opacity(0.1)).frame(height: 1).padding(.horizontal, 12).padding(.vertical, 4)
    }
}

/// The card behind the player's menu, the Episodes panel and Up Next
/// (D10): dark-tinted glass, or the desktop's 75 % black with *Frosted
/// glass* off. The shadow is the desktop's (menu and panel: 80 px at 80 %;
/// Up Next: 60 px at 90 %).
struct MenuCard<S: InsettableShape>: View {
    var shape: S
    var frosted: Bool
    var shadowRadius: CGFloat = 40
    var shadowOpacity: Double = 0.8

    var body: some View {
        ZStack {
            if frosted {
                Color.clear.flickGlass(.strong, in: shape)
            } else {
                shape.fill(.black.opacity(0.75))
                    .overlay { shape.strokeBorder(.white.opacity(0.08), lineWidth: 1) }
            }
        }
        .shadow(color: .black.opacity(shadowOpacity), radius: shadowRadius, y: 30)
    }
}

private struct MenuSlide: ViewModifier {
    var x: CGFloat
    var on: Bool

    func body(content: Content) -> some View {
        content.offset(x: on ? x : 0).blur(radius: on ? 4 : 0).opacity(on ? 0 : 1)
    }
}

extension AnyTransition {
    /// A menu page coming or going: the root always slides on the left, a
    /// page on the right (`slide`, ±48 pt with a 4 pt blur).
    static func menuSlide(_ x: CGFloat) -> AnyTransition {
        .modifier(active: MenuSlide(x: x, on: true), identity: MenuSlide(x: x, on: false))
    }
}
