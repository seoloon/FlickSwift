import SwiftUI
import FlickCore
import FlickCatalog

extension View {
    /// "Other User" (mode B): sign in to a Jellyfin server as someone its
    /// sign-in screen does not list. The new connection forms (or joins) a
    /// profile by name (`OtherUserDialog.tsx`).
    func otherUserDialog(isPresented: Binding<Bool>) -> some View {
        flickDialog(isPresented: isPresented, title: L("Other User"),
                    description: L("Sign in as someone the server does not list. Plex Home members are listed already.")) {
            OtherUserForm { isPresented.wrappedValue = false }
        }
    }
}

private struct OtherUserForm: View {
    var close: () -> Void

    @Environment(ServerRegistry.self) private var registry
    @State private var server: ServerID?
    @State private var username = ""
    @State private var password = ""
    @State private var error: String?
    @State private var busy = false

    /// Every Jellyfin server once (several connections to one server share it).
    private var jellyfins: [ServerDescriptor] {
        var seen = Set<String>()
        return registry.descriptors.filter { $0.kind == .jellyfin && seen.insert($0.remoteID).inserted }
    }

    var body: some View {
        let jellyfins = jellyfins
        let chosen = jellyfins.first { $0.id == server } ?? jellyfins.first
        VStack(alignment: .leading, spacing: 16) {
            if jellyfins.isEmpty {
                Notice { Text(L("Add a Jellyfin server first.")) }
            } else {
                if jellyfins.count > 1 {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("Server")).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.mutedForeground).padding(.horizontal, 4)
                        Segmented(jellyfins.map { Choice(Optional($0.id), $0.name) },
                                  selection: Binding(get: { chosen?.id }, set: { server = $0 }), label: L("Server"))
                    }
                }
                FlickTextField(L("Username"), text: $username, autofocus: true)
                FlickTextField(L("Password"), text: $password, kind: .password) { Task { await submit(chosen) } }
                if let error {
                    Notice(tone: .error) { Text(error) }
                }
                FlickButton(L("Sign In"), variant: .primary) { Task { await submit(chosen) } }
                    .disabled(username.isEmpty || busy)
            }
        }
    }

    private func submit(_ chosen: ServerDescriptor?) async {
        guard let chosen, !username.isEmpty, !busy else { return }
        busy = true
        defer { busy = false }
        error = nil
        do {
            // The password is sent once for a token and never stored.
            let session = try await registry.jellyfinAuth().login(base: chosen.baseURL, username: username, password: password)
            try await registry.register(ServerRegistry.jellyfinDescriptor(session), token: session.token)
            password = ""
            close()
        } catch {
            self.error = errorText(error)
        }
    }
}
