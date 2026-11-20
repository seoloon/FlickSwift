#if os(macOS)
import SwiftUI
import FlickCore
import FlickPlayer

/// The mini player's chrome (`PipOverlay` in `PlayerView.tsx`): the title,
/// "Back to the full player" and Stop on top, the transport in the middle,
/// the timeline at the bottom, over black at 35 %, shown while the pointer
/// is over the video or while paused (fading over 0.2 s). Everything else
/// drags the window; a double click returns to the full player.
///
/// Added here: the system's Picture in Picture button, when the title can
/// go there (`PiPController.isPossible`).
struct PiPOverlay: View {
    let model: PlayerModel
    var visible: Bool
    @State private var scrubMs: Int?

    var body: some View {
        VStack(spacing: 0) {
            top
            Spacer(minLength: 0)
            transport
            Spacer(minLength: 0)
            timeline
        }
        .padding(8)
        .background {
            // Between the controls the window still drags, and a double
            // click still returns to the full player.
            Color.black.opacity(0.35)
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
                .simultaneousGesture(TapGesture(count: 2).onEnded { model.exitMiniPlayer() })
                .allowsWindowActivationEvents(true)
        }
        .foregroundStyle(.white)
        .opacity(visible ? 1 : 0)
        .flickAnimation(.easeInOut(duration: 0.2), value: visible)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
    }

    private var title: String {
        guard let item = model.item else { return "" }
        return item.episode.flatMap(\.seriesTitle) ?? item.title
    }

    private var top: some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 6)
                .shadow(color: .black.opacity(0.7), radius: 6, y: 1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if model.pip.isPossible {
                PiPButton(icon: model.systemPiP ? "pip.exit" : "pip.enter", label: L("Picture in Picture")) {
                    if model.systemPiP { model.pip.stop() } else { model.startSystemPictureInPicture() }
                }
                .disabled(model.pip.isStarting)
            }
            PiPButton(icon: "arrow.up.left.and.arrow.down.right", label: L("Back to the full player")) { model.exitMiniPlayer() }
            PiPButton(icon: "xmark", label: L("Stop")) { model.leave() }
        }
    }

    private var transport: some View {
        HStack(spacing: 8) {
            PiPButton(icon: "arrow.counterclockwise", label: L("Back 10 seconds")) { model.seek(by: -PlaybackFlow.seekStepMs) }
            let paused = model.phase == .paused
            PiPButton(icon: paused ? "play.fill" : "pause.fill", label: paused ? L("Play") : L("Pause"), large: true) { model.togglePause() }
            PiPButton(icon: "arrow.clockwise", label: L("Forward 10 seconds")) { model.seek(by: PlaybackFlow.seekStepMs) }
        }
    }

    private var timeline: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !visible || (model.phase != .playing && scrubMs == nil))) { _ in
            let shown = model.shownPositionMs()
            let duration = model.timeline.durationMs ?? 0
            HStack(spacing: 8) {
                Text(verbatim: Format.clock(ms: scrubMs ?? shown))
                Timeline(
                    fillMs: Double(scrubMs ?? shown), durationMs: duration, bufferedMs: model.snapshot?.bufferedMs,
                    markers: model.markers, chapters: model.snapshot?.chapters ?? [], showFocus: false,
                    onScrub: { scrubMs = $0 },
                    onSeek: { model.seek(to: $0) },
                    onActivate: { model.togglePause() },
                    onStep: { model.seek(by: $0) })
                if duration > 0 {
                    Text(verbatim: "−" + Format.clock(ms: max(0, duration - shown)))
                }
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.8))
            .shadow(color: .black.opacity(0.7), radius: 6, y: 1)
            .padding(.horizontal, 4)
        }
    }
}

/// The overlay's buttons: black 40 %, 60 % under the pointer, 16 pt icons
/// (the desktop's `small`); the play / pause one is larger.
private struct PiPButton: View {
    var icon: String
    var label: String
    var large = false
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: large ? 20 : 16, weight: .semibold))
                .frame(width: large ? 44 : 32, height: large ? 44 : 32)
                .background(Circle().fill(.black.opacity(hovering ? 0.6 : 0.4)))
                .contentShape(Circle())
        }
        .buttonStyle(FlickPressStyle())
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
#endif
