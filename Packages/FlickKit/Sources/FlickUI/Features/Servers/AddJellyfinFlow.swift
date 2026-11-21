import Foundation
import Observation
import OSLog
import FlickCore
import FlickNet
import FlickCatalog
import FlickProviders

/// What a person reads when something fails: the sentence, then its code
/// (`FLK-NET-001`), so a report can be matched with the error list.
/// Port of `errorText` in `DESK/ui/src/lib/errors.ts`.
func errorText(_ error: any Error) -> String {
    let flick = error as? FlickError ?? HTTPClient.map(error)
    let text = flick.message
    let suffix = "(\(flick.code))"
    return text.hasSuffix(suffix) ? text : "\(text.trimmingCharacters(in: .whitespaces)) \(suffix)"
}

/// Owns a polling task and cancels it when dropped, so a model that goes
/// away (dialog dismissed) never leaves a loop asking the server.
final class PollHandle: Sendable {
    private let task: Task<Void, Never>
    init(_ task: Task<Void, Never>) { self.task = task }
    func cancel() { task.cancel() }
    deinit { task.cancel() }
}

/// The steps of adding a Jellyfin server (`AddJellyfin` in `Servers.tsx`):
/// the address, then a user name and password or Quick Connect.
@MainActor @Observable
final class AddJellyfinModel {
    enum Step: Hashable {
        case address
        case probing
        case credentials(serverName: String)
        case quickConnect(code: String)
        case done
        /// The server answered but Flick could not keep the connection.
        case failed(message: String)
    }

    private(set) var step: Step = .address
    var address = ""
    var username = ""
    var password = ""
    /// The last error, shown under the form (sentence and code).
    private(set) var error: String?
    private(set) var serverVersion: String?
    /// A sign-in is in flight.
    private(set) var isBusy = false
    #if DEBUG
    /// Debug builds only (`-FlickDemoServers fake`, the tvOS UI tests): every
    /// step answers at once from a made-up server, with no network.
    @ObservationIgnored var fake = false
    #endif

    @ObservationIgnored private let registry: ServerRegistry
    @ObservationIgnored private let pollInterval: Duration
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let onAdded: @MainActor () async -> Void
    @ObservationIgnored private var base: URL?
    @ObservationIgnored private var polling: PollHandle?
    @ObservationIgnored private let log = Logger(subsystem: "com.seoloon.flick", category: "servers")

    /// `sleep` and `pollInterval` are injected so tests never wait seconds.
    init(registry: ServerRegistry, pollInterval: Duration = .seconds(3),
         sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         onAdded: @escaping @MainActor () async -> Void) {
        self.registry = registry
        self.pollInterval = pollInterval
        self.sleep = sleep
        self.onAdded = onAdded
    }

    var canContinue: Bool { !address.trimmingCharacters(in: .whitespaces).isEmpty && step != .probing }
    var canSignIn: Bool { !username.isEmpty && !isBusy }

    /// Checks that a Jellyfin server answers at `address`.
    func probe() async {
        guard canContinue else { return }
        #if DEBUG
        if fake { return step = .credentials(serverName: "Demo Server") }
        #endif
        step = .probing
        error = nil
        do {
            let (url, info) = try await registry.jellyfinAuth().probe(address)
            base = url
            serverVersion = info.version
            lastServerName = info.serverName ?? "Jellyfin"
            step = .credentials(serverName: lastServerName ?? "Jellyfin")
        } catch {
            step = .address
            self.error = errorText(error)
        }
    }

    func login() async {
        guard canSignIn, let base, case .credentials = step else { return }
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            let session = try await registry.jellyfinAuth().login(base: base, username: username, password: password)
            password = ""
            await finish(session)
        } catch {
            self.error = errorText(error)
        }
    }

    func startQuickConnect() async {
        #if DEBUG
        if fake, case .credentials(let name) = step {
            lastServerName = name
            return step = .quickConnect(code: "424242")
        }
        #endif
        guard let base, case .credentials(let name) = step, !isBusy else { return }
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            let auth = try registry.jellyfinAuth()
            let qc = try await auth.quickConnectStart(base: base)
            step = .quickConnect(code: qc.code)
            poll(auth: auth, base: base, secret: qc.secret, serverName: name)
        } catch {
            self.error = errorText(error)
        }
    }

    /// Every `pollInterval` (3 s, as the desktop) until approved, an error, or `cancel`.
    private func poll(auth: JellyfinAuth, base: URL, secret: String, serverName: String) {
        polling?.cancel()
        let (interval, sleep) = (pollInterval, sleep)
        polling = PollHandle(Task { [weak self] in
            while !Task.isCancelled {
                do { try await sleep(interval) } catch { return }
                guard !Task.isCancelled else { return }
                do {
                    let session = try await auth.quickConnectPoll(base: base, secret: secret)
                    guard !Task.isCancelled, let self else { return }
                    if let session {
                        // Keep the handle until the server is kept: dropping it cancels this very task.
                        await self.finish(session)
                        self.polling = nil
                        return
                    }
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    self.polling = nil
                    self.step = .credentials(serverName: serverName)
                    self.error = errorText(error)
                    return
                }
            }
        })
    }

    /// Back from the Quick Connect code to the password form; polling stops.
    func cancelQuickConnect() {
        polling?.cancel()
        polling = nil
        if case .quickConnect = step, let name = serverName { step = .credentials(serverName: name) }
    }

    /// Back to the address (another server).
    func changeServer() {
        cancelQuickConnect()
        base = nil
        error = nil
        step = .address
    }

    /// The dialog closes: nothing keeps asking the server.
    func stop() {
        polling?.cancel()
        polling = nil
    }

    var serverName: String? {
        if case .credentials(let name) = step { return name }
        return lastServerName
    }
    @ObservationIgnored private var lastServerName: String?

    private func finish(_ session: JellyfinSession) async {
        let descriptor = ServerDescriptor(
            id: ServerID(), kind: .jellyfin, name: session.serverName, remoteID: session.serverID, baseURL: session.baseURL,
            version: session.version, user: UserProfile(id: session.userID, name: session.userName, avatar: nil, isAdmin: session.isAdmin)
        )
        do {
            try await registry.register(descriptor, token: session.token)
            step = .done
            await onAdded()
        } catch {
            log.error("server not kept: \(String(describing: error), privacy: .public)")
            step = .failed(message: errorText(error))
        }
    }
}
