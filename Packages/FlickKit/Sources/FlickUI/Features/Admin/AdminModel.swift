import Foundation
import Observation
import FlickCore
import FlickCatalog
import FlickNet

/// What the server answered, one section at a time: a refusal on one (users,
/// say) does not hide the others. Port of `AdminOverview` (`commands/admin.rs`).
struct AdminOverview {
    var info: Result<AdminServerInfo, FlickError>
    var sessions: Result<[AdminSession], FlickError>
    var tasks: Result<[AdminTask], FlickError>
    var users: Result<[AdminUser], FlickError>
    var logs: Result<[String], FlickError>
}

/// Server management: the administered servers, the one picked, what it
/// answered and the actions on it. Port of the state of `Admin.tsx`.
@MainActor @Observable
final class AdminModel {
    /// Read again this long after an action (`setTimeout(..., 1500)`).
    nonisolated static let rereadDelay = Duration.milliseconds(1500)

    /// The connected servers whose account is an administrator.
    private(set) var servers: [ServerDescriptor] = []
    private(set) var picked: ServerID?
    private(set) var overview: AdminOverview?
    /// The whole overview failed (not an administrator, server not connected).
    private(set) var failure: String?

    @ObservationIgnored private let admin: (ServerID) async -> (any AdminProvider)?
    @ObservationIgnored private let toast: (String) -> Void
    @ObservationIgnored private let sleep: (Duration) async -> Void

    init(admin: @escaping (ServerID) async -> (any AdminProvider)?, toast: @escaping (String) -> Void,
         sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.admin = admin
        self.toast = toast
        self.sleep = sleep
    }

    /// The server shown: the one picked, else the first administered.
    var server: ServerID? { picked.flatMap { id in servers.contains { $0.id == id } ? id : nil } ?? servers.first?.id }

    func setServers(_ entries: [ServerEntry]) {
        servers = entries.filter { $0.connected && $0.server.user.isAdmin }.map(\.server)
    }

    func pick(_ id: ServerID) {
        guard id != server else { return }
        picked = id
        overview = nil
        failure = nil
    }

    func load() async {
        guard let target = server else { return }
        guard let admin = await admin(target) else {
            failure = errorText(FlickError.forbidden(FlickCode.authNotAdmin.tag("Your account is not an administrator of this server.")))
            return
        }
        async let info = Self.result { try await admin.serverInfo() }
        async let sessions = Self.result { try await admin.sessions() }
        async let tasks = Self.result { try await admin.tasks() }
        async let users = Self.result { try await admin.users() }
        async let logs = Self.result { try await admin.logs() }
        let loaded = await AdminOverview(info: info, sessions: sessions, tasks: tasks, users: users, logs: logs)
        // Another server was picked meanwhile.
        guard !Task.isCancelled, server == target else { return }
        failure = nil
        overview = loaded
    }

    /// Runs an action and says so; the server's answer is read again 1.5 s later.
    func run(_ label: String, _ action: () async throws -> Void) async {
        do {
            try await action()
            toast(L("\(label): started"))
            await sleep(Self.rereadDelay)
            await load()
        } catch {
            toast("\(label): \(errorText(error))")
        }
    }

    func scan(_ library: Library) async {
        guard let s = server, let admin = await admin(s) else { return }
        await run(L("Scan \(library.name)")) { try await admin.scanLibrary(library.id) }
    }

    func runTask(_ task: AdminTask) async {
        guard let s = server, let admin = await admin(s) else { return }
        await run(task.name) { try await admin.runTask(task.id) }
    }

    private static func result<T: Sendable>(_ body: @Sendable () async throws -> T) async -> Result<T, FlickError> {
        do { return .success(try await body()) } catch { return .failure(error as? FlickError ?? HTTPClient.map(error)) }
    }
}
