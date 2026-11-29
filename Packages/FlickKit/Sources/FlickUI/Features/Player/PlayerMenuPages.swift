import SwiftUI
import FlickCore
import FlickPlayer

// The pages of the player menu (`PlayerMenu.tsx`: `Tracks`, `Boost`,
// `Quality`, `Resolution`). Playback Info is `PlaybackInfoPage`.

/// Audio or video: the engine's tracks, picked by the engine's id (the
/// session has no server-stream entry point for these; subtitles do).
struct TrackPage: View {
    let model: PlayerModel
    var kind: TrackType
    var listHeight: CGFloat
    var focus: FocusState<MenuFocus?>.Binding

    var body: some View {
        let tracks = (model.snapshot?.tracks ?? []).filter { $0.kind == kind }
        CappedScroll(maxHeight: listHeight, rows: max(tracks.count, 1)) {
            ForEach(tracks, id: \.engineID) { track in
                let label = PlayerMenu.label(track)
                MenuChoice(title: label.title, detail: label.detail, selected: track.selected) {
                    model.poke()
                    model.selectTrack(kind, engineID: track.engineID)
                }
                .focused(focus, equals: .choice("\(track.engineID)"))
            }
            if tracks.isEmpty {
                Text(L("No tracks.")).foregroundStyle(.white.opacity(0.55)).padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
        .onAppear {
            focus.wrappedValue = tracks.first(where: \.selected).map { .choice("\($0.engineID)") } ?? .back
        }
    }
}

/// Subtitles: Off, then the server's subtitle streams of the version
/// playing, picked through `PlayerModel.pickSubtitle` (on the system player
/// a stream it cannot show relaunches the title on mpv).
struct SubtitlePage: View {
    let model: PlayerModel
    var listHeight: CGFloat
    var focus: FocusState<MenuFocus?>.Binding

    var body: some View {
        let streams = model.subtitleStreams
        let current = model.subtitleStream
        CappedScroll(maxHeight: listHeight, rows: streams.count + 1) {
            MenuChoice(title: L("Off"), selected: current == nil) { pick(nil) }
                .focused(focus, equals: .choice("off"))
            ForEach(streams, id: \.index) { stream in
                let label = PlayerMenu.label(stream)
                MenuChoice(title: label.title, detail: label.detail, selected: current == stream.index) { pick(stream.index) }
                    .focused(focus, equals: .choice("\(stream.index)"))
            }
        }
        .onAppear { focus.wrappedValue = .choice(current.map { "\($0)" } ?? "off") }
    }

    private func pick(_ index: Int?) {
        model.poke()
        model.pickSubtitle(streamIndex: index)
    }
}

/// *Volume Boost* / *Boost*: extra gain for quiet mixes, decoded sound on
/// mpv only (`PlayerMenu.boostUnavailable`).
struct BoostBlock: View {
    let model: PlayerModel
    @Environment(AppModel.self) private var app

    var body: some View {
        let decision = model.snapshot?.decision
        let unavailable = PlayerMenu.boostUnavailable(decision) != nil
        let audio = app.settings.audio
        CompactRows {
            VStack(spacing: 0) {
                ToggleRow(L("Volume Boost"), hint: PlayerMenu.boostHint(decision),
                          isOn: Binding(get: { audio.volumeBoost }, set: { model.poke(); model.setBoost($0) }))
                    .disabled(unavailable)
                SliderRow(L("Boost"), value: Binding(get: { Double(audio.volumeBoostPercent) }, set: { model.poke(); model.setBoostPercent(Int($0)) }),
                          in: 110...300, step: 10, format: { L("\(Int($0)) %") })
                    .disabled(unavailable || !audio.volumeBoost)
            }
        }
    }
}

/// *Audio delay* / *Subtitle delay*: shifts the sound or the subtitles
/// against the picture by 0.1 s, ±10 s, for this player (mpv only).
struct DelayRow: View {
    enum Kind { case audio, subtitles }
    let model: PlayerModel
    var kind: Kind

    var body: some View {
        let unavailable = PlayerMenu.delayUnavailable(model.snapshot?.decision)
        let ms = kind == .audio ? model.audioDelayMs : model.subtitleDelayMs
        let limit = Double(PlayerModel.delayLimitMs) / 1000
        CompactRows {
            SliderRow(kind == .audio ? L("Audio delay") : L("Subtitle delay"),
                      hint: unavailable ?? (kind == .audio ? L("Positive: the sound comes later.") : L("Positive: the subtitles come later.")),
                      value: Binding(get: { Double(ms) / 1000 }, set: { seconds in
                          model.poke()
                          let next = Int((seconds * 1000).rounded())
                          if kind == .audio { model.setAudioDelay(next) } else { model.setSubtitleDelay(next) }
                      }),
                      in: -limit...limit, step: 0.1, format: PlayerMenu.delayLabel(seconds:))
                .disabled(unavailable != nil)
        }
    }
}

/// Display resolution: the client-side limit, applied live; back to the root.
struct ResolutionPage: View {
    let model: PlayerModel
    var listHeight: CGFloat
    var focus: FocusState<MenuFocus?>.Binding
    @Environment(AppModel.self) private var app

    var body: some View {
        let height = PlayerMenu.sourceHeight(tracks: model.snapshot?.tracks ?? [], source: model.session.source, decision: model.snapshot?.decision)
        let current = Quality.displaySelected(app.settings.video.maxResolution, sourceHeight: height)
        VStack(alignment: .leading, spacing: 0) {
            let tiers = Quality.displayTiers(sourceHeight: height)
            CappedScroll(maxHeight: listHeight, rows: tiers.count) {
                ForEach(tiers, id: \.height) { tier in
                    MenuChoice(title: tier.label, detail: tier.detail, selected: tier.height == current) {
                        model.menuPage = .root
                        model.pickDisplayLimit(tier.height)
                    }
                    .focused(focus, equals: .choice("\(tier.height)"))
                }
            }
            MenuNote(text: Quality.displayNote)
        }
        .onAppear { focus.wrappedValue = .choice("\(current)") }
    }
}

/// Network limit: saved, then the title restarts where it is; a failure
/// shows in a toast (`PlayerModel.pickQuality`). Back to the root.
struct QualityPage: View {
    let model: PlayerModel
    var listHeight: CGFloat
    var focus: FocusState<MenuFocus?>.Binding
    @Environment(AppModel.self) private var app

    var body: some View {
        let current = app.settings.playback.maxBitrate
        // The tiers and about two rows of small print.
        CappedScroll(maxHeight: listHeight, rows: Quality.tiers.count + 2) {
            ForEach(Quality.tiers, id: \.label) { tier in
                MenuChoice(title: tier.label, detail: tier.detail, selected: tier.bitrate == current) {
                    model.menuPage = .root
                    Task { await model.pickQuality(tier.bitrate) }
                }
                .focused(focus, equals: .choice("\(tier.bitrate ?? 0)"))
            }
            MenuNote(text: L("Limits what the server sends, so it uses less bandwidth. To only ease the graphics card, use Display resolution."))
        }
        .onAppear { focus.wrappedValue = .choice("\(current ?? 0)") }
    }
}

/// The small print under a list.
struct MenuNote: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.flick(size: 11))
            .lineSpacing(2)
            .foregroundStyle(.white.opacity(0.45))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.top, 8)
    }
}

/// A list that scrolls once it is taller than `maxHeight`, else is exactly
/// as tall as its rows. Rows keep room to lift under focus.
struct CappedScroll<Content: View>: View {
    var maxHeight: CGFloat
    @ViewBuilder var content: Content
    /// Measured from the rows; starts from an estimate so the first frame
    /// is about the right size (no wobble from zero).
    @State private var height: CGFloat

    /// `rows`: how many rows the list will show (about 42 pt each), for the
    /// first frame; `nil` starts at `maxHeight`.
    init(maxHeight: CGFloat, rows: Int? = nil, @ViewBuilder content: () -> Content) {
        self.maxHeight = maxHeight
        self.content = content()
        _height = State(initialValue: rows.map { CGFloat($0) * Self.rowHeight + 2 * Self.inset } ?? maxHeight)
    }

    private static var rowHeight: CGFloat { 42 }
    /// Room for a focused row's lift: 2 % of a 720 pt row is 7 pt a side on a television.
    private static var inset: CGFloat {
        #if os(tvOS)
        12
        #else
        4
        #endif
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 2) { content }
                .padding(Self.inset)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(height, maxHeight))
        .padding(-Self.inset)
    }
}
