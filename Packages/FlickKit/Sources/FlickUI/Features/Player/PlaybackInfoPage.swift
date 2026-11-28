import SwiftUI
import FlickCore
import FlickPlayer

/// Playback Info (`Info` in `PlayerMenu.tsx`): the strategy as a pill and
/// in words, then Picture, Sound, Decoding, Player and Server, and the
/// decision's *Degraded* / *Blocking* notes. "Technical Details" opens the
/// debug overlay (D21): what the engine measures now (read every second
/// while the page is open), every decision step with its code, and the
/// engine options applied for this file (auth headers `<redacted>`).
struct PlaybackInfoPage: View {
    let model: PlayerModel
    var listHeight: CGFloat
    var focus: FocusState<MenuFocus?>.Binding

    @Environment(AppModel.self) private var app
    #if DEBUG
    @State private var advanced = PlayerDemo.menuDetails
    #else
    @State private var advanced = false
    #endif
    /// The engine's latest measures; `nil` before the first read.
    @State private var stats: LiveStats?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let decision = model.snapshot?.decision {
                CappedScroll(maxHeight: listHeight, rows: advanced ? nil : 7) {
                    details(decision)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 4)
                }
                MenuDivider()
                let toggle = advanced ? L("Fewer Details") : L("Technical Details")
                MenuRow(toggle, action: { model.poke(); advanced.toggle() }) { _ in
                    Text(toggle).fontWeight(.medium)
                }
                .focused(focus, equals: .details)
            } else {
                Text(L("Negotiating with the server…"))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            }
        }
        .onAppear { focus.wrappedValue = .back }
        // Every second on the player's clock; the task ends with the page.
        .task { await model.sampleStats { stats = $0 } }
    }

    @ViewBuilder private func details(_ decision: PlaybackDecision) -> some View {
        let summary = Explain.summary(decision)
        let notes = decision.reasons.filter { $0.severity != .info }
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Pill(summary.strategy.title, tone: .strong)
                Text(summary.strategy.body).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
            }
            .readableLine()
            FactGrid {
                fact(L("Picture"), summary.video)
                fact(L("Sound"), summary.audio)
                fact(L("Decoding"), Self.decoding(stats, decision: decision))
                fact(L("Player"), Explain.engineText(model.snapshot?.engine ?? decision.engine))
                if let server = ServerSources.resolve([model.intent.item], entries: app.servers).first {
                    FactRow {
                        FactKey(text: L("Server"))
                        ServerBadge(server: server, fontSize: 13)
                    }
                }
            }
            if !advanced && !notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(notes.enumerated()), id: \.offset) { _, reason in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(verbatim: "•")
                            Text(reason.message).fixedSize(horizontal: false, vertical: true)
                        }
                        .readableLine()
                    }
                }
                .foregroundStyle(Theme.warning.opacity(0.9))
            }
            if advanced {
                technical(decision).transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        .flickAnimation(.easeOut(duration: 0.3), value: advanced)
    }

    @ViewBuilder private func technical(_ decision: PlaybackDecision) -> some View {
        let native = (model.snapshot?.engine ?? decision.engine) == .native
        VStack(alignment: .leading, spacing: 12) {
            heading(L("Measured now"))
            FactGrid {
                ForEach(Array(Self.measured(stats, native: native).enumerated()), id: \.offset) { _, row in
                    fact(row.0, row.1)
                }
                fact(L("Presenter"), model.snapshot?.engine.map(Explain.engineText) ?? "—")
            }
            heading(L("Decision steps"))
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(decision.reasons.enumerated()), id: \.offset) { _, reason in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: reason.code)
                            .font(.flick(size: 11, design: .monospaced))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        Text(reason.message).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Self.colour(reason.severity))
                    .readableLine()
                }
            }
            heading(L("Applied engine options"))
            let options = model.snapshot?.appliedOptions ?? []
            if options.isEmpty {
                Text(verbatim: "—").foregroundStyle(.white.opacity(0.55))
            } else {
                FactGrid(mono: true) {
                    ForEach(Array(options.enumerated()), id: \.offset) { _, option in fact(option.name, option.value) }
                }
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.flick(size: 11, weight: .semibold))
            .tracking(0.4)
            .foregroundStyle(.white.opacity(0.5))
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func fact(_ key: String, _ value: String) -> some View {
        FactRow {
            FactKey(text: key)
            Text(value)
                .foregroundStyle(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
                #if !os(tvOS)
                .textSelection(.enabled)
                #endif
        }
    }

    // MARK: Values (pure)

    /// Where the picture is decoded: what the engine says, else the plan.
    nonisolated static func decoding(_ stats: LiveStats?, decision: PlaybackDecision) -> String {
        if let hwdec = stats?.hwdec, hwdec != "no" { return L("Graphics card (\(hwdec))") }
        if stats?.hwdec == "no" { return L("Processor (software)") }
        return decision.hardwareDecode == true ? L("Graphics card") : "—"
    }

    /// "Measured now", as the desktop prints it; "—" for what is not read
    /// yet (mpv answers one read late, R-T10-1). On the system player the
    /// one bitrate is the stream's (video and audio together).
    nonisolated static func measured(_ stats: LiveStats?, native: Bool) -> [(String, String)] {
        let s = stats ?? LiveStats()
        let frames: String =
            if s.containerFPS == nil && s.displayFPS == nil && s.droppedFrames == nil && s.decoderDroppedFrames == nil { "—" } else {
                L("\(text(s.containerFPS.map { String(format: "%.3f", $0) })) fps · display \(text(s.displayFPS.map { String(format: "%.2f", $0) })) Hz · dropped \(text(s.droppedFrames.map(String.init))) / decoder \(text(s.decoderDroppedFrames.map(String.init)))")
            }
        let bitrate: String =
            if native {
                L("stream \(rate(s.videoBitrate))")
            } else {
                L("video \(rate(s.videoBitrate)) · audio \(rate(s.audioBitrate))")
            }
        let audioOut = [audioLine(s.audioOut), s.currentAO ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        return [
            (L("Video in"), videoLine(s.videoIn)),
            (L("Video out"), videoLine(s.videoOut)),
            (L("Audio in"), audioLine(s.audioIn)),
            (L("Audio out"), audioOut),
            (L("Frames"), frames),
            (L("A/V sync"), s.avsync.map { String(format: "%.1f ms", $0 * 1000) } ?? "—"),
            (L("Bitrate"), bitrate),
        ]
    }

    nonisolated static func videoLine(_ p: VideoParams?) -> String {
        guard let p else { return "—" }
        return "\(text(p.width.map(String.init)))×\(text(p.height.map(String.init))) \(text(p.pixelFormat)) · \(text(p.primaries)) / \(text(p.gamma))"
    }

    nonisolated static func audioLine(_ p: AudioParams?) -> String {
        guard let p else { return "—" }
        return "\(text(p.format)) · \(text(p.channels)) · \(text(p.sampleRate.map(String.init))) Hz"
    }

    private nonisolated static func text(_ value: String?) -> String { value ?? "—" }

    private nonisolated static func rate(_ bps: Double?) -> String {
        let shown = Format.bitrate(bps: bps.map { Int($0.rounded()) })
        return shown.isEmpty ? "—" : shown
    }

    /// Decision steps by severity: degraded amber, blocking red.
    nonisolated static func colour(_ severity: ReasonSeverity) -> Color {
        switch severity {
        case .info: .white.opacity(0.75)
        case .degraded: Theme.warning
        case .blocking: Theme.errorText
        }
    }
}

/// Label / value facts with a view in the value column (`Facts`). On tvOS
/// a stack of lines the remote moves through (`readableLine`): a grid's
/// rows cannot each take focus.
private struct FactGrid<Content: View>: View {
    var mono = false
    @ViewBuilder var content: Content

    var body: some View {
        Group {
            #if os(tvOS)
            VStack(alignment: .leading, spacing: 2) { content }
            #else
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 24, verticalSpacing: 8) { content }
            #endif
        }
        .font(mono ? .flick(size: 12, design: .monospaced) : .flick(size: 14))
    }
}

/// One fact: a grid row, or on tvOS a line of its own the remote can land on.
private struct FactRow<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        #if os(tvOS)
        HStack(alignment: .firstTextBaseline, spacing: 24) { content }
            .readableLine()
        #else
        GridRow { content }
        #endif
    }
}

private struct FactKey: View {
    var text: String

    var body: some View {
        #if os(tvOS)
        Text(text).foregroundStyle(Theme.mutedForeground).frame(width: 128.ui, alignment: .leading)
        #else
        Text(text).foregroundStyle(Theme.mutedForeground).frame(minWidth: 128, alignment: .leading)
        #endif
    }
}

private extension View {
    /// tvOS: a line of text the remote can land on, so a long page scrolls
    /// line by line (the focus engine only scrolls to what takes focus).
    @ViewBuilder func readableLine() -> some View {
        #if os(tvOS)
        modifier(ReadableLine())
        #else
        self
        #endif
    }
}

#if os(tvOS)
private struct ReadableLine: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(focused ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .focusable()
            .focused($focused)
            .flickAnimation(.easeOut(duration: 0.15), value: focused)
    }
}
#endif
