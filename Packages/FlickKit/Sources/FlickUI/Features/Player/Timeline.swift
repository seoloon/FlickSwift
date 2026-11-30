import SwiftUI
import FlickCore
import FlickPlayer

/// The playhead's spring (`useSpring(target, { stiffness: 380, damping: 42 })`
/// in `PlayerView.tsx`), stepped once per frame: the target moves at
/// display rate while playing, so a SwiftUI animation would be restarted on
/// every frame. A ±10 s seek glides; playback looks the same.
@MainActor
final class SpringFollower {
    private(set) var value: Double?
    private var velocity = 0.0
    private var last: Date?

    /// Frames further apart than this (the controls were hidden, the
    /// timeline paused, the app was away) jump instead of animating. Above
    /// the bar's 250 ms frames while playing, so a seek then still glides.
    static let maxGap = 0.3

    /// The value at `date`, moving towards `target`. `animated: false`
    /// (Reduce Motion, *Animations = 0*) jumps, as does the first frame
    /// after a gap longer than `maxGap`.
    func step(towards target: Double, at date: Date, animated: Bool) -> Double {
        defer { last = date }
        guard animated, let value, let last, date.timeIntervalSince(last) <= Self.maxGap else {
            self.value = target
            velocity = 0
            return target
        }
        var dt = max(0, date.timeIntervalSince(last))
        var x = value, v = velocity
        while dt > 0 {
            let h = min(dt, 1.0 / 240)
            let force = -Motion.timelineStiffness * (x - target) - Motion.timelineDamping * v
            v += force * h
            x += v * h
            dt -= h
        }
        if abs(x - target) < 1, abs(v) < 10 { x = target; v = 0 }
        self.value = x
        velocity = v
        return x
    }
}

/// The scrubber (`Timeline` in `PlayerView.tsx`): buffered range, marker
/// spans, chapter ticks and a chapter tooltip under the pointer ("Chapter n"
/// when the chapter has no title). The bar thickens under the pointer or
/// focus, the handle shows with keyboard / remote focus. Dragging scrubs
/// (`scrub`) and seeks on release.
///
/// On tvOS it is the default focus and a button: select pauses; left /
/// right (±10 s) and up (the menu) reach the player's remote model.
struct Timeline: View {
    /// The fill, 0…`durationMs` (the spring's output).
    var fillMs: Double
    var durationMs: Int
    var bufferedMs: Int?
    var markers: [Marker]
    var chapters: [Chapter]
    /// Keyboard / remote focus, shown (the desktop's `showFocus`).
    var showFocus: Bool
    var onScrub: (Int?) -> Void
    var onSeek: (Int) -> Void
    /// Select on tvOS, Return elsewhere: the player's `activate` on the timeline.
    var onActivate: () -> Void
    /// VoiceOver's adjust: ±10 s.
    var onStep: (Int) -> Void

    @State private var hoverMs: Int?
    @State private var hovering = false
    /// The tooltip's own width, measured (up to 256 pt): it keeps it inside the bar.
    @State private var tooltipWidth: CGFloat = 128

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            ZStack(alignment: .leading) {
                bar(width: width)
                handle(width: width)
            }
            .frame(width: width, height: 20.ui)
            // An overlay: the tooltip floats above without moving the bar.
            .overlay(alignment: .leading) {
                if let hoverMs, let hit = chapter(at: hoverMs) {
                    tooltip(index: hit.0, chapter: hit.1, at: hoverMs, width: width)
                }
            }
            .contentShape(Rectangle())
            #if !os(tvOS)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { onScrub(ms(at: $0.location.x, width: width)) }
                .onEnded {
                    onSeek(ms(at: $0.location.x, width: width))
                    onScrub(nil)
                })
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    hovering = true
                    hoverMs = chapters.isEmpty || durationMs <= 0 ? nil : ms(at: point.x, width: width)
                case .ended:
                    hovering = false
                    hoverMs = nil
                }
            }
            #endif
        }
        .frame(height: 20.ui)
        .accessibilityElement()
        .accessibilityLabel(L("Position"))
        .accessibilityValue(Text(verbatim: Format.clock(ms: Int(fillMs))))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onStep(PlaybackFlow.seekStepMs)
            case .decrement: onStep(-PlaybackFlow.seekStepMs)
            @unknown default: break
            }
        }
        .accessibilityAction { onActivate() }
    }

    private func fraction(_ ms: Double) -> Double {
        durationMs > 0 ? min(1, max(0, ms / Double(durationMs))) : 0
    }

    private func ms(at x: Double, width: Double) -> Int {
        Int((min(1, max(0, x / width)) * Double(durationMs)).rounded())
    }

    private func bar(width: Double) -> some View {
        let thick = showFocus || hovering
        return ZStack(alignment: .leading) {
            Rectangle().fill(.white.opacity(0.25))
            if let bufferedMs {
                Rectangle().fill(.white.opacity(0.3)).frame(width: width * fraction(Double(bufferedMs)))
            }
            ForEach(Array(markers.enumerated()), id: \.offset) { _, m in
                Rectangle().fill(.white.opacity(0.2))
                    .frame(width: width * max(0, fraction(Double(m.endMs)) - fraction(Double(m.startMs))))
                    .offset(x: width * fraction(Double(m.startMs)))
            }
            Capsule().fill(.white).frame(width: width * fraction(fillMs))
            ForEach(Array(chapters.enumerated()), id: \.offset) { _, c in
                Rectangle().fill(.black.opacity(0.5)).frame(width: 2)
                    .offset(x: width * fraction(Double(c.startMs)))
            }
        }
        .frame(width: width, height: thick ? 6.ui : 4.ui)
        .clipShape(Capsule())
        .flickAnimation(Motion.focus, value: thick)
    }

    private func handle(width: Double) -> some View {
        Circle()
            .fill(.white)
            .frame(width: 12.ui, height: 12.ui)
            .shadow(color: .black.opacity(0.5), radius: 5, y: 2)
            .scaleEffect(showFocus ? 1.25 : 0.001)
            .opacity(showFocus ? 1 : 0)
            .flickAnimation(Motion.focus, value: showFocus)
            .offset(x: width * fraction(fillMs) - 6.ui)
            .allowsHitTesting(false)
    }

    /// Where the chapter tooltip's centre sits: over `x`, kept inside the
    /// bar by half its measured width (centred when it is wider than the bar).
    nonisolated static func tooltipCenter(at x: Double, barWidth: Double, tooltipWidth: Double) -> Double {
        let half = tooltipWidth / 2
        guard barWidth > tooltipWidth else { return barWidth / 2 }
        return min(max(x, half), barWidth - half)
    }

    /// The chapter under `ms`, with its index (the last one starting at or before it).
    private func chapter(at ms: Int) -> (Int, Chapter)? {
        chapters.enumerated().last { $0.element.startMs <= ms }.map { ($0.offset, $0.element) }
    }

    private func tooltip(index: Int, chapter: Chapter, at ms: Int, width: Double) -> some View {
        let x = Self.tooltipCenter(at: width * fraction(Double(ms)), barWidth: width, tooltipWidth: tooltipWidth)
        return VStack(spacing: 2) {
            Text(chapter.title ?? L("Chapter \(index + 1)"))
                .font(.flick(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Text(verbatim: Format.clock(ms: chapter.startMs))
                .font(.flick(size: 12).monospacedDigit())
                .foregroundStyle(.white.opacity(0.6))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: 256)
        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1) }
        .shadow(color: .black.opacity(0.8), radius: 15, y: 12)
        .fixedSize()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tooltipWidth = $0 }
        .alignmentGuide(.leading) { $0[HorizontalAlignment.center] - x }
        .alignmentGuide(VerticalAlignment.center) { $0[.bottom] + 12 + 10 }
        .allowsHitTesting(false)
    }
}
