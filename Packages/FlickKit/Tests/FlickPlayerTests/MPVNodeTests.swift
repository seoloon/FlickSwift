import Testing
@testable import FlickPlayer

// Port of `DESK/crates/mpv/src/node.rs` tests. `roundtripThroughCRepresentation`
// arrives with Task 10, which converts to and from `mpv_node`.

@Suite struct MPVNodeTests {
    @Test func pathLookup() {
        let node = MPVNode.map(["video-params": .map(["gamma": .string("pq")])])
        #expect(node.path("video-params/gamma")?.asString == "pq")
        #expect(node.path("video-params/missing") == nil)
    }
}
