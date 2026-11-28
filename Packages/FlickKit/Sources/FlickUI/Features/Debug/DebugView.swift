import SwiftUI
import FlickCore
import FlickPlayer
import FlickServer

/// Diagnostics: the log by area, this device's capability report, the last
/// playback's decision and the watch room's sync figures. Port of `Debug.tsx`.
struct DebugView: View {
    enum Tab: Hashable { case logs, device, playback, watch }

    @Environment(AppModel.self) private var app
    @State private var tab = Tab.logs
    @State private var area = LogArea.all
    @State private var logs: [LogEntry] = []
    @State private var json = ""
    private let reader = LogReader()

    private var deviceLabel: String {
        #if os(macOS)
        L("This Computer")
        #else
        L("This Device") // adapted: the desktop says "This Computer"
        #endif
    }

    var body: some View {
        Page {
            PageHeader(L("Diagnostics")) {
                Segmented([Choice(Tab.logs, L("Logs")), Choice(.device, deviceLabel),
                           Choice(.playback, L("Last Playback")), Choice(.watch, L("Watch Room"))],
                          selection: $tab)
            }
            switch tab {
            case .logs:
                Segmented(LogArea.allCases.map { Choice($0, $0.label) }, selection: $area, size: .sm, label: L("Area"))
                    .tvFocusSection()
                logPanel
            case .device:
                FlickButton(L("Probe Again"), icon: "arrow.clockwise") { Task { await probe(again: true) } }
                    .tvFocusSection()
                jsonPanel
            case .playback, .watch:
                jsonPanel
            }
        }
        .task { await pullLogs() }
        .task(id: tab) { await refreshJSON() }
    }

    // MARK: Logs

    private var logPanel: some View {
        let shown = LogReader.shown(logs, area: area, detail: app.settings.advanced.logLevel)
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(shown) { entry in
                HStack(alignment: .top, spacing: 12) {
                    Text(verbatim: entry.time.formatted(Date.ISO8601FormatStyle(timeZone: .current).time(includingFractionalSeconds: true)))
                        .foregroundStyle(.white.opacity(0.4))
                    Text(verbatim: entry.category).lineLimit(1).foregroundStyle(.white.opacity(0.55))
                        .frame(width: 110, alignment: .leading)
                    Text(verbatim: entry.message).foregroundStyle(Self.color(entry.level))
                }
                .font(.flick(size: 12, design: .monospaced))
                .readableLine()
            }
            if shown.isEmpty {
                Text(L("No entries yet.")).font(.flick(size: 14)).foregroundStyle(Theme.mutedForeground)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .flickGlass()
        .selectable()
    }

    private static func color(_ level: LogLevel) -> Color {
        switch level {
        case .error: Color(red: 1, green: 0.64, blue: 0.64)
        case .warn: Color(red: 1, green: 0.9, blue: 0.55)
        case .debug: .white.opacity(0.45)
        case .trace: .white.opacity(0.3)
        case .info: .white.opacity(0.85)
        }
    }

    /// Every second, off the main actor (the store can be slow); 2 000 kept.
    private func pullLogs() async {
        let reader = reader
        while !Task.isCancelled {
            let fresh = await Task.detached { reader.pull() }.value
            if !fresh.isEmpty { logs = Array((logs + fresh).suffix(LogReader.kept)) }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    // MARK: JSON views

    @ViewBuilder private var jsonPanel: some View {
        #if os(tvOS)
        // One focusable line each: the page scrolls with the remote line by line.
        let lines = (json.isEmpty ? "null" : json).split(separator: "\n", omittingEmptySubsequences: false)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(verbatim: String(line)).readableLine()
            }
        }
        .font(.flick(size: 12, design: .monospaced))
        .foregroundStyle(.white.opacity(0.85))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .flickGlass()
        #else
        Text(verbatim: json.isEmpty ? "null" : json)
            .font(.flick(size: 12, design: .monospaced))
            .foregroundStyle(.white.opacity(0.85))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .flickGlass()
            .selectable()
        #endif
    }

    /// The watch room is read every 500 ms; the others once per visit.
    private func refreshJSON() async {
        switch tab {
        case .logs: break
        case .device: await probe(again: false)
        case .playback:
            json = Self.pretty(LastPlayback(stats: app.player.stats(), snapshot: app.player.snapshot))
        case .watch:
            while !Task.isCancelled {
                json = Self.pretty(app.watch.debug())
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func probe(again: Bool) async {
        let report = again ? await app.capabilities.refresh() : await app.capabilities.report()
        json = Self.pretty(report)
    }

    /// `player_stats` and what the last decision planned.
    private struct LastPlayback: Encodable {
        var stats: LiveStats
        var decision: PlaybackDecision?
        var engine: EngineKind?
        var appliedOptions: [AppliedOption]
        init(stats: LiveStats, snapshot: PlayerSnapshot) {
            self.stats = stats
            decision = snapshot.decision
            engine = snapshot.engine
            appliedOptions = snapshot.appliedOptions
        }
    }

    static func pretty(_ value: (some Encodable)?) -> String {
        guard let value else { return "null" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }
}

private extension View {
    /// Logs are copied into bug reports; tvOS has no text selection.
    @ViewBuilder func selectable() -> some View {
        #if os(tvOS)
        self
        #else
        textSelection(.enabled)
        #endif
    }
}
