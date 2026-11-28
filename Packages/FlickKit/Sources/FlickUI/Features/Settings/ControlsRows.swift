import SwiftUI

/// Controls (`Settings.tsx` `controls`): the keys, then the game
/// controllers (`GamepadInput`). On tvOS the Siri Remote stands for the
/// keys, and the system's own dead zone and A / B apply: only *Use game
/// controllers* (the bumpers and View) is Flick's there.
struct ControlsRows: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        #if os(tvOS)
        SettingsGroup(L("Keyboard & Remote"), content: { EmptyView() }, note: {
            Text(L("Siri Remote: swipe or press to move, click to open, Menu goes back, Play/Pause plays or pauses."))
        })
        SettingsGroup(L("Game Controller")) {
            ToggleRow(L("Use game controllers"), isOn: $app.settings.controller.enabled)
        }
        #else
        SettingsGroup(L("Keyboard & Remote")) {
            InfoRow(L("Arrows"), value: L("Move between items. In the player, left and right skip 10 s when controls are hidden."))
            InfoRow(L("Enter"), value: L("Open or activate"))
            InfoRow(L("Escape / Backspace"), value: L("Back"))
            InfoRow(L("Space"), value: L("Play or pause"))
            InfoRow(L("Menu key"), value: L("Toggle Flick Frame"))
            InfoRow(L("Media keys"), value: L("Play/pause, fast forward and rewind from remotes that send them."))
        }
        SettingsGroup(L("Game Controller")) {
            ToggleRow(L("Use game controllers"), isOn: $app.settings.controller.enabled)
            SliderRow(L("Stick dead zone"), value: $app.settings.controller.deadzone, in: 0.1...0.8, step: 0.05, format: percent)
            ToggleRow(L("Swap A and B"), hint: L("Nintendo-style confirm button."), isOn: $app.settings.controller.swapConfirm)
        } note: {
            Text(L("D-pad or left stick moves, A opens, B goes back, Start plays or pauses, right stick scrolls, bumpers skip 10 seconds (or switch tabs in Flick Frame), View toggles Flick Frame."))
        }
        #endif
    }
}
