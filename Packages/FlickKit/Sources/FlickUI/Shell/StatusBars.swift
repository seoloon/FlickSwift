#if !os(tvOS)
import SwiftUI
import FlickServer

/// Slim bars at the bottom of the screen (`StatusBars.tsx`): "Offline mode" while no
/// server answers, and the progress of what is downloading. Each slides in and out.
struct StatusBars: View {
    @Environment(AppModel.self) private var app
    @Environment(\.metrics) private var metrics

    /// What the download bar says.
    struct Summary: Equatable {
        var name: String
        /// Other downloads waiting or running besides the first.
        var more: Int
        var parts: [String]
        /// 0 to 100.
        var percent: Int
    }

    /// The bar's lines for these downloads, nil when nothing runs or waits.
    static func summary(_ items: [String: DownloadItem]) -> Summary? {
        let all = Array(items.values)
        let pending = all.filter { $0.state == .active || $0.state == .queued }
        guard !pending.isEmpty else { return nil }
        let first = all.filter { $0.state == .active }.min { $0.createdMs < $1.createdMs }
        let name = first.map { [$0.title, $0.subtitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") } ?? L("Starting downloads…")
        let left = pending.count > 1 ? DownloadFormat.totalRemaining(all) : first.flatMap(DownloadFormat.remaining)
        var parts: [String] = []
        if let first, let size = first.size, size > 0 { parts.append("\(DownloadFormat.bytes(first.offset)) / \(DownloadFormat.bytes(size))") }
        if let speed = first?.speed, speed > 0 { parts.append("\(DownloadFormat.bytes(speed))/s") }
        if let left { parts.append(L("\(DownloadFormat.eta(left)) left")) }
        return Summary(name: name, more: pending.count - 1, parts: parts, percent: first.map(DownloadFormat.percent) ?? 0)
    }

    var body: some View {
        let summary = Self.summary(app.downloads?.items ?? [:])
        let offline = app.offline?.offline ?? false
        VStack(spacing: 8) {
            if let summary { downloadBar(summary).transition(slide) }
            if offline { offlineBar.transition(slide) }
        }
        .padding(.leading, metrics.contentLeft + 16)
        .padding(.trailing, 16)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .flickAnimation(Motion.apple(duration: 0.4), value: summary != nil)
        .flickAnimation(Motion.apple(duration: 0.4), value: offline)
        .allowsHitTesting(false)
    }

    private var slide: AnyTransition { .move(edge: .bottom).combined(with: .opacity) }

    private func downloadBar(_ s: Summary) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle").foregroundStyle(.white.opacity(0.8)).accessibilityHidden(true)
            HStack(spacing: 0) {
                Text(verbatim: s.name).foregroundStyle(.white.opacity(0.9))
                if s.more > 0 { Text(L(" · +\(s.more) more")).foregroundStyle(.white.opacity(0.5)) }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            Text(verbatim: s.parts.joined(separator: " · ")).foregroundStyle(.white.opacity(0.6)).monospacedDigit().lineLimit(1)
        }
        .font(.flick(size: 14))
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottomLeading) {
            // The progress line, 2 pt.
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.1))
                    Rectangle().fill(.white.opacity(0.8)).frame(width: proxy.size.width * Double(s.percent) / 100)
                        .animation(.easeOut(duration: 0.3), value: s.percent)
                }
            }
            .frame(height: 2)
        }
        .flickGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var offlineBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash").accessibilityHidden(true)
            Text(L("Offline mode"))
            Text(L("· only downloaded titles are shown")).foregroundStyle(.white.opacity(0.5))
        }
        .font(.flick(size: 14))
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .flickGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
#endif
