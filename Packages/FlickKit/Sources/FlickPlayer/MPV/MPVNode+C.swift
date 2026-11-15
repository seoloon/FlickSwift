import Foundation
import Libmpv

// Conversion between `MPVNode` and libmpv's C `mpv_node`. Port of `Node::from_raw`
// and `OwnedCNode` in `DESK/crates/mpv/src/node.rs`. Byte arrays are neither
// read (they become `.none`) nor sent.

extension MPVNode {
    /// Deep copy of a C node filled by libmpv (the caller frees the original).
    init(_ node: mpv_node) {
        switch node.format {
        case MPV_FORMAT_STRING:
            self = .string(node.u.string.map { String(cString: $0) } ?? "")
        case MPV_FORMAT_FLAG:
            self = .flag(node.u.flag != 0)
        case MPV_FORMAT_INT64:
            self = .int64(node.u.int64)
        case MPV_FORMAT_DOUBLE:
            self = .double(node.u.double_)
        case MPV_FORMAT_NODE_ARRAY:
            guard let list = node.u.list?.pointee, list.num > 0, let values = list.values else {
                self = .array([])
                return
            }
            self = .array((0..<Int(list.num)).map { MPVNode(values[$0]) })
        case MPV_FORMAT_NODE_MAP:
            guard let list = node.u.list?.pointee, list.num > 0, let values = list.values, let keys = list.keys else {
                self = .map([:])
                return
            }
            var map: [String: MPVNode] = [:]
            for i in 0..<Int(list.num) {
                guard let key = keys[i] else { continue }
                map[String(cString: key)] = MPVNode(values[i])
            }
            self = .map(map)
        default:
            self = .none
        }
    }

    /// Runs `body` with a C copy of this node. The tree (strings, lists, keys)
    /// lives only for the duration of the call: libmpv copies what it keeps.
    func withCNode<R, E: Error>(_ body: (UnsafeMutablePointer<mpv_node>) throws(E) -> R) throws(E) -> R {
        let arena = CNodeArena()
        defer { arena.free() }
        let root = arena.node()
        root.pointee = arena.build(self)
        return try body(root)
    }
}

/// Owns every allocation of one C node tree; `free()` releases them all.
private final class CNodeArena {
    private var strings: [UnsafeMutablePointer<CChar>] = []
    private var nodes: [UnsafeMutablePointer<mpv_node>] = []
    private var keys: [UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>] = []
    private var lists: [UnsafeMutablePointer<mpv_node_list>] = []

    func node(count: Int = 1) -> UnsafeMutablePointer<mpv_node> {
        let p = UnsafeMutablePointer<mpv_node>.allocate(capacity: max(count, 1))
        p.initialize(repeating: mpv_node(), count: max(count, 1))
        nodes.append(p)
        return p
    }

    private func string(_ s: String) -> UnsafeMutablePointer<CChar> {
        let p = strdup(s)!
        strings.append(p)
        return p
    }

    private func list(count: Int) -> UnsafeMutablePointer<mpv_node_list> {
        let p = UnsafeMutablePointer<mpv_node_list>.allocate(capacity: 1)
        p.initialize(to: mpv_node_list())
        p.pointee.num = Int32(count)
        lists.append(p)
        return p
    }

    func build(_ node: MPVNode) -> mpv_node {
        var out = mpv_node()
        switch node {
        case .none:
            out.format = MPV_FORMAT_NONE
        case .string(let s):
            out.format = MPV_FORMAT_STRING
            out.u.string = string(s)
        case .flag(let b):
            out.format = MPV_FORMAT_FLAG
            out.u.flag = b ? 1 : 0
        case .int64(let v):
            out.format = MPV_FORMAT_INT64
            out.u.int64 = v
        case .double(let v):
            out.format = MPV_FORMAT_DOUBLE
            out.u.double_ = v
        case .array(let items):
            let values = self.node(count: items.count)
            for (i, item) in items.enumerated() { values[i] = build(item) }
            let l = list(count: items.count)
            l.pointee.values = values
            out.format = MPV_FORMAT_NODE_ARRAY
            out.u.list = l
        case .map(let map):
            let values = self.node(count: map.count)
            let names = UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>.allocate(capacity: max(map.count, 1))
            names.initialize(repeating: nil, count: max(map.count, 1))
            keys.append(names)
            for (i, (key, value)) in map.enumerated() {
                names[i] = string(key)
                values[i] = build(value)
            }
            let l = list(count: map.count)
            l.pointee.values = values
            l.pointee.keys = names
            out.format = MPV_FORMAT_NODE_MAP
            out.u.list = l
        }
        return out
    }

    func free() {
        for p in strings { Foundation.free(p) }
        for p in nodes { p.deallocate() }
        for p in keys { p.deallocate() }
        for p in lists { p.deallocate() }
        strings = []
        nodes = []
        keys = []
        lists = []
    }
}
