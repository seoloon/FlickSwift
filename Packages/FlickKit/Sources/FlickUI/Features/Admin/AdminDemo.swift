#if DEBUG
import Foundation
import FlickCore
import FlickCatalog

/// `-FlickDemoAdmin`: Server Management over a made-up administered server,
/// with no network (the tvOS UI tests). Nothing of the person's settings is read or written.
enum AdminDemo {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-FlickDemoAdmin") }

    static let server = ServerDescriptor(id: HomeDemo.server, kind: .jellyfin, name: "Seoflix", remoteID: "home",
                                         baseURL: URL(string: "https://example.invalid")!,
                                         user: UserProfile(id: "u", name: "Viewer", isAdmin: true))
    static let entries = [ServerEntry(server: server, connected: true)]
    static let libraries = LibraryDemo.libraries.first?.libraries ?? []

    /// An admin API answering from fixed values.
    struct Provider: AdminProvider {
        let kind = ProviderKind.jellyfin
        let descriptor = AdminDemo.server

        func serverInfo() async throws -> AdminServerInfo { AdminServerInfo(name: "Seoflix", version: "10.10.3", os: "Linux") }
        func sessions() async throws -> [AdminSession] {
            [AdminSession(id: "s1", user: "Amy", client: "Flick", device: "Apple TV", title: "Arrival")]
        }
        func users() async throws -> [AdminUser] {
            [AdminUser(id: "1", name: "Antoine", isAdmin: true, isDisabled: false), AdminUser(id: "2", name: "Louise", isAdmin: false, isDisabled: false)]
        }
        func tasks() async throws -> [AdminTask] {
            [AdminTask(id: "t1", name: "Scan Media Library", state: "Idle", lastResult: "Completed"),
             AdminTask(id: "t2", name: "Clean Cache", state: "Idle")]
        }
        func runTask(_ id: String) async throws {}
        func scanLibrary(_ library: ItemRef) async throws {}
        func logs() async throws -> [String] { ["log_20261128.log", "log_20261127.log"] }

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
}
#endif
