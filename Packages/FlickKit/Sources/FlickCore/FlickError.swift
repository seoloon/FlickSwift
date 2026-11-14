import Foundation

/// Errors crossing module boundaries, reported as `{ kind, code, message }`.
///
/// The text of a case is written for the person who reads it. A site that
/// knows exactly what went wrong attaches a code with `Code.tag`
/// (`.network(FlickCode.netTimeout.tag("…"))`); the tag travels inside the
/// text, so `switch`es on the cases keep working. Without one the case's
/// fallback code applies (see `FlickCode.fallback`).
public enum FlickError: Error, Hashable, Sendable {
    case network(String)
    case unauthorized
    case forbidden(String)
    case notFound(String)
    case unsupported(String)
    case `protocol`(String)
    case invalid(String)
    case storage(String)
    case playback(String)
    case wrongPin
    case pinLocked(Int)
    case other(String)

    public var kind: String {
        switch self {
        case .network: "network"
        case .unauthorized: "unauthorized"
        case .forbidden: "forbidden"
        case .notFound: "notFound"
        case .unsupported: "unsupported"
        case .protocol: "protocol"
        case .invalid: "invalid"
        case .storage: "storage"
        case .playback: "playback"
        case .wrongPin: "wrongPin"
        case .pinLocked: "pinLocked"
        case .other: "other"
        }
    }

    /// What the person reads.
    public var message: String {
        switch self {
        case .network(let m): Self.plain("Network problem", m)
        case .unauthorized: "The server did not accept the saved credentials."
        case .forbidden(let m): Self.plain("The server does not allow this", m)
        case .notFound(let m): Self.plain("Not found", m)
        case .unsupported(let m): Self.unsupported(m)
        case .protocol(let m): Self.plain("Unexpected answer from the server", m)
        case .invalid(let m): Self.plain("Invalid input", m)
        case .storage(let m): Self.plain("Could not read or write a file", m)
        case .playback(let m): Self.plain("Playback problem", m)
        case .wrongPin: "Wrong PIN."
        case .pinLocked(let seconds): "Too many attempts. Try again in \(seconds) s."
        case .other(let m): Self.plain("Something went wrong", m)
        }
    }

    /// The code shown with the message: the one the site attached, else its kind's.
    public var code: String {
        if let text, let id = FlickCode.splitTag(text).code, let tagged = FlickCode.all.first(where: { $0.id == id }) {
            return tagged.id
        }
        return FlickCode.fallback(kind).id
    }

    /// The same error with `code` attached, unless it already has one.
    public func withCode(_ code: Code) -> FlickError {
        func tag(_ m: String) -> String {
            FlickCode.splitTag(m).code != nil ? m : code.tag(m)
        }
        switch self {
        case .network(let m): return .network(tag(m))
        case .forbidden(let m): return .forbidden(tag(m))
        case .notFound(let m): return .notFound(tag(m))
        case .unsupported(let m): return .unsupported(tag(m))
        case .protocol(let m): return .protocol(tag(m))
        case .invalid(let m): return .invalid(tag(m))
        case .storage(let m): return .storage(tag(m))
        case .playback(let m): return .playback(tag(m))
        case .other(let m): return .other(tag(m))
        case .unauthorized, .wrongPin, .pinLocked: return self
        }
    }

    private var text: String? {
        switch self {
        case .network(let m), .forbidden(let m), .notFound(let m), .unsupported(let m), .protocol(let m),
             .invalid(let m), .storage(let m), .playback(let m), .other(let m):
            m
        case .unauthorized, .wrongPin, .pinLocked:
            nil
        }
    }

    /// The text of a tagged message as is; an untagged (technical) one under `lead`.
    private static func plain(_ lead: String, _ text: String) -> String {
        let (code, message) = FlickCode.splitTag(text)
        if code != nil { return message }
        if message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "\(lead)." }
        return "\(lead): \(message)"
    }

    private static func unsupported(_ text: String) -> String {
        let (code, message) = FlickCode.splitTag(text)
        return code != nil ? message : "This server does not support \(message)."
    }
}

extension FlickError: LocalizedError {
    public var errorDescription: String? { message }
}

extension FlickError: CustomStringConvertible {
    public var description: String { message }
}

extension Result where Failure == FlickError {
    /// Attaches a code to an error that was built without one.
    public func coded(_ code: Code) -> Result<Success, FlickError> {
        mapError { $0.withCode(code) }
    }
}
