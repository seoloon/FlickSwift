import Testing
import Foundation
@testable import FlickShelf

// §3.7: `flick://item` and `flick://play`, the Top Shelf's links.

@Suite struct ShelfLinkTests {
    private let server = UUID()

    @Test func itemAndPlayRoundTrip() {
        for link in [ShelfLink.item(server: server, key: "abc123"), .play(server: server, key: "abc123")] {
            #expect(ShelfLink(url: link.url) == link)
        }
        #expect(ShelfLink.item(server: server, key: "k").url.absoluteString == "flick://item?server=\(server.uuidString.lowercased())&key=k")
        #expect(ShelfLink.play(server: server, key: "k").url.absoluteString.hasPrefix("flick://play?"))
    }

    @Test func aKeyWithReservedCharactersSurvives() {
        for key in ["/library/metadata/42", "a?b=c", "x&key=y", "1+2 %20é"] {
            let link = ShelfLink.play(server: server, key: key)
            #expect(ShelfLink(url: link.url) == link, "\(key)")
        }
    }

    @Test func rejectsOtherSchemes() {
        #expect(ShelfLink(url: URL(string: "https://item?server=\(server.uuidString)&key=k")!) == nil)
        #expect(ShelfLink(url: URL(string: "flickserver://item?server=\(server.uuidString)&key=k")!) == nil)
        #expect(ShelfLink(url: URL(string: "flick://delete?server=\(server.uuidString)&key=k")!) == nil)
    }

    @Test func rejectsAMissingKey() {
        #expect(ShelfLink(url: URL(string: "flick://item?server=\(server.uuidString)")!) == nil)
        #expect(ShelfLink(url: URL(string: "flick://item?server=\(server.uuidString)&key=")!) == nil)
    }

    @Test func rejectsABadServerID() {
        #expect(ShelfLink(url: URL(string: "flick://item?server=nope&key=k")!) == nil)
        #expect(ShelfLink(url: URL(string: "flick://item?key=k")!) == nil)
    }
}
