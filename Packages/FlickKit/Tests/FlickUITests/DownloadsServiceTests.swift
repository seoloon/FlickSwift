#if !os(tvOS)
import Testing
import Foundation
import FlickCore
import FlickNet
import FlickStorage
import FlickCatalog
import FlickServer
import FlickTestSupport
@testable import FlickUI

// `DownloadsService`: the `downloads_*` commands and `Downloads::enqueue`,
// `remove` and `capture` of DESK `app/src/downloads.rs`, plus guide §3.5 (a
// 403 hides downloads for the account). The library is a `FakeProvider`;
// FlickDD's REST goes through `StubURLProtocol`; segments never come.

private let link = "flickserver://sync.example.com/?v=1&tls=1#k=bWFpbjpkZWZhdWx0OjAxMjM0NTY3ODlhYmNkZWYwMTIzNDU2Nzg5YWJjZGVmMDEyMzQ1Njc4OWFiY2RlZg"

/// No segment ever arrives: these tests stop at grants.
private final class NoSegments: SegmentTransport {
    func fetch(_ request: URLRequest, download id: String, offset: UInt64) async throws(DownloadFailure) -> SegmentResult {
        try? await Task.sleep(for: .seconds(3600))
        throw .network("cancelled")
    }

    func cancel(download id: String) {}
}

@MainActor private struct Rig {
    let service: DownloadsService
    let server: FlickServerService
    let provider: FakeProvider
    let cache: MetadataCache
    let directory: URL

    /// `flickdd`: what the Flick Server answers (its `/health` and `/ready` are fine). Without
    /// `linked`, no invitation link is saved.
    init(linked: Bool = true, flickdd: @escaping @Sendable (URLRequest) throws -> (Int, Data) = { _ in throw StubNoAnswer() }) async throws {
        let root = FileManager.default.temporaryDirectory.appending(component: "flick-downloads-\(UUID().uuidString)")
        let paths = Paths(root: root)
        let cache = try MetadataCache(path: nil)
        let catalog = Catalog(cache: cache, ttlSecs: 3600)
        let provider = FakeProvider()
        await catalog.add(provider)
        provider.configure { $0.imageURL = URL(string: "http://fake.local/img") }
        let images = ImageLoader(cache: try ImageCache(directory: root.appending(component: "images"), maxBytes: 1 << 24), catalog: catalog,
                                 http: HTTPClient.stubbed { _ in (200, [:], Data([7, 7])) })
        let secrets = MemoryBackend()
        if linked { try Secrets.store(link, key: ServerLink.entry, in: secrets) }
        let http = HTTPClient.stubbed { request in
            let json = ["Content-Type": "application/json"]
            switch request.url?.path ?? "" {
            case "/health": return (200, json, Data(#"{"status":"ok"}"#.utf8))
            case "/ready": return (200, json, Data("{}".utf8))
            default:
                let (status, body) = try flickdd(request)
                return (status, json, body)
            }
        }
        let server = FlickServerService(link: ServerLink(secrets: secrets), http: { http },
                                        identity: { FlickServer.Identity(userID: "device-1", displayName: "Ana") }, enabled: { true })
        let directory = try #require(paths.downloads)
        service = DownloadsService(directory: directory, store: try Store(paths: paths), catalog: catalog, images: images,
                                   server: server, http: { http }, transport: NoSegments())
        self.server = server
        self.provider = provider
        self.cache = cache
        self.directory = directory
    }
}

/// Polls `condition` in real time (up to 10 s). A timeout fails the test.
@MainActor private func eventually(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async {
    let end = ContinuousClock.now + .seconds(10)
    while !condition(), ContinuousClock.now < end {
        try? await Task.sleep(for: .milliseconds(5))
    }
    if !condition() { Issue.record("timed out waiting for a condition", sourceLocation: sourceLocation) }
}

private func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
}

@MainActor @Suite struct DownloadsServiceTests {
    @Test func aSeriesQueuesEveryEpisodeUpTo400() async throws {
        let rig = try await Rig()
        let server = rig.provider.descriptor.id
        func ref(_ key: String) -> ItemRef { ItemRef(server: server, key: key) }
        let series = MediaItem(id: ref("show"), kind: .series, title: "Show")
        var children: [ItemRef: [MediaItem]] = [series.id: []]
        for s in 1...3 {
            let season = MediaItem(id: ref("s\(s)"), kind: .season, title: "Season \(s)")
            children[series.id]?.append(season)
            children[season.id] = (1...150).map { (n: Int) -> MediaItem in
                MediaItem(id: ref("e\(s)-\(n)"), kind: .episode, title: "Ep \(n)",
                          episode: EpisodeInfo(seriesTitle: "Show", seasonNumber: s, episodeNumber: n))
            }
        }
        // Not a movie nor an episode: left out.
        children[ref("s1")]?.insert(MediaItem(id: ref("extra"), kind: .video, title: "Extra"), at: 0)
        rig.provider.configure {
            $0.item = series
            $0.childrenByParent = children
        }

        let queued = try await rig.service.enqueue(series.id)
        #expect(queued.count == 400, "450 episodes, 400 at most")
        #expect(queued.first?.title == "Show")
        #expect(queued.first?.subtitle == "S01E01 · Ep 1")
        #expect(queued.first?.itemRef == ref("e1-1").description)
        #expect(queued.first?.itemID == "e1-1")
        #expect(queued.first?.kind == .episode && queued.first?.backend == .jellyfin)
        #expect(queued.last?.subtitle == "S03E100 · Ep 100")
        #expect(!queued.contains { $0.itemID == "extra" })

        // A movie keeps its title, with its year.
        let movie = MediaItem(id: ref("m"), kind: .movie, title: "The Long Night", year: 2019)
        rig.provider.configure { $0.item = movie }
        let one = try await rig.service.enqueue(movie.id)
        #expect(one.map(\.title) == ["The Long Night"] && one.first?.subtitle == "2019" && one.first?.kind == .movie)
    }

    @Test func enqueueRefusesWhatCannotBeDownloaded() async throws {
        let rig = try await Rig()
        let server = rig.provider.descriptor.id
        rig.provider.configure {
            $0.item = MediaItem(id: ItemRef(server: server, key: "c"), kind: .collection, title: "Box")
            $0.childrenByParent = [:]
            $0.children = []
        }
        await #expect(throws: FlickError.invalid(FlickCode.dlKind.tag("Only movies and episodes can be downloaded."))) {
            try await rig.service.enqueue(ItemRef(server: server, key: "c"))
        }
        rig.provider.configure { $0.item = MediaItem(id: ItemRef(server: server, key: "s"), kind: .season, title: "Empty") }
        await #expect(throws: FlickError.invalid(FlickCode.dlNothing.tag("There is nothing to download here."))) {
            try await rig.service.enqueue(ItemRef(server: server, key: "s"))
        }

        let unlinked = try await Rig(linked: false)
        #expect(!unlinked.service.configured)
        await #expect(throws: FlickError.invalid(FlickCode.dlNotConfigured.tag("Downloads need a Flick Server invitation link: add one in Settings › Flick Server."))) {
            try await unlinked.service.enqueue(ItemRef(server: server, key: "c"))
        }
    }

    @Test func aForbiddenAccountHidesDownloads() async throws {
        let rig = try await Rig { _ in (403, Data(#"{"error":{"code":"FORBIDDEN","message":"no"}}"#.utf8)) }
        let movie = MediaItem(id: ItemRef(server: rig.provider.descriptor.id, key: "m"), kind: .movie, title: "The Long Night")
        rig.provider.configure { $0.item = movie }
        #expect(rig.service.configured && !rig.service.forbidden)

        let queued = try await rig.service.enqueue(movie.id)
        let id = try #require(queued.first?.id)
        await eventually { rig.service.items[id]?.state == .failed }
        #expect(rig.service.items[id]?.error == "This account is not allowed to download. (FLK-DL-007)")
        #expect(rig.service.forbidden, "the Download buttons hide")
        #expect(rig.service.download(of: movie.id) == nil, "a failed download does not count")

        // Until the next link.
        let next = link.replacingOccurrences(of: "sync.example.com", with: "other.example.com")
        let added = try await rig.server.add(link: next)
        #expect(added.saved)
        #expect(!rig.service.forbidden)
    }

    @Test func removingForgetsTheDetailsAndArtwork() async throws {
        let rig = try await Rig()
        var movie = MediaItem(id: ItemRef(server: rig.provider.descriptor.id, key: "m"), kind: .movie, title: "The Long Night")
        movie.images.poster = ImageRef(item: movie.id, kind: .poster, tag: "p")
        movie.images.backdrop = ImageRef(item: movie.id, kind: .backdrop, tag: "b")
        rig.provider.configure { $0.item = movie }

        let id = try #require(try await rig.service.enqueue(movie.id).first?.id)
        let snapshot = LocalLibrary.snapshotURL(rig.directory, id: id)
        let poster = LocalLibrary.imageFile(rig.directory, id: id, kind: .poster)
        let backdrop = LocalLibrary.imageFile(rig.directory, id: id, kind: .backdrop)
        await eventually { exists(snapshot) && exists(poster) && exists(backdrop) }
        #expect(try Data(contentsOf: poster) == Data([7, 7]))
        #expect(!exists(LocalLibrary.imageFile(rig.directory, id: id, kind: .logo)), "no logo, none kept")
        await eventually { rig.service.download(of: movie.id)?.id == id }
        // What the catalogue read of the local title.
        let key = "\(LocalLibrary.serverID):item:\(id)"
        try await rig.cache.put(server: LocalLibrary.serverID.description, key: key, value: movie, ttlSecs: 3600)

        await rig.service.remove(id)
        #expect(!exists(snapshot) && !exists(poster) && !exists(backdrop))
        let cached: Cached<MediaItem>? = try await rig.cache.get(key)
        #expect(cached == nil, "the local item is read again")
        await eventually { rig.service.items[id] == nil }
        #expect(rig.service.download(of: movie.id) == nil)
    }
}
#endif
