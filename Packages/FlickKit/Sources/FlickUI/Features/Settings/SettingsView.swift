import SwiftUI

/// The sections of Settings, in the desktop's order. General only holds *Start in Flick Frame*, so it is
/// listed where Flick Frame can be left (macOS, iPad), and Updates is
/// dropped (spec §5). Ids and titles are the desktop's (`Settings.tsx`).
enum SettingsSection: String, CaseIterable, Hashable, Sendable {
    case general, appearance, playback, audio, video, subtitles, servers, metadata, flickserver, profiles, network, controls, privacy, advanced

    var title: String {
        switch self {
        case .general: L("General")
        case .appearance: L("Appearance")
        case .playback: L("Playback")
        case .audio: L("Audio")
        case .video: L("Video & HDR")
        case .subtitles: L("Subtitles")
        case .servers: L("Servers")
        case .metadata: L("Metadata")
        case .flickserver: L("Flick Server")
        case .profiles: L("Profiles")
        case .network: L("Network & Cache")
        case .controls: L("Controls")
        case .privacy: L("Notifications & Privacy")
        case .advanced: L("Advanced")
        }
    }

    /// The SF Symbol drawn large at the head of the sections column (tvOS).
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintbrush"
        case .playback: "play.rectangle"
        case .audio: "speaker.wave.2"
        case .video: "sparkles.tv"
        case .subtitles: "captions.bubble"
        case .servers: "server.rack"
        case .metadata: "text.magnifyingglass"
        case .flickserver: "person.2.wave.2"
        case .profiles: "person.crop.circle"
        case .network: "network"
        case .controls: "gamecontroller"
        case .privacy: "hand.raised"
        case .advanced: "wrench.and.screwdriver"
        }
    }

    /// Port of `sectionFromParam`: a section id, or one that was merged into
    /// another (old links still land); `nil` for anything else.
    init?(param: String?) {
        guard let param else { return nil }
        let moved = ["hdr": "video", "cache": "network", "performance": "appearance", "keyboard": "controls", "controller": "controls",
                     "notifications": "privacy", "debug": "advanced", "watch": "flickserver", "downloads": "flickserver"]
        self.init(rawValue: moved[param] ?? param)
    }

    /// The sections listed: every one (General only where Flick Frame can be
    /// left), or in "Your Preferences" only those saved for the profile in
    /// use (the desktop's `PERSONAL`). A link to a hidden section lands as an unknown one.
    @MainActor static func shown(personal: Bool) -> [SettingsSection] {
        personal ? allCases.filter { [.appearance, .playback, .subtitles].contains($0) }
            : allCases.filter { $0 != .general || FrameMode.available }
    }
}

/// How a section's pane is drawn: its title, a Back button on a phone, and
/// whether a sections column sits to its left.
struct PaneConfig {
    var title: String
    var back: (() -> Void)?
    var wide: Bool
}

/// A section's scroller: title, then the groups, in a column of at most 768 pt.
struct SettingsPane<Content: View>: View {
    var config: PaneConfig
    @ViewBuilder var content: Content
    @Environment(\.metrics) private var metrics
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    init(_ config: PaneConfig, @ViewBuilder content: () -> Content) {
        self.config = config
        self.content = content()
    }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 32) {
                if let back = config.back { FlickButton(icon: "arrow.left", size: .icon, label: L("Back"), action: back) }
                Text(config.title)
                    .font(.flick(size: config.wide ? 24 : 34, weight: .bold))
                    .tracking(-0.4)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, config.wide ? 12 : 0)
                content
            }
            .frame(maxWidth: 768.ui, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, config.wide ? 0 : metrics.gutter)
            .padding(.trailing, metrics.gutter)
            .padding(.top, metrics.pageTop)
            .padding(.bottom, 96)
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 12)
        }
        .task(id: config.title) {
            shown = false
            withAnimation(Motion.reduced(Motion.enter, intensity: intensity, reduceMotion: reduceMotion)) { shown = true }
        }
    }
}

/// Settings. macOS, tvOS and iPad in regular width: sections on the left,
/// the section's rows on the right (the desktop). iPhone and compact
/// widths: the list of sections, then the section's page.
struct SettingsView: View {
    /// The section the route asked for (`Route.settings(section:)`).
    var section: String?
    /// "Your Preferences" (`Route.settings(personal:)`): the profile's own sections.
    var personal = false
    /// The tab of Flick Server (`Route.settings(tab:)`).
    var tab: String?
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @Environment(\.metrics) private var metrics
    /// The width this screen has (after the sidebar): the sections column needs room for the rows beside it.
    @State private var width: CGFloat = 1_000

    @State private var selected: SettingsSection?
    @State private var licences = false
    /// tvOS: a row of the pane holds left / right (`ArrowsHeldKey`): the column is out of reach.
    @State private var arrowsHeld = false
    /// tvOS: down from the bar is on its way to the column. The engine first lands on the
    /// row under the gear; should it hold the arrows, the column must still take the focus.
    @State private var enteringFromBar = false
    /// tvOS: the section under the remote's focus in the sections column.
    @FocusState private var sectionFocus: SettingsSection?
    #if os(tvOS)
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.resetFocus) private var resetFocus
    @Namespace private var focusScope
    /// A `flickserver://` link was opened: the focus goes to Flick Server once the app has it back.
    @State private var focusFlickServer = false
    #endif

    private var wide: Bool { width >= 880 }

    var body: some View {
        Group {
            if wide { split } else { stacked }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { select(section) }
        .onChange(of: section) { _, new in select(new) }
        .onChange(of: personal) { select(section) }
        #if os(tvOS)
        // Down from the bar lands on the open section of the column (`FrameShell`).
        .onChange(of: router.settingsEntry) {
            guard wide else { return }
            enteringFromBar = true
            Task { @MainActor in
                // A beat later, and once more: the row under the gear may hold
                // the arrows and have disabled the column, refusing a focus asked
                // in the same update (down from the gear then went nowhere, now and then).
                sectionFocus = current
                try? await Task.sleep(for: .milliseconds(150))
                if sectionFocus == nil { sectionFocus = current }
                // Should the focus never land, the column holds again soon after.
                try? await Task.sleep(for: .seconds(1))
                enteringFromBar = false
            }
        }
        .onChange(of: sectionFocus) { _, now in if now != nil { enteringFromBar = false } }
        #endif
        // A `flickserver://` link while another section is open: the route is
        // already Settings › Flick Server, so `section` does not change.
        .onChange(of: router.invitationDraft) { _, draft in if draft != nil { select(SettingsSection.flickserver.rawValue) } }
        #if os(tvOS)
        // The system's "Open in Flick?" took the focus, and tvOS gives it back
        // to the section left: once the app is active again, Flick Server takes it.
        // `initial`: opening the link may build this screen anew, the draft already there.
        .onChange(of: router.invitationDraft, initial: true) { _, draft in
            guard draft != nil, wide else { return }
            focusFlickServer = true
            Task { @MainActor in
                // Should the app not go inactive (no prompt).
                try? await Task.sleep(for: .seconds(1))
                landOnFlickServer()
                // Safety: the link's wait ends even if `.active` never comes.
                try? await Task.sleep(for: .seconds(4))
                focusFlickServer = false
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, focusFlickServer else { return }
            landOnFlickServer()
            Task { @MainActor in
                // Once more, should tvOS give its focus back after `.active`; then the wait is over.
                try? await Task.sleep(for: .seconds(1))
                landOnFlickServer()
                focusFlickServer = false
            }
        }
        #endif
        #if DEBUG
        .task {
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-FlickDemoSettings"), i + 1 < args.count, args[i + 1] == "licenses" {
                selected = .advanced
                licences = true
            }
            if args.contains("-FlickDemoNoBlur") { app.settings.appearance.blur = false }
            // `-FlickDemoSubtitleScale <v>`: the Subtitles preview at another size (captures).
            if let i = args.firstIndex(of: "-FlickDemoSubtitleScale"), i + 1 < args.count, let scale = Double(args[i + 1]) {
                app.settings.subtitles.scale = scale
            }
        }
        #endif
    }

    #if os(tvOS)
    /// Only from another entry of the column (where tvOS puts the focus back):
    /// focus in the Flick Server pane (`sectionFocus == nil`) or already on it stays put.
    private func landOnFlickServer() {
        guard focusFlickServer, current == .flickserver, let at = sectionFocus, at != .flickserver else { return }
        sectionFocus = .flickserver
        // `@FocusState` is refused once the page moved (HANDOFF §4): the default focus (`tvEntersOnFirst`) is the open section.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            if sectionFocus != .flickserver { resetFocus(in: focusScope) }
        }
    }
    #endif

    private func select(_ param: String?) {
        licences = false
        selected = SettingsSection(param: param).flatMap { visibleSections.contains($0) ? $0 : nil }
    }

    private var visibleSections: [SettingsSection] { SettingsSection.shown(personal: personal) }

    /// The screen's title, as the desktop's `<h1>`.
    static func title(personal: Bool) -> String {
        personal ? L("Your Preferences") : L("Settings")
    }

    /// Under the title of "Your Preferences" ("this device" off macOS, as R-T13-2).
    static func note(personal: Bool) -> String? {
        guard personal else { return nil }
        #if os(macOS)
        return L("Saved for the current profile only. Some rows here are shared by everyone on this computer.")
        #else
        return L("Saved for the current profile only. Some rows here are shared by everyone on this device.")
        #endif
    }

    // MARK: Layouts

    private var split: some View {
        HStack(alignment: .top, spacing: 40) {
            VStack(alignment: .leading, spacing: 16) {
                #if os(tvOS)
                Image(systemName: current.symbol)
                    .font(.flick(size: 64, weight: .semibold))
                    .frame(height: 80.ui, alignment: .leading)
                    .padding(.horizontal, 16)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
                #endif
                // "Preferences" at 44 pt is wider than the column: smaller, so it never breaks inside the word.
                Text(Self.title(personal: personal))
                    .font(.flick(size: personal ? 36 : 44, weight: .bold))
                    .tracking(-1)
                    .padding(.horizontal, 16)
                    .accessibilityAddTraits(.isHeader)
                if let note = Self.note(personal: personal) {
                    Text(note)
                        .font(.flick(size: 14))
                        .foregroundStyle(.white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16)
                }
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(visibleSections, id: \.self) { item in
                            SectionButton(title: item.title, active: current == item) { open(item) }
                                .tvFocusTag($sectionFocus, item)
                        }
                    }
                    // Room inside the scroller for a focused entry's lift: it clips at its edges (tvOS).
                    .padding(.vertical, 2)
                    .padding(.horizontal, 8)
                }
                .padding(.horizontal, -8)
                .scrollIndicators(.hidden)
            }
            .frame(width: 240.ui)
            #if os(tvOS)
            .disabled(columnHeld)
            .environment(\.heldAside, columnHeld)
            #endif
            .padding(.leading, metrics.gutter)
            .padding(.top, metrics.pageTop)
            // Two columns the remote moves between whatever the heights: left
            // lands on the open section, right on the section's content.
            .tvEntersOnFirst($sectionFocus, current)
            pane(for: current, back: nil)
                .tvFocusSection()
                .onPreferenceChange(ArrowsHeldKey.self) { held in
                    MainActor.assumeIsolated { arrowsHeld = held }
                }
        }
        // tvOS: the whole screen, so "down" from any entry of the bar (the
        // gear sits far right, past the rows) comes in, on the open section
        // of the column rather than whichever row lies under the gear.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .tvEntersOnFirst($sectionFocus, current)
        #if os(tvOS)
        .focusScope(focusScope)
        #endif
    }

    private var current: SettingsSection { selected ?? visibleSections[0] }

    /// tvOS: the column is out of reach while a row of the pane holds the arrows,
    /// never while it has the focus itself: the row's hold may outlive its focus by
    /// an update, and the column then threw out the focus it had just been given.
    private var columnHeld: Bool { arrowsHeld && sectionFocus == nil && !enteringFromBar }

    @ViewBuilder private var stacked: some View {
        if let selected {
            pane(for: selected, back: { if licences { licences = false } else { self.selected = nil } })
        } else {
            Page {
                PageHeader(Self.title(personal: personal),
                           lead: Self.note(personal: personal) ?? L("Servers, playback, appearance and how Flick connects."))
                SettingsGroup {
                    ForEach(visibleSections, id: \.self) { item in
                        LinkRow(item.title) { open(item) }
                    }
                }
            }
        }
    }

    private func open(_ item: SettingsSection) {
        licences = false
        selected = item
    }

    @ViewBuilder private func pane(for item: SettingsSection, back: (() -> Void)?) -> some View {
        if item == .advanced && licences {
            SettingsPane(PaneConfig(title: L("Licences"), back: { licences = false }, wide: wide)) { LicensesView() }
        } else if item == .servers {
            ServersView(pane: PaneConfig(title: item.title, back: back, wide: wide))
        } else {
            SettingsPane(PaneConfig(title: item.title, back: back, wide: wide)) {
                SettingsRows(section: item, tab: tab, showLicences: { licences = true }, open: { open($0) })
            }
        }
    }
}

/// One entry of the sections column: a soft pill behind the open section, white when focused.
private struct SectionButton: View {
    var title: String
    var active: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) { EmptyView() }
            .buttonStyle(SectionStyle(title: title, active: active))
            .flickFocusable(activate: action)
            .remembersRemoteFocus()
            .accessibilityLabel(title)
            .accessibilityAddTraits(active ? [.isSelected] : [])
    }
}

private struct SectionStyle: ButtonStyle {
    var title: String
    var active: Bool
    @Environment(\.metrics) private var metrics

    func makeBody(configuration: Configuration) -> some View {
        FlickFocusHover { focused, hovering in
            Text(title)
                .font(.flick(size: 15, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .foregroundStyle(focused ? Color.black : active ? .white : .white.opacity(hovering ? 1 : 0.6))
                .background {
                    let shape = RoundedRectangle(cornerRadius: metrics.radiusXL, style: .continuous)
                    shape.fill(focused ? Color.white : active ? .white.opacity(0.14) : hovering ? .white.opacity(0.06) : .clear)
                }
                .contentShape(Rectangle())
                .scaleEffect(focused ? 1.03 : 1)
                .flickAnimation(Motion.focus, value: focused)
        }
    }
}
