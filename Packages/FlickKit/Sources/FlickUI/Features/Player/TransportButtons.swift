import SwiftUI
import FlickPlayer

/// The centre of the bottom bar (`PlayerView.tsx`): previous episode,
/// back 10 s, play / pause, forward 10 s, Skip (a preroll), next episode.
/// Every press also shows the controls again.
struct TransportButtons: View {
    let model: PlayerModel

    var body: some View {
        HStack(spacing: 6) {
            if model.canPick && model.previous != nil {
                button("backward.end", L("Previous episode")) { model.playPrevious() }
            }
            button("arrow.counterclockwise", L("Back 10 seconds")) { model.seek(by: -PlaybackFlow.seekStepMs) }
            let paused = model.phase == .paused
            FlickButton(icon: paused ? "play" : "pause", iconFilled: true, variant: .ghost, size: .icon,
                        label: paused ? L("Play") : L("Pause")) {
                model.poke()
                model.togglePause()
            }
            button("arrow.clockwise", L("Forward 10 seconds")) { model.seek(by: PlaybackFlow.seekStepMs) }
            if model.intent.preroll != nil {
                button("forward.end", L("Skip")) { model.advancePreroll() }
            }
            if model.canPick && model.next != nil {
                button("forward.end", L("Next episode")) { model.playNext() }
            }
        }
    }

    private func button(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        FlickButton(icon: icon, variant: .ghost, size: .iconSmall, label: label) {
            model.poke()
            action()
        }
    }
}
