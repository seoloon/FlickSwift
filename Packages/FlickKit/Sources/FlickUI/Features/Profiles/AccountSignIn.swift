import SwiftUI
import FlickCore
import FlickCatalog
import FlickProviders

/// Signing a pending Jellyfin account in, once, while entering a profile:
/// password or Quick Connect, or skip it for now (`AccountSignIn.tsx`).
/// The connection is kept like any sign-in (`jellyfin_login`).
struct AccountSignIn: View {
    var account: ProfileAccount
    var onDone: () -> Void

    @Environment(ServerRegistry.self) private var registry
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @State private var quick: QuickConnectResult?

    /// Quick Connect asks the server this often (`setInterval(…, 2000)`).
    static let pollInterval: Duration = .seconds(2)

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 8) {
                ProviderLogo(kind: account.kind)
                Text(account.serverName).font(.system(size: 16, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(.white.opacity(0.7))
            Text(intro).font(.system(size: 15)).foregroundStyle(.white.opacity(0.8))
            if let quick {
                VStack(spacing: 8) {
                    Text(verbatim: quick.code)
                        .font(.system(size: 36, weight: .bold).monospacedDigit()).tracking(10.8)
                        #if !os(tvOS)
                        .textSelection(.enabled)
                        #endif
                        .accessibilityLabel(L("Code \(quick.code.map(String.init).joined(separator: " "))"))
                    Text(L("Enter this code in Jellyfin, under Quick Connect."))
                        .font(.system(size: 14)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
            } else {
                FlickTextField(L("Password"), text: $password, kind: .password, autofocus: true) { Task { await signIn() } }
            }
            if let error {
                Notice(tone: .error) { Text(error) }
            }
            FlowLayout(spacing: 12, lineSpacing: 12) {
                if quick == nil {
                    FlickButton(L("Sign In"), variant: .primary) { Task { await signIn() } }.disabled(busy)
                    FlickButton(L("Quick Connect")) { Task { await startQuick() } }
                }
                FlickButton(L("Skip"), variant: .ghost, action: onDone)
            }
            .modifier(MenuFocusSection())
        }
        .padding(32)
        .frame(maxWidth: 480)
        .flickGlass(.strong, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .task(id: quick?.secret) { await poll() }
    }

    /// "Sign in as **name** once; Flick remembers it."
    private var intro: AttributedString {
        var text = AttributedString(L("Sign in as \(account.userName) once; Flick remembers it."))
        if let range = text.range(of: account.userName) {
            text[range].font = .system(size: 15, weight: .bold)
            text[range].foregroundColor = .white
        }
        return text
    }

    private func signIn() async {
        guard !busy else { return }
        busy = true
        error = nil
        do {
            // The password is sent once for a token and never stored.
            let session = try await registry.jellyfinAuth().login(base: account.baseURL, username: account.userName, password: password)
            try await keep(session)
        } catch {
            self.error = errorText(error)
            busy = false
        }
    }

    private func startQuick() async {
        error = nil
        do {
            quick = try await registry.jellyfinAuth().quickConnectStart(base: account.baseURL)
        } catch {
            self.error = errorText(error)
        }
    }

    /// Every 2 s until approved; an error shows and polling goes on, as the desktop's.
    private func poll() async {
        guard let secret = quick?.secret else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.pollInterval)
            guard !Task.isCancelled else { return }
            do {
                guard let session = try await registry.jellyfinAuth().quickConnectPoll(base: account.baseURL, secret: secret) else { continue }
                guard !Task.isCancelled else { return }
                try await keep(session)
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.error = errorText(error)
            }
        }
    }

    private func keep(_ session: JellyfinSession) async throws {
        try await registry.register(ServerRegistry.jellyfinDescriptor(session), token: session.token)
        onDone()
    }
}
