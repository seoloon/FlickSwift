import Foundation
import FlickCore
import Synchronization

/// A configurable `MediaProvider` for tests of the layers above providers.
///
/// Every read answers from its configured value after `delay`, or throws
/// `error` when one is set. A read left unconfigured (`nil`) throws
/// `FlickError.unsupported`, like a server without the feature. Configure it
/// before or while sharing it with `configure { }`: the state is lock-guarded.
public final class FakeProvider: PlaybackProvider, Sendable {
    public let kind: ProviderKind
    public let descriptor: ServerDescriptor

    /// Everything a test can configure, behind one lock: tests change it
    /// while Catalog tasks read it.
    public struct Configuration: Sendable {
        public var delay: Duration
        public var error: FlickError?
        public var status: ServerStatus = .unauthorized
        public var homeRows: [HomeRow]?
        public var libraries: [Library]?
        public var search: [MediaItem]?
        public var similar: [MediaItem]?
        public var favorites: [MediaItem]?
        public var personItems: [MediaItem]?
        public var person: PersonInfo?
        public var genres: [String]?
        public var byGenre: [MediaItem]?
        public var item: MediaItem?
        public var children: [MediaItem]?
        /// Children by parent, ahead of `children` (a series' seasons, each season's episodes).
        public var childrenByParent: [ItemRef: [MediaItem]]?
        public var adjacent: Adjacent?
        /// Pages served by `items(_:)`, by the first requested kind.
        public var itemsByKind: [ItemKind: [MediaItem]]?
        /// False: `items(_:)` pages carry no total, like a server that does not count.
        public var itemsTotalKnown = true
        /// What `imageURL` answers (`nil`: unsupported) and the headers `authHeaders` returns.
        public var imageURL: URL?
        public var authHeaders: [String: String] = [:]
        /// What the `PlaybackProvider` reads answer; `prerolls` defaults to none.
        public var playbackInfo: PlaybackInfo?
        public var stream: StreamTarget?
        public var markers: [Marker]?
        public var prerolls: [ItemRef] = []
        /// Every `PlaybackReport` received, in order.
        public var reports: [PlaybackReport] = []
    }

    private let state: Mutex<Configuration>
    private let calls = CallLog()
    private let queries = Mutex<[ItemQuery]>([])

    /// Changes the configuration atomically, whatever is reading it.
    public func configure(_ change: (inout Configuration) -> Void) {
        state.withLock { change(&$0) }
    }

    private var snapshot: Configuration { state.withLock { $0 } }

    public var delay: Duration {
        get { snapshot.delay }
        set { configure { $0.delay = newValue } }
    }
    public var error: FlickError? {
        get { snapshot.error }
        set { configure { $0.error = newValue } }
    }
    public var statusResult: ServerStatus {
        get { snapshot.status }
        set { configure { $0.status = newValue } }
    }

    public init(
        descriptor: ServerDescriptor = FakeProvider.makeDescriptor(),
        delay: Duration = .zero,
        error: FlickError? = nil,
        homeRows: [HomeRow]? = nil,
        libraries: [Library]? = nil,
        search: [MediaItem]? = nil,
        similar: [MediaItem]? = nil,
        favorites: [MediaItem]? = nil,
        personItems: [MediaItem]? = nil,
        person: PersonInfo? = nil,
        genres: [String]? = nil,
        byGenre: [MediaItem]? = nil,
        item: MediaItem? = nil,
        children: [MediaItem]? = nil,
        adjacent: Adjacent? = nil,
        itemsByKind: [ItemKind: [MediaItem]]? = nil
    ) {
        self.kind = descriptor.kind
        self.descriptor = descriptor
        self.state = Mutex(Configuration(
            delay: delay, error: error, homeRows: homeRows, libraries: libraries, search: search,
            similar: similar, favorites: favorites, personItems: personItems, person: person, genres: genres,
            byGenre: byGenre, item: item, children: children, adjacent: adjacent, itemsByKind: itemsByKind
        ))
    }

    /// A fresh Jellyfin-looking descriptor with its own id.
    public static func makeDescriptor(name: String = "fake", kind: ProviderKind = .jellyfin) -> ServerDescriptor {
        ServerDescriptor(
            id: ServerID(),
            kind: kind,
            name: name,
            remoteID: name,
            baseURL: URL(string: "http://\(name).local/")!,
            user: UserProfile(id: "u", name: "Kid")
        )
    }

    /// How many times a method (`"item"`, `"home"`, …) was called.
    public func callCount(_ method: String) -> Int {
        calls.count(method)
    }

    private func answer<T>(_ method: String, _ pick: (Configuration) -> T?) async throws -> T {
        calls.record(method)
        let config = snapshot
        if config.delay > .zero { try await Task.sleep(for: config.delay) }
        if let error = config.error { throw error }
        guard let value = pick(config) else { throw FlickError.unsupported("test") }
        return value
    }

    public func status() async -> ServerStatus { snapshot.status }
    public func libraries() async throws -> [Library] { try await answer("libraries", \.libraries) }
    public func home() async throws -> [HomeRow] { try await answer("home", \.homeRows) }

    /// Every `items(_:)` query received, in order.
    public var itemQueries: [ItemQuery] { queries.withLock { $0 } }

    public func items(_ query: ItemQuery) async throws -> Page<MediaItem> {
        queries.withLock { $0.append(query) }
        let found = try await answer("items", \.itemsByKind)
        let all = query.kinds.first.flatMap { found[$0] } ?? []
        let start = min(max(query.start, 0), all.count)
        return Page(items: Array(all[start...].prefix(query.limit)), start: query.start, total: snapshot.itemsTotalKnown ? all.count : nil)
    }

    public func item(_ id: ItemRef) async throws -> MediaItem { try await answer("item", \.item) }
    public func children(_ id: ItemRef, kind: ItemKind) async throws -> [MediaItem] {
        try await answer("children") { $0.childrenByParent?[id] ?? $0.children }
    }
    public func search(_ term: String, limit: Int) async throws -> [MediaItem] { try await answer("search", \.search) }
    public func similar(_ id: ItemRef, limit: Int) async throws -> [MediaItem] { try await answer("similar", \.similar) }
    public func adjacentEpisodes(_ id: ItemRef) async throws -> Adjacent { try await answer("adjacent", \.adjacent) }
    public func setPlayed(_ id: ItemRef, _ played: Bool) async throws { _ = try await answer("setPlayed") { _ in () } }
    public func setFavorite(_ id: ItemRef, _ favorite: Bool) async throws { _ = try await answer("setFavorite") { _ in () } }
    public func favorites(limit: Int) async throws -> [MediaItem] { try await answer("favorites", \.favorites) }
    public func genres(_ kind: ItemKind) async throws -> [String] { try await answer("genres", \.genres) }
    public func byGenre(_ query: GenreQuery) async throws -> [MediaItem] { try await answer("byGenre", \.byGenre) }
    public func person(_ id: ItemRef) async throws -> PersonInfo { try await answer("person", \.person) }
    public func personItems(_ name: String, hint: ItemRef?) async throws -> [MediaItem] { try await answer("personItems", \.personItems) }

    public func imageURL(_ image: ImageRef, size: ImageSize) throws -> URL {
        guard let url = snapshot.imageURL else { throw FlickError.unsupported("test") }
        return url
    }

    public func authHeaders() -> [String: String] { snapshot.authHeaders }

    // MARK: PlaybackProvider

    /// Every `PlaybackReport` received, in order.
    public var reports: [PlaybackReport] { snapshot.reports }

    public func playbackInfo(_ id: ItemRef, profile: ClientProfile) async throws -> PlaybackInfo { try await answer("playbackInfo", \.playbackInfo) }
    public func stream(_ request: StreamRequest) async throws -> StreamTarget { try await answer("stream", \.stream) }
    public func markers(_ id: ItemRef) async throws -> [Marker] { try await answer("markers", \.markers) }
    public func prerolls(_ id: ItemRef) async throws -> [ItemRef] { try await answer("prerolls") { $0.prerolls } }

    /// Records the report (even when the provider is set to fail), then answers like a write.
    public func report(_ report: PlaybackReport) async throws {
        configure { $0.reports.append(report) }
        _ = try await answer("report") { _ in () }
    }
}

private final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]

    func record(_ method: String) {
        lock.lock(); defer { lock.unlock() }
        counts[method, default: 0] += 1
    }

    func count(_ method: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return counts[method, default: 0]
    }
}
