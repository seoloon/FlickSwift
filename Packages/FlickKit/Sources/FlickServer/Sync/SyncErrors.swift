import FlickCore

// Errors of FlickSync and the messages a person reads for them. Port of
// `DESK/crates/flicksync/src/errors.rs` and `sync_code` (DESK/app/src/flicksync.rs).
// Raw protocol errors are never shown: the UI gets a `UserMessage`.

public enum SyncError: Error, Equatable, Sendable {
    case `protocol`(String)
    case incompatibleVersion
    case network(String)
    case unauthenticated
    case notConfigured
    case noRoom
    case server(code: String)

    public var userMessage: UserMessage {
        switch self {
        case .incompatibleVersion: .incompatibleVersion
        case .unauthenticated: .sessionExpired
        case .network: .unavailable
        case .notConfigured: .notConfigured
        case let .server(code): UserMessage.forServerCode(code)
        case .protocol, .noRoom: .generic
        }
    }
}

/// What the watch room can tell a person, with its documented code.
public enum UserMessage: String, CaseIterable, Sendable {
    case onlyHostCanChooseMedia = "only_host_can_choose_media"
    case controlDenied = "control_denied"
    case roomNotFound = "room_not_found"
    case roomFull = "room_full"
    case roomClosed = "room_closed"
    case invalidMedia = "invalid_media"
    case sessionExpired = "session_expired"
    case slowDown = "slow_down"
    case chatDisabled = "chat_disabled"
    case incompatibleVersion = "incompatible_version"
    case unavailable
    case mediaUnavailable = "media_unavailable"
    case notConfigured = "not_configured"
    case generic

    /// The desktop's English text, word for word.
    public var text: String {
        switch self {
        case .onlyHostCanChooseMedia: "Only the host can choose what the room watches."
        case .controlDenied: "Only the host can control playback in this room."
        case .roomNotFound: "This room doesn't exist anymore."
        case .roomFull: "This room is full."
        case .roomClosed: "The room was closed."
        case .invalidMedia: "The host picked something Flick can't share."
        case .sessionExpired: "Your session expired. Please try again."
        case .slowDown: "You're doing that too fast."
        case .chatDisabled: "Chat is turned off in this room."
        case .incompatibleVersion: "Your Flick version is not compatible with this FlickSync server."
        case .unavailable: "Watch together isn't reachable right now."
        case .mediaUnavailable: "This item isn't available on your connected server."
        case .notConfigured: "Watch together isn't set up."
        case .generic: "Something went wrong with the watch room."
        }
    }

    public var code: Code {
        switch self {
        case .onlyHostCanChooseMedia: FlickCode.syncOnlyHostMedia
        case .controlDenied: FlickCode.syncControlDenied
        case .roomNotFound: FlickCode.syncRoomNotFound
        case .roomFull: FlickCode.syncRoomFull
        case .roomClosed: FlickCode.syncRoomClosed
        case .invalidMedia: FlickCode.syncInvalidMedia
        case .sessionExpired: FlickCode.syncSession
        case .slowDown: FlickCode.syncSlowDown
        case .chatDisabled: FlickCode.syncChatOff
        case .incompatibleVersion: FlickCode.syncVersion
        case .unavailable: FlickCode.syncUnavailable
        case .mediaUnavailable: FlickCode.syncMediaUnavailable
        case .notConfigured: FlickCode.syncNotConfigured
        case .generic: FlickCode.syncOther
        }
    }

    /// What a server error code (protocol §13) means for the person.
    public static func forServerCode(_ code: String) -> UserMessage {
        switch code {
        case "NOT_HOST": .onlyHostCanChooseMedia
        case "CONTROL_DENIED": .controlDenied
        case "ROOM_NOT_FOUND", "NOT_MEMBER": .roomNotFound
        case "ROOM_FULL": .roomFull
        case "ROOM_CLOSED": .roomClosed
        case "INVALID_MEDIA": .invalidMedia
        case "UNAUTHENTICATED", "UNAUTHORIZED", "AUTHENTICATION_FAILED", "FORBIDDEN": .sessionExpired
        case "RATE_LIMITED", "TOO_MANY_ROOMS": .slowDown
        case "CHAT_DISABLED": .chatDisabled
        case "UNSUPPORTED_VERSION": .incompatibleVersion
        case "TOO_MANY_CONNECTIONS", "INTERNAL": .unavailable
        default: .generic
        }
    }
}
