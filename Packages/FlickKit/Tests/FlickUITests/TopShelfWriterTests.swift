import Testing
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Synchronization
import FlickCore
import FlickShelf
@testable import FlickUI

// §3.7: the Top Shelf snapshot, over a temporary folder in place of the App Group.

private let server = ServerID()

private func episode(_ n: Int) -> MediaItem {
    let id = ItemRef(server: server, key: "/library/metadata/\(n)")
    var item = MediaItem(id: id, kind: .episode, title: "Episode \(n)")
    item.images = ImageSet(thumb: ImageRef(item: id, kind: .thumb, tag: "t\(n)"))
    item.episode = EpisodeInfo(seriesTitle: "Severance", seasonNumber: 2, episodeNumber: n)
    item.runtimeMs = 3_000_000
    item.user.positionMs = 1_500_000
    return item
}

private let rows = [
    HomeRow(kind: .continueWatching, title: "Continue Watching", items: (1...12).map(episode)),
    HomeRow(kind: .nextUp, title: "Next Up", items: [episode(20)]),
    HomeRow(kind: .popular, title: "Popular", items: [episode(30)]),
]

/// A small 4:3 PNG: the writer must crop and scale it to 1280 × 720.
private func png() -> Data {
    let context = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
    let out = NSMutableData()
    let destination = CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return out as Data
}

private func tempStore() -> ShelfStore {
    ShelfStore(container: FileManager.default.temporaryDirectory.appending(path: "FlickTopShelf-\(UUID().uuidString)"))
}

@MainActor @Suite struct TopShelfWriterTests {
    @Test func snapshotIsEmptyForAProtectedProfile() async throws {
        let store = tempStore()
        let picture = png()
        let writer = TopShelfWriter(store: store, art: { _ in picture })
        await writer.update(rows: rows, profileProtected: false, online: true)
        #expect(store.read() != .empty)

        await writer.update(rows: rows, profileProtected: true, online: true)
        #expect(store.read() == .empty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.imagesDirectory.path).isEmpty)

        // Offline, no rows, a profile change: empty too.
        await writer.update(rows: rows, profileProtected: false, online: true)
        await writer.update(rows: rows, profileProtected: false, online: false)
        #expect(store.read() == .empty)
        await writer.update(rows: rows, profileProtected: false, online: true)
        await writer.clear()
        #expect(store.read() == .empty)
    }

    @Test func anEmptyShelfThatCannotBeWrittenFailsClosed() async throws {
        let store = tempStore()
        let picture = png()
        let writer = TopShelfWriter(store: store, art: { _ in picture })
        await writer.update(rows: rows, profileProtected: false, online: true)
        // The images folder turned into a file: every write now throws.
        try FileManager.default.removeItem(at: store.imagesDirectory)
        try Data([0]).write(to: URL(fileURLWithPath: store.imagesDirectory.path, isDirectory: false))
        await writer.clear()
        #expect(!FileManager.default.fileExists(atPath: store.directory.path))
        #expect(store.read() == .empty)
    }

    @Test func snapshotHoldsTheResumeRowsAsFlickLinks() async throws {
        let store = tempStore()
        let picture = png()
        let writer = TopShelfWriter(store: store, art: { _ in picture })
        await writer.update(rows: rows, profileProtected: false, online: true)
        let snapshot = store.read()
        #expect(snapshot.sections.map(\.title) == ["Continue Watching", "Next Up"])
        #expect(snapshot.sections.map(\.items.count) == [10, 1])
        let first = try #require(snapshot.sections.first?.items.first)
        #expect(first.title == "Severance" && first.subtitle == "S2 E1 · Episode 1" && first.progress == 0.5)
        #expect(ShelfLink(url: first.open) == .item(server: server.uuid, key: "/library/metadata/1"))
        #expect(ShelfLink(url: first.play) == .play(server: server.uuid, key: "/library/metadata/1"))

        // What the extension reads holds no secret and no server address.
        let json = try String(contentsOf: store.directory.appending(path: "shelf.json"), encoding: .utf8)
        for secret in ["token", "X-Plex-Token", "api_key", "http"] {
            #expect(!json.localizedCaseInsensitiveContains(secret), "\(secret)")
        }

        let url = try #require(store.imageURL(first))
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 1280 && image.height == 720)
    }

    /// Home loads often: the same shelf fetches no picture again and writes nothing.
    @Test func anUnchangedShelfIsNotWrittenAgain() async throws {
        let store = tempStore()
        let picture = png()
        let fetched = Mutex(0)
        let writer = TopShelfWriter(store: store, art: { _ in
            fetched.withLock { $0 += 1 }
            return picture
        })
        await writer.update(rows: rows, profileProtected: false, online: true)
        let first = fetched.withLock { $0 }
        #expect(first > 0)
        // The same snapshot in other bytes: a write would put the compact form back.
        let file = store.directory.appending(path: "shelf.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        let marked = try encoder.encode(store.read())
        try marked.write(to: file)

        await writer.update(rows: rows, profileProtected: false, online: true)
        #expect(fetched.withLock { $0 } == first, "every picture is already there")
        #expect(try Data(contentsOf: file) == marked, "nothing written")

        await writer.clear()
        #expect(store.read() == .empty, "an empty shelf is always written")
    }
}
