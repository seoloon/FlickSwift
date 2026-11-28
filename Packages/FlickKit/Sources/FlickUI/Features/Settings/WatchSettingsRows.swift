import SwiftUI
import FlickCore

/// Settings › Flick Server › Watch Together (`WatchSettings.tsx`): the switch
/// and the name shown to others. The server itself is set up in Connection.
struct WatchSettingsRows: View {
    @Environment(AppModel.self) private var app
    @State private var name = ""

    /// The Status row: the switch first, then what the server says.
    static func statusText(enabled: Bool, status: WatchStatus) -> String {
        if !enabled { return L("Off") }
        if status.available { return L("Available") }
        if status.configured { return status.message?.text ?? L("Unreachable") }
        return L("Not set up")
    }

    /// An empty name is none: the profile's name is used.
    static func blank(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var body: some View {
        @Bindable var app = app
        let status = app.watch.status
        if !status.configured {
            Notice(tone: .warn) { Text(L("Watch together needs your Flick Server: add its invitation link in the Connection tab first.")) }
        }
        SettingsGroup(L("Watch Together")) {
            ToggleRow(L("Enable watch together"), isOn: $app.settings.flickSync.enabled)
            InfoRow(L("Status"), value: Self.statusText(enabled: app.settings.flickSync.enabled, status: status))
        } note: {
            Text(L("Watch the same title as friends, each playing from their own server. Only the room and the playback position are shared: never your library or your sign-ins."))
        }
        SettingsGroup(L("You")) {
            VStack(alignment: .leading, spacing: 16) {
                FlickTextField(L("Name shown to others"), text: $name, prompt: L("Defaults to your profile name")) { save() }
                HStack {
                    FlickButton(L("Save"), variant: .primary, size: .sm) { save() }
                    Spacer(minLength: 0)
                }
                .tvFocusSection()
            }
            .padding(16)
        }
        .onAppear { name = app.settings.flickSync.displayName ?? "" }
    }

    private func save() {
        app.settings.flickSync.displayName = Self.blank(name)
        // The client is rebuilt for the new name: the status is read again.
        Task { await app.watch.refreshStatus() }
    }
}
