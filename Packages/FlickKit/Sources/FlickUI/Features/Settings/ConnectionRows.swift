import SwiftUI
import Observation
import FlickCore
import FlickServer

/// Settings › Flick Server › Connection (`Connection.tsx`): the invitation
/// link, which goes to the Keychain through the service and never comes back
/// (only the address does), and the step-by-step connection test.
@MainActor @Observable
final class ConnectionModel {
    var link = ""
    private(set) var busy = false
    private(set) var error: String?
    /// The test `Connect` ran on the typed link.
    private(set) var report: DiagnosisReport?
    private(set) var testing = false
    private(set) var testReport: DiagnosisReport?
    @ObservationIgnored let server: FlickServerService
    @ObservationIgnored private let watchOn: () -> Bool
    @ObservationIgnored private let turnWatchOn: () -> Void
    @ObservationIgnored private let toast: (String) -> Void

    init(server: FlickServerService, watchOn: @escaping () -> Bool, turnWatchOn: @escaping () -> Void, toast: @escaping (String) -> Void) {
        self.server = server
        self.watchOn = watchOn
        self.turnWatchOn = turnWatchOn
        self.toast = toast
    }

    var canConnect: Bool { !busy && !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Checks the link with its server, then keeps it only when the server answers and is ready.
    func connect() async {
        guard canConnect else { return }
        busy = true
        error = nil
        report = nil
        defer { busy = false }
        do throws(InviteError) {
            let added = try await server.add(link: link)
            report = added.report
            if added.saved {
                let address = added.info.address
                link = ""
                toast(L("Connected to \(address)"))
                // A first link turns watch together on: that is what people add a server for.
                if !watchOn() { turnWatchOn() }
            } else if let failure = added.saveFailure {
                // The server is fine but the Keychain refused the link: its own message and code.
                error = errorText(failure)
            } else if added.info.loopback {
                // The server wrote its own bind address into the link (no public URL set on it).
                error = FlickCode.linkNotSaved.suffix(L("Nothing was saved: this link points at \(added.info.address), the server's own machine, which no other device can reach. Set the server's public address, then create a new invitation link."))
            } else {
                error = FlickCode.linkNotSaved.suffix(L("Nothing was saved: the server didn't answer or isn't ready yet. Check the link, then try again."))
            }
        } catch {
            // A link that doesn't parse: the message is already a sentence for the person.
            self.error = error.code.suffix(error.message)
        }
    }

    func remove() {
        do throws(FlickError) {
            try server.clear()
            report = nil
            testReport = nil
        } catch {
            toast(errorText(error))
        }
    }

    func runTest() async {
        guard !testing else { return }
        testing = true
        testReport = await server.diagnose()
        testing = false
    }
}

struct ConnectionRows: View {
    @Environment(AppModel.self) private var app
    @State private var model: ConnectionModel?

    // Built eagerly, as `MetadataRows`: a `Group` with no child yet never
    // runs its `onAppear`, which left this tab empty on every platform.
    var body: some View {
        let model = model ?? makeModel()
        ConnectionGroups(model: model)
            .onAppear { if self.model == nil { self.model = model } }
    }

    private func makeModel() -> ConnectionModel {
        // The closures run long after `body` (once Connect's checks are back): the model, not the environment.
        let app = self.app
        return ConnectionModel(server: app.server, watchOn: { app.settings.flickSync.enabled },
                               turnWatchOn: { app.settings.flickSync.enabled = true }, toast: { app.show($0) })
    }
}

private struct ConnectionGroups: View {
    @Bindable var model: ConnectionModel
    @Environment(Router.self) private var router

    var body: some View {
        invitation
        test
            // A `flickserver://` link was opened: the field is filled, nothing is saved until Connect.
            .onChange(of: router.invitationDraft, initial: true) { _, _ in
                if let draft = router.takeInvitationDraft() { model.link = draft }
            }
    }

    private var invitation: some View {
        let info = model.server.info
        return SettingsGroup(L("Invitation")) {
            if let info {
                InfoRow(L("Server"), value: info.tls ? info.address : L("\(info.address) (not encrypted)"))
            }
            VStack(alignment: .leading, spacing: 16) {
                if info?.insecureRemote == true {
                    Notice(tone: .warn) {
                        Text(L("This server is reached without encryption across the Internet: your sign-in tokens travel in the clear. Ask for an https link."))
                    }
                }
                FlickTextField(info == nil ? L("Invitation link") : L("Replace with a new link"), text: $model.link, kind: .password,
                               prompt: "flickserver://…") {
                    if model.canConnect { Task { await model.connect() } }
                }
                if let error = model.error {
                    Notice(tone: .error) { Text(error) }
                }
                if let report = model.report { DiagnosisList(report: report) }
                HStack(spacing: 12) {
                    FlickButton(model.busy ? L("Connecting…") : L("Connect"), variant: .primary, size: .sm) { Task { await model.connect() } }
                        .disabled(!model.canConnect)
                    if info != nil {
                        FlickButton(L("Remove Link"), variant: .danger, size: .sm) { model.remove() }
                    }
                    Spacer(minLength: 0)
                }
                .tvFocusSection()
            }
            .padding(16)
        } note: {
            Text(L("Paste the invitation link from your Flick Server's administrator: it holds the address and the key, and serves watch together and downloads alike. It is stored in the system keychain."))
        }
    }

    private var test: some View {
        SettingsGroup(L("Connection")) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    FlickButton(model.testing ? L("Testing…") : L("Test Connection"), variant: .primary, size: .sm) { Task { await model.runTest() } }
                        .disabled(model.testing)
                    Spacer(minLength: 0)
                }
                .tvFocusSection()
                if let report = model.testReport { DiagnosisList(report: report) }
            }
            .padding(16)
        } note: {
            Text(L("Checks the saved settings step by step and tells you what to fix. Nothing is created on the server."))
        }
    }
}

/// The steps of a connection test, then the one sentence that matters.
struct DiagnosisList: View {
    var report: DiagnosisReport

    static func label(_ step: DiagnosisStep) -> String {
        switch step {
        case .config: L("Settings")
        case .reach: L("Server reachable")
        case .ready: L("Server ready")
        case .clock: L("Clock")
        case .auth: L("Sign-in key")
        }
    }

    var body: some View {
        let failed = report.checks.first { $0.status == .failed }
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(report.checks, id: \.step) { check in
                    HStack(alignment: .top, spacing: 12) {
                        mark(check.status)
                            .font(.flick(size: 14, weight: .semibold))
                            .frame(width: 16)
                            .padding(.top, 2)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.label(check.step)).font(.flick(size: 15)).foregroundStyle(.white.opacity(0.9))
                            if check.status != .ok {
                                Text(check.detail)
                                    .font(.flick(size: 14))
                                    .lineSpacing(2)
                                    .foregroundStyle(Theme.mutedForeground)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(word(check.status))
                }
            }
            Notice(tone: failed == nil ? .info : .error) {
                Text(failed?.detail ?? L("Everything checks out. Watch together is ready to use."))
            }
        }
    }

    @ViewBuilder private func mark(_ status: DiagnosisStatus) -> some View {
        switch status {
        case .ok: Image(systemName: "checkmark").foregroundStyle(Color(.sRGB, red: 0.204, green: 0.827, blue: 0.6))
        case .failed: Image(systemName: "xmark").foregroundStyle(Theme.errorText)
        case .skipped: Image(systemName: "minus").foregroundStyle(.white.opacity(0.4))
        }
    }

    private func word(_ status: DiagnosisStatus) -> String {
        switch status {
        case .ok: L("Passed")
        case .failed: L("Failed")
        case .skipped: L("Skipped")
        }
    }
}
