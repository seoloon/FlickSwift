import SwiftUI
import FlickCore
import FlickCatalog

/// Settings › Servers, a page of its own until Settings (task 18) hosts it: the connections with their health, an on / off
/// switch and removal, and the two ways to add one. Port of `ServerManager`
/// in `Servers.tsx`.
struct ServersView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    /// Inside Settings: the section's pane (title, introduction), no page header.
    var pane: PaneConfig?

    /// The dialog on screen: one enum, one `flickDialog`.
    @State private var sheet: Sheet?

    private enum Sheet {
        case jellyfin(AddJellyfinModel)
        case plex(AddPlexModel)
        case remove(ServerEntry)
    }

    private var entries: [ServerEntry] { app.servers }

    var body: some View {
        pageContent
        // Outside the scroller: a preference set inside it does not reach the shell's dialog host.
        .task(id: connectedIDs) { await refreshStatuses() }
        .flickDialog(isPresented: sheetShown, title: sheetTitle, description: sheetDescription) { sheetContent }
        #if DEBUG
        .task { await runDemo() }
        #endif
        .onChange(of: jellyfinModel?.step) { _, step in if step == .done { closeSoon() } }
        .onChange(of: plexModel?.step) { _, step in if step == .done { closeSoon() } }
    }

    @ViewBuilder private var pageContent: some View {
        if let pane {
            SettingsPane(pane) {
              Text(L("Every server you add joins one library. Titles found on several servers appear once and play from the best source. Sign-in tokens are stored in the system keychain."))
                .font(.system(size: 15))
                .lineSpacing(5)
                .foregroundStyle(Theme.mutedForeground)
              content
            }
        } else {
            Page {
                PageHeader(L("Servers"), lead: L("Where your movies and shows come from."))
                content
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 24) {
            FlowLayout(spacing: 12, lineSpacing: 12) {
                FlickButton(L("Add Jellyfin Server"), icon: "plus", variant: .primary) { openJellyfin() }
                    .remembersRemoteFocus()
                FlickButton(L("Add Plex Account"), icon: "plus") { openPlex() }
                    .remembersRemoteFocus()
            }
            if entries.isEmpty {
                Text(L("No servers yet.")).font(.system(size: 18)).foregroundStyle(Theme.mutedForeground)
            } else {
                VStack(spacing: 16) {
                    ForEach(entries, id: \.server.id) { entry in
                        ServerRow(entry: entry, onToggle: { toggle(entry, $0) }, onRemove: { sheet = .remove(entry) })
                            .transition(.opacity.combined(with: .offset(y: 16)))
                    }
                }
                .animation(.easeOut(duration: 0.4), value: entries.map(\.server.id))
            }
        }
    }

    // MARK: Dialog presentation

    private var sheetShown: Binding<Bool> {
        Binding(get: { sheet != nil }, set: { if !$0 { close() } })
    }

    private var jellyfinModel: AddJellyfinModel? { if case .jellyfin(let m) = sheet { m } else { nil } }
    private var plexModel: AddPlexModel? { if case .plex(let m) = sheet { m } else { nil } }

    private var sheetTitle: String {
        switch sheet {
        case .jellyfin: L("Add a Jellyfin Server")
        case .plex: L("Add Plex Servers")
        case .remove(let entry): L("Remove \(entry.server.name)?")
        case nil: ""
        }
    }

    private var sheetDescription: String? {
        if case .remove = sheet { L("Flick forgets this connection and its sign-in. Nothing changes on the server.") } else { nil }
    }

    @ViewBuilder private var sheetContent: some View {
        switch sheet {
        case .jellyfin(let model): AddJellyfinView(model: model)
        case .plex(let model): AddPlexView(model: model)
        case .remove(let entry):
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                // The safe choice under the remote.
                FlickButton(L("Cancel"), variant: .ghost) { close() }
                    .takesRemoteFocusOnAppear()
                FlickButton(L("Remove"), icon: "trash", variant: .danger) { confirmRemove(entry) }
            }
        case nil: EmptyView()
        }
    }

    private func close() {
        jellyfinModel?.stop()
        plexModel?.stop()
        sheet = nil
    }

    private func openJellyfin() {
        let app = app
        let model = AddJellyfinModel(registry: app.registry, onAdded: { await app.reloadLibraries() })
        #if DEBUG
        model.fake = Self.fakeFlows
        #endif
        sheet = .jellyfin(model)
    }

    private func openPlex() {
        let app = app
        let open = openURL
        let model = AddPlexModel(registry: app.registry, openURL: { open($0) }, onAdded: { await app.reloadLibraries() })
        #if DEBUG
        model.fake = Self.fakeFlows
        #endif
        sheet = .plex(model)
    }

    /// A short beat on the finished step, then the dialog goes.
    private func closeSoon() {
        Task { try? await Task.sleep(for: .milliseconds(350)); close() }
    }

    // MARK: Actions

    private func toggle(_ entry: ServerEntry, _ enabled: Bool) {
        Task {
            do {
                try await app.registry.setEnabled(entry.server.id, enabled)
                await app.reloadLibraries()
            } catch {
                app.show(errorText(error))
            }
        }
    }

    private func confirmRemove(_ entry: ServerEntry) {
        sheet = nil
        Task {
            do {
                try await app.registry.remove(entry.server.id)
                await app.reloadLibraries()
            } catch {
                app.show(errorText(error))
            }
        }
    }

    #if DEBUG
    /// `-FlickDemoServers fake`: both add flows answer from made-up servers, without network (the tvOS UI tests).
    private static var fakeFlows: Bool {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-FlickDemoServers"), i + 1 < args.count else { return false }
        return args[i + 1] == "fake"
    }

    /// Debug builds only: `-FlickDemoServers jellyfin|credentials|login|plex` drives the add flows from
    /// the launch environment (`FLICK_JELLYFIN_*`, passed as `SIMCTL_CHILD_*`), so a simulator run needs no
    /// typing and no credential is ever written down. `login` makes exactly one attempt. Any other word
    /// (`fake`, `empty`) only opens Settings › Servers.
    private func runDemo() async {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-FlickDemoServers"), i + 1 < args.count else { return }
        let env = ProcessInfo.processInfo.environment
        switch args[i + 1] {
        case "jellyfin", "credentials", "login":
            openJellyfin()
                let model = jellyfinModel
            model?.address = env["FLICK_JELLYFIN_URL"] ?? ""
            guard args[i + 1] != "jellyfin" else { return }
            await model?.probe()
            guard args[i + 1] == "login" else { return }
            model?.username = env["FLICK_JELLYFIN_USER"] ?? ""
            model?.password = env["FLICK_JELLYFIN_PASSWORD"] ?? ""
            await model?.login()
        case "plex":
            let model = AddPlexModel(registry: app.registry, openURL: { _ in }, onAdded: { await app.reloadLibraries() })
            sheet = .plex(model)
            await model.start()
        default: break
        }
    }
    #endif

    // MARK: Status

    /// The connected servers; their health is checked when this changes.
    private var connectedIDs: [ServerID] { entries.filter { $0.connected && !$0.server.disabled }.map(\.server.id) }

    private func refreshStatuses() async {
        let registry = app.registry
        await withTaskGroup(of: Void.self) { group in
            for id in connectedIDs { group.addTask { await registry.refreshStatus(id) } }
        }
    }
}
