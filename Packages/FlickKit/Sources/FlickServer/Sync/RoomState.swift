import Foundation

// The one canonical client-side room state. Port of `DESK/crates/flicksync/src/room.rs`.
// The UI only ever reads copies of it; nothing else keeps its own.

/// Raw values as the desktop serializes them (`snake_case`), for `SyncDebugInfo`.
public enum ConnectionState: String, Codable, Sendable {
    case disconnected, connecting, connected, reconnecting, authenticationFailed = "authentication_failed", unavailable, error
}

public struct PlaybackView: Equatable, Sendable {
    public var state: PlayState
    public var position: Double
    public var rate: Double
    public var sequence: UInt64

    public init(_ s: PlaybackSnapshot) {
        state = s.state
        position = s.position
        rate = s.rate
        sequence = s.sequence
    }
}

/// What changed: lets the session react (load media, apply playback…).
public enum RoomChange: Equatable, Sendable {
    /// Full state received (join or reconnect).
    case snapshot
    case participants
    case host(becameHost: Bool, lostHost: Bool)
    case media
    case playback
    case settings
    case chat
    case closed
    case none
}

public struct RoomState: Equatable, Sendable {
    /// Chat messages kept in memory (never persisted).
    public static let maxChat = 200

    public var roomID: String
    public var shareCode: String
    public var hostID = ""
    /// Our own participant id.
    public var you: String
    public var participants: [Participant] = []
    public var media: MediaRef?
    public var playback: PlaybackView?
    public var controlMode: ControlMode = .everyone
    public var chatEnabled = false
    public var connection: ConnectionState = .disconnected
    public var chat: [ChatMessage] = []
    /// Why the room ended, once it did (`host_closed`, `expired`, …).
    public var closedReason: String?

    public init(roomID: String = "", shareCode: String = "", you: String = "") {
        self.roomID = roomID
        self.shareCode = shareCode
        self.you = you
    }

    public var isHost: Bool { !you.isEmpty && hostID == you }

    /// Whether we may select media / change room settings. Never trusted for
    /// security: the server decides.
    public var canControlPlayback: Bool { isHost || controlMode == .everyone }

    private mutating func markHost() {
        for i in participants.indices { participants[i].isHost = participants[i].participantID == hostID }
    }

    /// Reduces a server message. Playback snapshots are *not* applied here:
    /// the sync engine owns ordering (stale sequences) and calls `setPlayback`
    /// for the ones it accepted.
    public mutating func apply(_ m: ServerMessage) -> RoomChange {
        switch m {
        case let .roomState(room, you, _):
            roomID = room.roomID
            hostID = room.hostID
            self.you = you
            participants = room.participants
            media = room.media
            playback = PlaybackView(room.playback)
            controlMode = room.controlMode
            chatEnabled = room.chatEnabled
            markHost()
            closedReason = nil
            return .snapshot
        case let .participantJoined(p):
            if let i = participants.firstIndex(where: { $0.participantID == p.participantID }) {
                participants[i] = p
            } else {
                participants.append(p)
            }
            markHost()
            return .participants
        case let .participantLeft(id, _):
            participants.removeAll { $0.participantID == id }
            return .participants
        case let .presenceChanged(id, presence):
            if let i = participants.firstIndex(where: { $0.participantID == id }) { participants[i].presence = presence }
            return .participants
        case let .mediaSelected(media, _, _):
            self.media = media
            return .media
        case let .roomUpdated(host, mode, chat, _):
            let wasHost = isHost
            if let host {
                hostID = host
                markHost()
            }
            if let mode { controlMode = mode }
            if let chat { chatEnabled = chat }
            if wasHost != isHost { return .host(becameHost: isHost, lostHost: wasHost) }
            return host == nil ? .settings : .host(becameHost: false, lostHost: false)
        case let .roomClosed(reason):
            closedReason = reason
            return .closed
        case let .chat(message):
            pushChat(message)
            return .chat
        case let .chatHistory(history):
            chat = Array(history.suffix(Self.maxChat))
            return .chat
        default:
            return .none
        }
    }

    public mutating func setPlayback(_ snap: PlaybackSnapshot) {
        playback = PlaybackView(snap)
    }

    private mutating func pushChat(_ m: ChatMessage) {
        if let last = chat.last, last.id >= m.id { return }
        chat.append(m)
        if chat.count > Self.maxChat { chat.removeFirst() }
    }

    public func presence(of id: String) -> Presence? {
        participants.first { $0.participantID == id }?.presence
    }
}
