import Testing
import Foundation
import Synchronization
import FlickCore
import FlickCatalog
@testable import FlickUI

/// An admin API answering from fixed values; `usersError` makes one section refuse.
private final class FakeAdmin: AdminProvider, Sendable {
    let kind = ProviderKind.jellyfin
    let descriptor: ServerDescriptor
    let usersError: FlickError?
    let ran = Mutex<[String]>([])
    let scanned = Mutex<[ItemRef]>([])
    let infoCalls = Mutex(0)

    init(_ descriptor: ServerDescriptor, usersError: FlickError? = nil) {
        self.descriptor = descriptor
        self.usersError = usersError
    }

    func serverInfo() async throws -> AdminServerInfo {
        infoCalls.withLock { $0 += 1 }
        return AdminServerInfo(name: "Home", version: "10.9")
    }
    func sessions() async throws -> [AdminSession] { [] }
    func users() async throws -> [AdminUser] {
        if let usersError { throw usersError }
        return [AdminUser(id: "1", name: "Antoine", isAdmin: true, isDisabled: false)]
    }
    func tasks() async throws -> [AdminTask] { [AdminTask(id: "t1", name: "Scan", state: "Idle")] }
    func runTask(_ id: String) async throws { ran.withLock { $0.append(id) } }
    func scanLibrary(_ library: ItemRef) async throws { scanned.withLock { $0.append(library) } }
    func logs() async throws -> [String] { ["a.log"] }

    func status() async -> ServerStatus { .unauthorized }
    func libraries() async throws -> [Library] { [] }
    func home() async throws -> [HomeRow] { [] }
    func items(_ query: ItemQuery) async throws -> FlickCore.Page<MediaItem> { throw FlickError.unsupported("items") }
    func item(_ id: ItemRef) async throws -> MediaItem { throw FlickError.unsupported("item") }
    func children(_ id: ItemRef, kind: ItemKind) async throws -> [MediaItem] { [] }
    func search(_ term: String, limit: Int) async throws -> [MediaItem] { [] }
    func similar(_ id: ItemRef, limit: Int) async throws -> [MediaItem] { [] }
    func adjacentEpisodes(_ id: ItemRef) async throws -> Adjacent { Adjacent() }
    func setPlayed(_ id: ItemRef, _ played: Bool) async throws {}
    func setFavorite(_ id: ItemRef, _ favorite: Bool) async throws {}
    func imageURL(_ image: ImageRef, size: ImageSize) throws -> URL { throw FlickError.unsupported("images") }
    func authHeaders() -> [String: String] { [:] }
}

private func descriptor(admin: Bool = true) -> ServerDescriptor {
    ServerDescriptor(id: ServerID(), kind: .jellyfin, name: "Home", remoteID: "r", baseURL: URL(string: "http://jf.test/")!,
                     user: UserProfile(id: "u", name: "U", isAdmin: admin))
}

@MainActor @Suite struct AdminModelTests {
    @Test func aForbiddenSectionDoesNotHideTheOthers() async throws {
        let d = descriptor()
        let fake = FakeAdmin(d, usersError: .forbidden("no"))
        let model = AdminModel(admin: { _ in fake }, toast: { _ in })
        model.setServers([ServerEntry(server: d, connected: true)])
        await model.load()
        let o = try #require(model.overview)
        guard case .failure(.forbidden) = o.users else { Issue.record("users should be refused"); return }
        guard case .success(let info) = o.info, case .success(let tasks) = o.tasks, case .success(let logs) = o.logs else {
            Issue.record("the other sections should answer")
            return
        }
        #expect(info.name == "Home" && tasks.count == 1 && logs == ["a.log"])
    }

    @Test func onlyConnectedAdministratorsAreListed() {
        let admin = descriptor(), plain = descriptor(admin: false), off = descriptor()
        let model = AdminModel(admin: { _ in nil }, toast: { _ in })
        model.setServers([ServerEntry(server: plain, connected: true), ServerEntry(server: off, connected: false),
                          ServerEntry(server: admin, connected: true)])
        #expect(model.servers.map(\.id) == [admin.id])
        #expect(model.server == admin.id)
    }

    @Test func anAccountThatIsNotAnAdministratorSaysSo() async {
        let d = descriptor()
        let model = AdminModel(admin: { _ in nil }, toast: { _ in })
        model.setServers([ServerEntry(server: d, connected: true)])
        await model.load()
        #expect(model.overview == nil)
        #expect(model.failure?.contains("Your account is not an administrator of this server.") == true)
    }

    @Test func anActionToastsThenReadsAgainAfterOneAndAHalfSeconds() async {
        let d = descriptor()
        let fake = FakeAdmin(d)
        let toasts = Mutex<[String]>([])
        let slept = Mutex<[Duration]>([])
        let model = AdminModel(admin: { _ in fake }, toast: { m in toasts.withLock { $0.append(m) } },
                               sleep: { t in slept.withLock { $0.append(t) } })
        model.setServers([ServerEntry(server: d, connected: true)])
        await model.runTask(AdminTask(id: "t1", name: "Scan", state: "Idle"))
        #expect(fake.ran.withLock { $0 } == ["t1"])
        #expect(toasts.withLock { $0 } == ["Scan: started"])
        #expect(slept.withLock { $0 } == [.milliseconds(1500)])
        #expect(fake.infoCalls.withLock { $0 } == 1)
        let lib = Library(id: ItemRef(server: d.id, key: "lib"), name: "Movies", kind: .movies)
        await model.scan(lib)
        #expect(fake.scanned.withLock { $0 } == [lib.id])
        #expect(toasts.withLock { $0.last } == "Scan Movies: started")
    }

    @Test func aFailedActionSaysWhyAndDoesNotReread() async {
        let toasts = Mutex<[String]>([])
        let slept = Mutex(0)
        let model = AdminModel(admin: { _ in nil }, toast: { m in toasts.withLock { $0.append(m) } },
                               sleep: { _ in slept.withLock { $0 += 1 } })
        await model.run("Clean") { throw FlickError.forbidden("denied") }
        #expect(toasts.withLock { $0 }.first?.hasPrefix("Clean: ") == true)
        #expect(slept.withLock { $0 } == 0)
    }
}
