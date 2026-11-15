import Libmpv
import Testing
@testable import FlickPlayer

// Port of `DESK/crates/mpv/src/node.rs` test `roundtrip_through_c_representation`:
// `MPVNode` → C `mpv_node` tree → `MPVNode`.

@Suite struct MPVNodeCTests {
    @Test func roundtripThroughCRepresentation() {
        let node = MPVNode.map([
            "a": .int64(3),
            "b": .array([.string("x"), .flag(true), .double(1.5)]),
        ])
        let back = node.withCNode { MPVNode($0.pointee) }
        #expect(back == node)
    }

    /// Every case, nested, plus the empty containers and a non-ASCII string.
    @Test func roundtripKeepsEveryCase() {
        let node = MPVNode.array([
            .none,
            .string(""),
            .string("Sous-titres français"),
            .flag(false),
            .int64(-42),
            .double(-0.25),
            .array([]),
            .map([:]),
            .map(["nested": .map(["deeper": .array([.int64(1), .map(["k": .string("v")])])])]),
        ])
        #expect(node.withCNode { MPVNode($0.pointee) } == node)
    }
}
