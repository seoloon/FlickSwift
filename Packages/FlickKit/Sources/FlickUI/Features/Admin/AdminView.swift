import SwiftUI
import FlickCore
import FlickCatalog

/// Server management, limited to what the signed-in account is allowed to
/// do. Each section loads independently: a refusal on one is shown in its
/// place. Port of `Admin.tsx`.
struct AdminView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.metrics) private var metrics
    @State private var model: AdminModel

    init(model: AdminModel) { _model = State(initialValue: model) }

    private struct LoadKey: Hashable {
        var ready: Bool
        var server: ServerID?
    }

    var body: some View {
        Page {
            PageHeader(L("Server Management"),
                       lead: L("Only actions your account is allowed to perform are shown. The server checks every request.")) {
                if model.servers.count > 1, let server = model.server {
                    Segmented(model.servers.map { Choice($0.id, $0.name) },
                              selection: Binding(get: { server }, set: { model.pick($0) }), label: L("Server"))
                }
            }
            content
        }
        .onChange(of: app.serversKey, initial: true) {
            #if DEBUG
            if AdminDemo.isOn { model.setServers(AdminDemo.entries); return }
            #endif
            model.setServers(app.servers)
        }
        .task(id: LoadKey(ready: app.ready, server: model.server)) {
            guard app.ready else { return }
            await model.load()
        }
    }

    @ViewBuilder private var content: some View {
        if !app.ready {
            CenteredSpinner()
        } else if model.servers.isEmpty {
            Text(L("None of your accounts administers a connected server."))
                .font(.flick(size: 18)).foregroundStyle(Theme.mutedForeground)
        } else if let failure = model.failure {
            Notice(tone: .error) { Text(failure) }
        } else if let overview = model.overview {
            panels(overview)
        } else {
            CenteredSpinner()
        }
    }

    private func panels(_ o: AdminOverview) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            section(L("Server"), o.info) { info in
                VStack(alignment: .leading, spacing: 10) {
                    Facts(rows: [(L("Name"), info.name), (L("Version"), info.version)]
                          + (info.os.map { [(L("System"), $0)] } ?? [])
                          + info.extra.map { ($0.label, $0.value) })
                    if info.updateAvailable == true { Pill(L("Update available"), tone: .warn) }
                }
            }
            section(L("Playing Now"), o.sessions) { sessions in
                if sessions.isEmpty {
                    Text(L("Nobody is watching right now.")).font(.flick(size: 14)).foregroundStyle(Theme.mutedForeground)
                } else {
                    rows(sessions.map { SessionRow(session: $0) })
                }
            }
            Panel(L("Libraries")) {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(libraries, id: \.id) { library in
                        FlickButton(L("Scan \(library.name)"), icon: "arrow.clockwise", size: .sm) {
                            Task { await model.scan(library) }
                        }
                    }
                }
                .tvFocusSection()
            }
            section(L("Scheduled Tasks"), o.tasks) { tasks in
                rows(tasks.map { TaskRow(task: $0) { task in Task { await model.runTask(task) } } })
                    .tvFocusSection()
            }
            section(L("Users"), o.users) { users in
                rows(users.map { UserRow(user: $0) })
            }
            section(L("Log Files"), o.logs) { logs in
                rows(logs.prefix(20).map { LogRow(name: $0) })
            }
        }
    }

    private var libraries: [Library] {
        #if DEBUG
        if AdminDemo.isOn { return AdminDemo.libraries }
        #endif
        return app.libraries.first { $0.server.id == model.server }?.libraries ?? []
    }

    /// A panel whose section answered, or the server's reason in its place.
    private func section<T, Body: View>(_ title: String, _ result: Result<T, FlickError>,
                                        @ViewBuilder _ body: (T) -> Body) -> some View {
        Panel(title) {
            switch result {
            case .success(let value): body(value)
            case .failure(let error):
                Text(error.message).font(.flick(size: 14)).foregroundStyle(Theme.mutedForeground)
            }
        }
    }

    /// Rows divided by hairlines (`divide-y divide-white/[0.07]`).
    private func rows<Row: View>(_ views: [Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(views.enumerated()), id: \.offset) { index, row in
                if index > 0 { Rectangle().fill(.white.opacity(0.07)).frame(height: 1) }
                row
            }
        }
        .font(.flick(size: 15))
    }
}

private struct SessionRow: View {
    var session: AdminSession

    var body: some View {
        FlowLayout(spacing: 8, lineSpacing: 4) {
            Text(session.user.isEmpty ? L("Unknown user") : session.user).fontWeight(.semibold)
            Text(L("on \(session.device.isEmpty ? session.client : session.device)")).foregroundStyle(Theme.mutedForeground)
            if let title = session.title, !title.isEmpty { Text(verbatim: "· \(title)").foregroundStyle(.white.opacity(0.85)) }
            if session.transcoding == true { Pill(L("Transcoding"), tone: .warn) }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .readableLine()
    }
}

private struct TaskRow: View {
    var task: AdminTask
    var run: (AdminTask) -> Void

    /// "state · 40 % · last run: Completed".
    private var detail: String {
        var text = task.state
        if let progress = task.progress { text += " · \(Int(progress.rounded())) %" }
        if let last = task.lastResult { text += " · " + L("last run: \(last)") }
        return text
    }

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(task.name).lineLimit(1)
                Text(detail).font(.flick(size: 12)).foregroundStyle(Theme.mutedForeground).lineLimit(1)
            }
            Spacer(minLength: 0)
            FlickButton(L("Run"), icon: "play.fill", variant: .ghost, size: .sm) { run(task) }
        }
        .padding(.vertical, 8)
    }
}

private struct UserRow: View {
    var user: AdminUser

    var body: some View {
        HStack(spacing: 8) {
            Text(user.name)
            if user.isAdmin { Pill(L("Administrator")) }
            if user.isDisabled { Pill(L("Disabled"), tone: .warn) }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .readableLine()
    }
}

private struct LogRow: View {
    var name: String

    var body: some View {
        Text(name)
            .font(.flick(size: 12, design: .monospaced))
            .foregroundStyle(.white.opacity(0.8))
            .lineLimit(1)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .readableLine()
    }
}
