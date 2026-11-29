import Testing
import Foundation
@testable import FlickShelf

// §3.7: the snapshot the app writes for the Top Shelf extension.

private func item(_ n: Int, image: String? = nil) -> ShelfSnapshot.Item {
    let server = UUID()
    return ShelfSnapshot.Item(id: "\(server.uuidString.lowercased()):\(n)", title: "Title \(n)", subtitle: "S1 E\(n)",
                              image: image ?? "\(n).jpg", progress: 0.4,
                              open: ShelfLink.item(server: server, key: "\(n)").url, play: ShelfLink.play(server: server, key: "\(n)").url)
}

private func tempStore() -> ShelfStore {
    ShelfStore(container: FileManager.default.temporaryDirectory.appending(path: "FlickShelf-\(UUID().uuidString)"))
}

@Suite struct ShelfSnapshotTests {
    @Test func keepsAtMostTenItemsPerSection() {
        let snapshot = ShelfSnapshot.make(sections: [
            .init(title: "Continue Watching", items: (0..<14).map { item($0) }),
            .init(title: "Next Up", items: (0..<3).map { item($0) }),
            .init(title: "Empty", items: []),
        ])
        #expect(snapshot.sections.map(\.items.count) == [10, 3])
        #expect(snapshot.sections[0].items.first?.title == "Title 0")
    }

    @Test func snapshotHoldsNoSecret() throws {
        let snapshot = ShelfSnapshot.make(sections: [.init(title: "Next Up", items: (0..<3).map { item($0) })])
        let json = try #require(String(data: JSONEncoder().encode(snapshot), encoding: .utf8))
        for secret in ["token", "X-Plex-Token", "api_key", "http"] {
            #expect(!json.localizedCaseInsensitiveContains(secret), "\(secret)")
        }
    }

    @Test func storeRemovesOrphanImages() throws {
        let store = tempStore()
        try store.write(ShelfSnapshot.make(sections: [.init(title: "A", items: [item(1), item(2)])]),
                        images: ["1.jpg": Data([1]), "2.jpg": Data([2])])
        let next = ShelfSnapshot.make(sections: [.init(title: "A", items: [item(2), item(3)])])
        try store.write(next, images: ["2.jpg": Data([2]), "3.jpg": Data([3]), "../escape.jpg": Data([9])])
        let left = try FileManager.default.contentsOfDirectory(atPath: store.imagesDirectory.path).sorted()
        #expect(left == ["2.jpg", "3.jpg"])
        #expect(store.read() == next)
        #expect(store.imageURL(item(1, image: "../shelf.json")) == nil)

        try store.write(.empty, images: [:])
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.imagesDirectory.path).isEmpty)
        #expect(store.read() == .empty)
    }

    @Test func readingAMissingFileGivesEmpty() {
        #expect(tempStore().read() == .empty)
    }
}
