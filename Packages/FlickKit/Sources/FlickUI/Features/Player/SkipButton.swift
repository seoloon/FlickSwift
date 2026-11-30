import SwiftUI
import FlickPlayer

/// Skip Intro / Skip Recap / Skip Credits, and the Skip of a preroll
/// (`PlayerView.tsx`): a primary button at the bottom right, 32 pt from the
/// edge and 16 pt above the bar's band (`--bar-h` + 1rem). Each shows on its
/// own for 12 s (`PlaybackFlow.skipShown`), then only with the controls
/// (`PlayerModel.skipButtonVisible`, `prerollSkipVisible`). It takes focus as
/// it appears (the desktop's `autoFocus`): the remote's select skips.
struct SkipButton: View {
    let model: PlayerModel
    var focus: FocusState<PlayerFocus?>.Binding

    /// The desktop's `--bar-h` (8.5rem) plus 1rem: the bottom bar's band.
    static let bottomInset: CGFloat = 136 + 16

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear
            if let marker = model.activeMarker, model.skipButtonVisible {
                button(PlaybackFlow.skipLabel(marker.kind)) { model.seek(to: marker.endMs) }
                    .id("skip:\(marker.kind.rawValue):\(marker.startMs)")
            } else if model.prerollSkipVisible {
                button(L("Skip")) { model.advancePreroll() }
                    .id("skip:preroll")
            }
        }
        .padding(.trailing, 32)
        .padding(.bottom, Self.bottomInset)
        .flickAnimation(Motion.panel, value: model.skipButtonVisible || model.prerollSkipVisible)
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        FlickButton(title, variant: .primary, size: .md) {
            model.poke()
            action()
        }
        .focused(focus, equals: .skip)
        .modifier(TakesRemoteFocus(focus: focus, as: .skip, held: model.panelOpen))
        .transition(.opacity.combined(with: .offset(y: 12)))
    }
}

/// tvOS: the view takes focus as it appears and gives it back to the
/// timeline as it goes (the desktop's `autoFocus` group). Elsewhere a button
/// only takes focus with Full Keyboard Access, so asking would only take
/// it from the timeline and the player's keys with it.
struct TakesRemoteFocus: ViewModifier {
    var focus: FocusState<PlayerFocus?>.Binding
    var target: PlayerFocus
    /// A panel is open: the button shows without taking the remote from its rows.
    var held: Bool

    init(focus: FocusState<PlayerFocus?>.Binding, as target: PlayerFocus, held: Bool = false) {
        self.focus = focus
        self.target = target
        self.held = held
    }

    func body(content: Content) -> some View {
        #if os(tvOS)
        content
            .onAppear { if !held { focus.wrappedValue = target } }
            .onDisappear { if focus.wrappedValue == target { focus.wrappedValue = .timeline } }
        #else
        content
        #endif
    }
}
