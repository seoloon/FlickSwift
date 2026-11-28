import SwiftUI

/// General (`Settings.tsx` `general`): *Start in Flick Frame*, read at the
/// next launch (`AppModel.init`). Listed on macOS and iPad only
/// (`SettingsSection.shown`); the desktop's Updates is dropped (spec §5).
struct GeneralRows: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        SettingsGroup {
            ToggleRow(L("Start in Flick Frame"), hint: L("Open full screen in TV mode."), isOn: $app.settings.general.startInMaxiFrame)
        }
    }
}
