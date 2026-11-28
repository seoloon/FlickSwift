#if !os(tvOS)
import Foundation
import Testing
import FlickCore
import FlickStorage
@testable import FlickServer

// Port of the tests of DESK `app/src/offline.rs` (2), plus the playback of a
// download (D-C5-7): its own ids and artwork, direct play only, a `file://`.
@Suite struct LocalLibraryTests {
    static func episode(_ series: String, _ season: Int, _ n: Int) -> MediaItem {
        MediaItem(id: ItemRef(server: LocalLibrary.serverID, key: "x"), kind: .episode, title: "t",
                  episode: EpisodeInfo(seriesTitle: series, seasonNumber: season, episodeNumber: n))
    }

    static let profile = ClientProfile(name: "test", videoCodecs: [], audioCodecs: [], containers: [], subtitleFormats: [],
                                       maxWidth: 1920, maxHeight: 1080, maxAudioChannels: 2)

    @Test func downloadIDsCannotReachOtherFiles() throws {
        #expect(LocalLibrary.safeID("a1b2c3d4e5f6"))
        #expect(!LocalLibrary.safeID(""))
        #expect(!LocalLibrary.safeID("../secret"))
        #expect(!LocalLibrary.safeID("a/b"))
        #expect(!LocalLibrary.safeID("a.b"))
        #expect(!LocalLibrary.safeID(String(repeating: "a", count: 65)))
        // Nor through a picture.
        let h = try DownloadManagerTests.harness()
        let library = LocalLibrary(manager: h.manager, directory: h.dir)
        #expect(throws: FlickError.invalid(FlickCode.dlBadID.tag("This download id is not valid."))) {
            try library.imageURL(ImageRef(item: ItemRef(server: LocalLibrary.serverID, key: "../secret"), kind: .poster, tag: "poster"), size: .large)
        }
    }

    @Test func theLibraryListsMoviesThenSeriesInOrder() {
        let movie = MediaItem(id: ItemRef(server: LocalLibrary.serverID, key: "m"), kind: .movie, title: "Zulu")
        let items = [Self.episode("Show", 1, 10), Self.episode("Show", 2, 1), Self.episode("Show", 1, 2), movie].sorted(by: LocalLibrary.inOrder)
        #expect(items[0].id == movie.id, "movies come first")
        let order = items.dropFirst().map { [$0.episode?.seasonNumber ?? -1, $0.episode?.episodeNumber ?? -1] }
        #expect(order == [[1, 2], [1, 10], [2, 1]])
    }

    @Test func aLocalTitlePlaysItsFileDirectly() async throws {
        var done = DownloadItem(DownloadManagerTests.request, nowMs: 0)
        done.state = .done
        done.offset = 4
        done.size = 4
        done.finalName = "The Long Night.mkv"
        let h = try DownloadManagerTests.harness(preload: [done])
        let file = h.dir.appending(component: "The Long Night.mkv")
        try FileManager.default.createDirectory(at: LocalLibrary.metaDirectory(h.dir), withIntermediateDirectories: true)
        try Data([1, 2, 3, 4]).write(to: file)
        // The snapshot taken when it was queued, with what only its server could use.
        let server = ServerID()
        var media = MediaItem(id: ItemRef(server: server, key: "a1b2c3d4"), kind: .movie, title: "The Long Night", year: 2019,
                              credits: [Credit(person: ItemRef(server: server, key: "p"), name: "Ana", role: .actor)],
                              sources: [MediaSource(id: "src", container: "mkv")], alternates: [ItemRef(server: server, key: "other")])
        media.images.poster = ImageRef(item: media.id, kind: .poster, tag: "remote")
        try JSONEncoder().encode(media).write(to: LocalLibrary.snapshotURL(h.dir, id: done.id))
        try Data([9]).write(to: LocalLibrary.imageFile(h.dir, id: done.id, kind: .poster))
        let library = LocalLibrary(manager: h.manager, directory: h.dir)
        let ref = ItemRef(server: LocalLibrary.serverID, key: done.id)

        let item = try await library.item(ref)
        #expect(item.id == ref && item.credits.isEmpty && item.alternates.isEmpty)
        #expect(item.images.poster == ImageRef(item: ref, kind: .poster, tag: "poster"))
        #expect(item.images.backdrop == nil, "no picture kept, none shown")
        #expect(try library.imageURL(ImageRef(item: ref, kind: .poster, tag: "poster"), size: .large) == LocalLibrary.imageFile(h.dir, id: done.id, kind: .poster))
        #expect(try await library.libraries().map(\.name) == ["Downloads"])
        #expect(try await library.home().map(\.title) == ["Downloaded movies"])

        let info = try await library.playbackInfo(ref, profile: Self.profile)
        #expect(info.offers.map(\.source.id) == ["src"])
        #expect(info.offers.first?.policy == ServerPolicy(directPlayAllowed: true, directStreamAllowed: false, transcodeAllowed: false))
        let target = try await library.stream(StreamRequest(item: ref, sourceID: "src", delivery: .direct))
        #expect(target.url.isFileURL)
        #expect(target.url.standardizedFileURL == file.standardizedFileURL)
        #expect(target.tokenizedURL == target.url && target.headers.isEmpty)
        await #expect(throws: FlickError.unsupported(FlickCode.srvUnsupported.tag("Downloads cannot be marked as watched."))) {
            try await library.setPlayed(ref, true)
        }

        // The file deleted behind Flick's back: the title is gone, said so.
        try FileManager.default.removeItem(at: file)
        await #expect(throws: FlickError.notFound(FlickCode.dlGone.tag(LocalLibrary.gone))) {
            try await library.stream(StreamRequest(item: ref, sourceID: "src", delivery: .direct))
        }
        #expect(try await library.libraries().isEmpty)
    }
}
#endif
