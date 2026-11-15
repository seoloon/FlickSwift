/// An mpv value, owned by Swift. Port of `DESK/crates/mpv/src/node.rs`
/// (`Node`), without byte arrays, which Flick never reads nor sends.
/// Conversion to and from the C `mpv_node` lives with the engine (Task 10);
/// this type stays pure so options and parsers are testable without libmpv.
public enum MPVNode: Hashable, Sendable {
    case none
    case string(String)
    case flag(Bool)
    case int64(Int64)
    case double(Double)
    case array([MPVNode])
    /// mpv's key order is irrelevant: no property relies on map ordering.
    case map([String: MPVNode])

    /// The value under `key` of a map, `nil` otherwise.
    public subscript(key: String) -> MPVNode? {
        if case .map(let m) = self { m[key] } else { nil }
    }

    /// Follows a `/`-separated path through nested maps, e.g. `"video-params/gamma"`.
    public func path(_ path: String) -> MPVNode? {
        var node: MPVNode? = self
        for key in path.split(separator: "/", omittingEmptySubsequences: false) {
            node = node?[String(key)]
        }
        return node
    }

    public var asString: String? {
        if case .string(let s) = self { s } else { nil }
    }

    /// An integer, also from a whole `double` (mpv reports some counts as doubles).
    public var asInt: Int? {
        switch self {
        case .int64(let v): Int(exactly: v)
        case .double(let v): Int(exactly: v)
        default: nil
        }
    }

    public var asDouble: Double? {
        switch self {
        case .double(let v): v
        case .int64(let v): Double(v)
        default: nil
        }
    }

    public var asBool: Bool? {
        if case .flag(let b) = self { b } else { nil }
    }

    public var asArray: [MPVNode]? {
        if case .array(let a) = self { a } else { nil }
    }
}
