import Testing
@testable import FlickPlayer

// Port of `DESK/crates/mpv/src/node.rs` tests (pure part);
// `roundtripThroughCRepresentation` is in `MPVNodeCTests`.

@Suite struct MPVNodeTests {
    @Test func pathLookup() {
        let node = MPVNode.map(["video-params": .map(["gamma": .string("pq")])])
        #expect(node.path("video-params/gamma")?.asString == "pq")
        #expect(node.path("video-params/missing") == nil)
    }
}
