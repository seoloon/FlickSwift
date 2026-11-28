import SwiftUI

/// The code to read out or type on another device, big and white.
struct CodeBadge: View {
    var code: String
    var body: some View {
        Text(code)
            .font(.flick(size: code.count > 8 ? 22 : 36, weight: .bold, design: .monospaced))
            .tracking(code.count > 8 ? 2 : 8)
            .foregroundStyle(.black)
            .padding(.horizontal, 24).padding(.vertical, 12)
            .background(.white, in: RoundedRectangle(cornerRadius: 25, style: .continuous))
            .minimumScaleFactor(0.5).lineLimit(1)
            #if !os(tvOS)
            .textSelection(.enabled)
            #endif
            .accessibilityLabel(L("Code \(code.map(String.init).joined(separator: " "))"))
    }
}

/// The body of the "Add a Jellyfin Server" dialog.
struct AddJellyfinView: View {
    @Bindable var model: AddJellyfinModel
    private enum RowButton: Hashable { case signIn, quickConnect }
    @FocusState private var rowFocus: RowButton?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch model.step {
            case .address, .probing:
                address
            case .credentials(let name):
                serverCard(name)
                credentials
            case .quickConnect(let code):
                serverCard(model.serverName ?? "Jellyfin")
                quickConnect(code)
            case .done:
                Spinner(label: L("Connecting…"))
            case .failed(let message):
                Notice(tone: .error) { Text(message) }
                FlickButton(L("Start Again"), variant: .ghost) { model.changeServer() }
                    .takesRemoteFocusOnAppear()
            }
            if let error = model.error, model.step != .done {
                Notice(tone: .error) { Text(error) }
            }
        }
    }

    private var address: some View {
        VStack(alignment: .leading, spacing: 16) {
            FlickTextField(L("Server address"), text: $model.address, kind: .url,
                           prompt: L("192.168.1.20:8096 or https://jellyfin.example.com"), autofocus: true) { Task { await model.probe() } }
            HStack {
                FlickButton(model.step == .probing ? L("Connecting…") : L("Continue"), variant: .primary) { Task { await model.probe() } }
                    .disabled(!model.canContinue)
            }
        }
    }

    private func serverCard(_ name: String) -> some View {
        HStack {
            Text(name).font(.flick(size: 17, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 12)
            Text(verbatim: "Jellyfin \(model.serverVersion ?? "")").font(.flick(size: 14)).foregroundStyle(Theme.mutedForeground).lineLimit(1)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .flickGlass(in: RoundedRectangle(cornerRadius: 25, style: .continuous))
    }

    private var credentials: some View {
        VStack(alignment: .leading, spacing: 16) {
            FlickTextField(L("Username"), text: $model.username, autofocus: true)
            FlickTextField(L("Password"), text: $model.password, kind: .password) { Task { await model.login() } }
            Text(L("Your password is sent once to get a sign-in token. It is never stored; the token is kept in the system keychain."))
                .font(.flick(size: 13)).lineSpacing(4).foregroundStyle(Theme.mutedForeground)
            FlowLayout(spacing: 12, lineSpacing: 12) {
                FlickButton(L("Sign In"), variant: .primary) { Task { await model.login() } }.disabled(!model.canSignIn)
                    .tvFocusTag($rowFocus, .signIn)
                FlickButton(L("Use Quick Connect"), variant: .ghost) { Task { await model.startQuickConnect() } }.disabled(model.isBusy)
                    .tvFocusTag($rowFocus, .quickConnect)
                FlickButton(L("Change Server"), variant: .ghost) { model.changeServer() }
            }
            .tvEntersOnFirst($rowFocus, model.canSignIn ? .signIn : .quickConnect)
        }
    }

    private func quickConnect(_ code: String) -> some View {
        VStack(spacing: 16) {
            Text(L("On a device already signed in, open Quick Connect and enter"))
                .foregroundStyle(Theme.mutedForeground).multilineTextAlignment(.center)
            CodeBadge(code: code)
            Spinner(label: L("Waiting for approval"))
            FlickButton(L("Cancel"), variant: .ghost, size: .sm) { model.cancelQuickConnect() }
                .takesRemoteFocusOnAppear()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}
