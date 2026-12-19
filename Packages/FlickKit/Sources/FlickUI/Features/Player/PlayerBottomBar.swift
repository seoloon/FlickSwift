import SwiftUI
import FlickCore
import FlickPlayer

/// The player's bottom bar (`PlayerView.tsx`): a quiet title line with the
/// server and "Ends at", the timeline between its two clocks, then the
/// volume on the left, the transport centred and the options on the right.
/// `PlayerScreen` moves it in and out (spring 300 / 34).
struct PlayerBottomBar: View {
    let model: PlayerModel
    var focus: FocusState<PlayerFocus?>.Binding
    /// Keyboard / remote in use: focus shows (the desktop's `keys` modality).
    @Binding var keys: Bool
    /// The bar is on screen; the timeline stops ticking when it is not.
    var visible: Bool

    @Environment(AppModel.self) private var app
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var follower = SpringFollower()
    /// The playhead still glides after a seek or a pause: the timeline keeps
    /// ticking for `glideFor`, then stops while nothing moves.
    @State private var gliding = false
    @State private var glides = 0
    private static let glideFor = Duration.seconds(1)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            #if os(tvOS)
            // One line above the timeline (down from it opens the info panel): the
            // title on the left, the transport centred, "Ends at" and the options on the right.
            HStack(spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { titleParts }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .shadow(color: .black.opacity(0.6), radius: 8, y: 1)
                TransportButtons(model: model, focus: focus)
                HStack(spacing: 16) {
                    endsAt.shadow(color: .black.opacity(0.6), radius: 8, y: 1)
                    options
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            timelineRow
            #else
            titleLine
            timelineRow
            controls
            #endif
        }
    }

    // MARK: Title

    private var titleLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            titleParts
            Spacer(minLength: 0)
            endsAt
        }
        .shadow(color: .black.opacity(0.6), radius: 8, y: 1)
    }

    /// The title, the episode or the year, and where it plays from.
    @ViewBuilder private var titleParts: some View {
        let item = model.item
        if let item {
            Text(item.episode.flatMap(\.seriesTitle) ?? item.title)
                .font(.flick(size: 15, weight: .semibold))
                .lineLimit(1)
            if let subtitle = Self.subtitle(item) {
                Text(subtitle)
                    .font(.flick(size: 13))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
        }
        if model.intent.item.isLocal {
            LocalBadge(quiet: true, fontSize: 13).padding(.leading, 4)
        } else if let server = ServerSources.resolve([model.intent.item], entries: app.servers).first {
            ServerBadge(server: server, quiet: true, fontSize: 13).padding(.leading, 4)
        }
    }

    private var endsAt: some View { EndsAt(model: model) }

    /// "S1 E2 · Title" for an episode, else the year.
    static func subtitle(_ item: MediaItem) -> String? {
        if item.episode != nil {
            let label = Format.episodeLabel(item)
            return label.isEmpty ? item.title : "\(label) · \(item.title)"
        }
        return item.year.map(String.init)
    }

    // MARK: Timeline

    /// Frames only while something moves: playing, scrubbing, or the
    /// playhead gliding to a seek; never while the bar is hidden.
    private var ticking: Bool {
        visible && (model.phase == .playing || scrubTarget != nil || gliding)
    }

    /// Where the playhead is being taken: a drag, or a swipe's preview (tvOS).
    private var scrubTarget: Int? { model.scrubMs ?? model.scrub?.targetMs }

    /// What the playhead moves to (a seek, a scrub, a pause). While playing
    /// the position is left out (it moves every second): `seeks` stands for it.
    private struct Glide: Equatable {
        var position: Int
        var seeks: Int
        var scrub: Int?
        var phase: Phase
    }

    private var glide: Glide {
        Glide(position: model.phase == .playing ? -1 : model.positionMs, seeks: model.seeks, scrub: scrubTarget, phase: model.phase)
    }

    /// Display rate while the playhead glides or is dragged, and for a clip
    /// under `smoothBelowMs` (a 250 ms step shows there); else 4 frames a
    /// second, under half a point a step on a TV-wide bar.
    private var frameInterval: Double? {
        let short = model.durationMs.map { $0 > 0 && $0 < Self.smoothBelowMs } ?? false
        return scrubTarget != nil || gliding || short ? nil : 0.25
    }

    private static let smoothBelowMs = 900_000

    private var timelineRow: some View {
        TimelineView(.animation(minimumInterval: frameInterval, paused: !ticking)) { context in
            let shown = model.shownPositionMs()
            let duration = model.durationMs ?? 0
            let scrub = scrubTarget
            let animated = Motion.reduced(Motion.focus, intensity: intensity, reduceMotion: reduceMotion) != nil
            let fill = follower.step(towards: Double(scrub ?? shown), at: context.date, animated: animated)
            // Both labels are as wide as the longest they can read ("−2:30:00"):
            // a fixed width wrapped them mid-time at the Frame scale.
            let widest = "−" + Format.clock(ms: duration)
            HStack(spacing: 12) {
                TimeLabel(text: Format.clock(ms: scrub ?? shown), widest: widest, alignment: .leading)
                timeline(fill: fill, duration: duration)
                TimeLabel(text: duration > 0 ? "−" + Format.clock(ms: max(0, duration - shown)) : "", widest: widest, alignment: .trailing)
            }
            .font(.flick(size: 12, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.7))
        }
        .onChange(of: glide) {
            gliding = true
            glides += 1
        }
        .task(id: glides) {
            guard glides > 0 else { return }
            do { try await Task.sleep(for: Self.glideFor) } catch { return }
            gliding = false
        }
    }

    @ViewBuilder private func timeline(fill: Double, duration: Int) -> some View {
        let snapshot = model.snapshot
        let bar = Timeline(
            fillMs: fill, durationMs: duration, bufferedMs: snapshot?.bufferedMs, markers: model.markers,
            chapters: snapshot?.chapters ?? [], showFocus: focus.wrappedValue == .timeline && keys,
            onScrub: { model.poke(); model.scrubMs = $0 },
            onSeek: { model.seek(to: $0) },
            onActivate: { _ = model.handle(.activate, onTimeline: true) },
            onStep: { model.seek(by: $0) })
        #if os(tvOS)
        // A button on the remote: select pauses (with the controls hidden too).
        Button { if model.handle(.activate, onTimeline: true) == .focusTimeline { focus.wrappedValue = .timeline } } label: { bar }
            .buttonStyle(FlickPressStyle(pressedScale: 1))
            .focused(focus, equals: .timeline)
            .overlay(alignment: .leading) {
                if let target = model.scrub?.targetMs, duration > 0 { ScrubBubble(targetMs: target, durationMs: duration) }
            }
        #else
        bar
            .focusable()
            .focused(focus, equals: .timeline)
            .focusEffectDisabled()
        #endif
    }

    // MARK: Controls

    #if !os(tvOS)
    /// The volume, the transport and the options (tvOS: none of the volume,
    /// the TV's own is the remote's; Volume Boost stays in the Audio tab).
    private var controls: some View {
        HStack(spacing: 16) {
            BarVolume(model: model, focus: focus, keys: $keys)
                .frame(maxWidth: .infinity, alignment: .leading)
            TransportButtons(model: model, focus: focus)
            options
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
    #endif

    /// AirPlay (`RoutePickerButton`), Episodes, the menu, Picture in Picture and full
    /// screen (macOS: elsewhere the player is always full screen, D13).
    private var options: some View {
        HStack(spacing: 4) {
            roomButtons
            #if !os(tvOS)
            // The desktop's Cast button, absent from a preroll and from a room (D16: none on tvOS).
            if model.intent.preroll == nil && !model.inRoom {
                RoutePickerButton()
            }
            #endif
            if model.canPick, model.item?.episode?.series != nil {
                toggle(icon: "list.bullet.rectangle", label: L("Episodes"), on: model.episodesOpen) {
                    model.menuOpen = false
                    model.episodesOpen.toggle()
                }
                // Back from the panel lands here (`PlayerKeyResult.focusEpisodes`).
                .focused(focus, equals: .episodes)
            }
            trackButton(.audio, icon: "waveform")
            trackButton(.subtitles, icon: "captions.bubble")
            #if os(tvOS)
            // No menu on tvOS: its pages are the info panel's tabs.
            toggle(icon: "gearshape", label: L("Audio, subtitles and playback info"), on: model.infoPanelOpen) {
                model.infoPanelOpen = true
            }
            #else
            // Lit for its own pages only: Audio and Subtitles have their button.
            let gear = model.menuOpen && model.menuPage != .audio && model.menuPage != .subtitles
            toggle(icon: "gearshape", label: L("Audio, subtitles and playback info"), on: gear,
                   rotation: gear ? .degrees(90) : .zero) {
                model.episodesOpen = false
                model.menuOpen.toggle()
            }
            #endif
            pictureInPicture
            #if os(macOS)
            FlickButton(icon: model.fullscreen || model.inFrame ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        variant: .ghost, size: .iconSmall,
                        label: model.inFrame ? L("Exit Flick Frame") : model.fullscreen ? L("Exit full screen") : L("Full screen")) {
                model.toggleFullscreen()
            }
            #endif
        }
    }

    /// Audio or Subtitles, one press away from their page.
    private func trackButton(_ page: PlayerMenu.Page, icon: String) -> some View {
        #if os(tvOS)
        let on = false
        #else
        let on = model.menuOpen && model.menuPage == page
        #endif
        return toggle(icon: icon, label: page.title, on: on) { model.toggleTracks(page) }
    }

    /// Watch room and Chat, while in a room: the same button closes its card, the other switches tab.
    @ViewBuilder private var roomButtons: some View {
        if let room = app.watch.room {
            toggle(icon: "person.2", label: L("Watch room"), on: model.shownPanel == .management) { model.togglePanel(.management) }
            if room.chatEnabled {
                let open = model.shownPanel == .chat
                toggle(icon: "bubble.left", label: L("Chat"), on: open) { model.togglePanel(.chat) }
                    .overlay(alignment: .topTrailing) {
                        if !open && app.watch.unread > 0 {
                            Circle().fill(.white).frame(width: 10, height: 10)
                                .overlay(Circle().stroke(.black.opacity(0.6), lineWidth: 2))
                                .accessibilityLabel(L("Unread messages"))
                        }
                    }
            }
        }
    }

    /// Picture in Picture (`window_pip`): the mini player on macOS, which
    /// works with any engine (D15); elsewhere the system's, disabled with
    /// the reason when the file cannot go there, absent from a device
    /// without Picture in Picture.
    @ViewBuilder private var pictureInPicture: some View {
        #if os(macOS)
        FlickButton(icon: "pip.enter", variant: .ghost, size: .iconSmall, label: L("Picture in Picture")) {
            model.pictureInPicture()
        }
        #else
        // A device without Picture in Picture shows no button: it would
        // promise something the system never does.
        if model.pip.supported {
            let possible = model.pip.isPossible || model.systemPiP
            toggle(icon: model.systemPiP ? "pip.exit" : "pip.enter", label: possible ? L("Picture in Picture") : model.pip.buttonLabel, on: model.systemPiP) {
                model.pictureInPicture()
            }
            .disabled(!possible || model.pip.isStarting)
        }
        #endif
    }

    /// A ghost button that stays lit while its panel is open.
    private func toggle(icon: String, label: String, on: Bool, rotation: Angle = .zero, action: @escaping () -> Void) -> some View {
        FlickButton(icon: icon, variant: .ghost, size: .iconSmall, label: label, iconRotation: rotation) {
            model.poke()
            action()
        }
        .background(Circle().fill(.white.opacity(on ? 0.2 : 0)))
    }
}

#if !os(tvOS)
/// The bar's volume, its own view: only it follows the session's snapshot
/// (a report every 250 ms), not the whole bar.
private struct BarVolume: View {
    let model: PlayerModel
    var focus: FocusState<PlayerFocus?>.Binding
    @Binding var keys: Bool
    @Environment(AppModel.self) private var app

    var body: some View {
        VolumeControl(volume: model.snapshot?.volume ?? Double(app.settings.audio.volume), muted: model.snapshot?.muted ?? false,
                      focus: focus, keys: $keys,
                      setVolume: { model.poke(); model.setVolume($0) },
                      setMuted: { model.poke(); model.setMuted($0) })
    }
}
#endif

/// "Ends at": its own view, so only it follows the position (each second).
private struct EndsAt: View {
    let model: PlayerModel

    var body: some View {
        if let duration = model.durationMs, duration > 0 {
            Text(L("Ends at \(Format.endTime(leftMs: duration - model.positionMs))"))
                .font(.flick(size: 13).monospacedDigit())
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize()
        }
    }
}

#if os(tvOS)
/// The time a swipe takes the playhead to, above it (`PlayerModel.scrub`).
private struct ScrubBubble: View {
    var targetMs: Int
    var durationMs: Int

    var body: some View {
        GeometryReader { geo in
            let x = geo.size.width * min(1, Double(targetMs) / Double(durationMs))
            Text(verbatim: Format.clock(ms: targetMs))
                .font(.flick(size: 16, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 12.ui)
                .padding(.vertical, 6.ui)
                .background(.black.opacity(0.75), in: Capsule())
                .fixedSize()
                .position(x: Timeline.tooltipCenter(at: x, barWidth: geo.size.width, tooltipWidth: 112.ui), y: -24.ui)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif

/// A playback time in a slot sized for `widest`, on one line.
private struct TimeLabel: View {
    var text: String
    var widest: String
    var alignment: Alignment

    var body: some View {
        Text(verbatim: widest)
            .lineLimit(1)
            .fixedSize()
            .hidden()
            .overlay(alignment: alignment) { Text(verbatim: text).lineLimit(1).fixedSize() }
    }
}
