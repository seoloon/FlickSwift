import Foundation

// FlickSync wire protocol, version 1. Port of `DESK/crates/flicksync/src/protocol.rs`
// (FlickServer `docs/protocol.md`).
//
// Everything the server sends is untrusted: it is decoded into these types and
// validated before the rest of the app sees it. Unknown message types and
// unknown fields are ignored so the server can evolve. JSON keys are the
// server's `snake_case`, through explicit `CodingKeys`.

public enum SyncProtocol {
    public static let version = 1
    /// Positions above this are refused (the server's own limit: 7 days).
    public static let maxPositionSecs: Double = 7 * 24 * 3600
    public static let rateRange: ClosedRange<Double> = 0.25...4.0

    /// `[A-Za-z0-9._:-]{1,128}`: what the server accepts as an id.
    public static func validID(_ s: String) -> Bool {
        (1...128).contains(s.utf8.count) && s.utf8.allSatisfy { isASCIIAlphanumeric($0) || "._:-".utf8.contains($0) }
    }

    static func validPosition(_ p: Double) -> Bool {
        p.isFinite && (0...maxPositionSecs).contains(p)
    }

    /// Parses one text frame. A malformed frame is an error (the caller logs and
    /// drops it, the connection stays up). An unknown type is not.
    public static func parse(_ text: String) throws(SyncError) -> ServerMessage {
        let data = Data(text.utf8)
        let env: Envelope
        do { env = try JSONDecoder().decode(Envelope.self, from: data) } catch { throw .protocol("not a valid frame: \(error)") }
        if let v = env.version, v != version { throw .incompatibleVersion }

        func payload<P: Decodable>(_: P.Type) throws(SyncError) -> P {
            do { return try JSONDecoder().decode(Wrapped<P>.self, from: data).payload } catch { throw .protocol("malformed message: \(error)") }
        }

        switch env.type {
        case "room_state":
            let p = try payload(RoomStatePayload.self)
            try p.room.playback.validate()
            try p.room.media?.validate()
            return .roomState(room: p.room, you: p.you, serverTime: p.serverTime ?? 0)
        case "participant_joined":
            return .participantJoined(try payload(ParticipantJoinedPayload.self).participant)
        case "participant_left":
            let p = try payload(ParticipantLeftPayload.self)
            return .participantLeft(participantID: p.participantID, reason: p.reason ?? "")
        case "presence_changed":
            let p = try payload(PresenceChangedPayload.self)
            return .presenceChanged(participantID: p.participantID, presence: p.presence)
        case "media_selected":
            let p = try payload(MediaSelectedPayload.self)
            try p.media.validate()
            try p.playback.validate()
            return .mediaSelected(media: p.media, playback: p.playback, by: p.by ?? "")
        case "playback_play", "playback_pause", "playback_seek", "playback_rate_changed":
            let p = try payload(SnapshotPayload.self)
            try p.snapshot.validate()
            let kind: PlaybackKind = switch env.type {
            case "playback_play": .play
            case "playback_pause": .pause
            case "playback_seek": .seek
            default: .rateChanged
            }
            return .playback(kind: kind, by: p.by, snapshot: p.snapshot)
        case "sync_state":
            let s = try payload(SnapshotPayload.self).snapshot
            try s.validate()
            return .syncState(snapshot: s)
        case "sync_correction":
            let c = try payload(Correction.self)
            switch c {
            case let .adjustRate(rate, durationMs, _):
                guard rate.isFinite, rateRange.contains(rate), durationMs.isFinite, durationMs >= 0 else { throw .protocol("invalid correction") }
            case let .seek(position, _):
                guard validPosition(position) else { throw .protocol("invalid correction") }
            }
            return .syncCorrection(c)
        case "room_updated":
            let p = try payload(RoomUpdatedPayload.self)
            return .roomUpdated(hostID: p.hostID, controlMode: p.controlMode, chatEnabled: p.chatEnabled, reason: p.reason ?? "")
        case "room_closed":
            return .roomClosed(reason: try payload(RoomClosedPayload.self).reason ?? "")
        case "chat_message":
            return .chat(try payload(ChatMessage.self))
        case "chat_history":
            return .chatHistory(try payload(ChatHistoryPayload.self).messages ?? [])
        case "pong":
            let p = try payload(PongPayload.self)
            guard p.clientTime.isFinite, p.serverTime.isFinite else { throw .protocol("invalid pong") }
            return .pong(clientTime: p.clientTime, serverTime: p.serverTime)
        case "error":
            let p = try payload(ErrorPayload.self)
            return .error(code: p.code, message: p.message ?? "")
        default:
            return .unknown(String(String.UnicodeScalarView(env.type.unicodeScalars.prefix(64))))
        }
    }
}

public enum SyncProvider: String, Codable, Hashable, Sendable {
    case jellyfin, plex
}

public enum MediaType: String, Codable, Hashable, Sendable {
    case movie, episode
}

/// Identity of a title. FlickSync only carries it: every client resolves it
/// through its own Jellyfin/Plex connection.
public struct MediaRef: Codable, Hashable, Sendable {
    public var provider: SyncProvider
    public var serverID: String
    public var mediaID: String
    public var mediaType: MediaType
    public var seasonID: String?
    public var episodeID: String?
    /// Display only.
    public var title: String?
    public var durationSecs: Double?

    public init(provider: SyncProvider, serverID: String, mediaID: String, mediaType: MediaType,
                seasonID: String? = nil, episodeID: String? = nil, title: String? = nil, durationSecs: Double? = nil) {
        self.provider = provider
        self.serverID = serverID
        self.mediaID = mediaID
        self.mediaType = mediaType
        self.seasonID = seasonID
        self.episodeID = episodeID
        self.title = title
        self.durationSecs = durationSecs
    }

    enum CodingKeys: String, CodingKey {
        case provider, title
        case serverID = "server_id", mediaID = "media_id", mediaType = "media_type"
        case seasonID = "season_id", episodeID = "episode_id", durationSecs = "duration_secs"
    }

    public func validate() throws(SyncError) {
        guard [serverID, mediaID, seasonID, episodeID].allSatisfy({ $0.map(SyncProtocol.validID) ?? true }) else {
            throw .protocol("invalid media identifier")
        }
        if let d = durationSecs, !SyncProtocol.validPosition(d) { throw .protocol("invalid media duration") }
    }
}

public enum PlayState: String, Codable, Sendable {
    case playing, paused
}

/// Canonical playback: a state with a reference time, not a stream of positions.
public struct PlaybackSnapshot: Decodable, Equatable, Sendable {
    public var state: PlayState
    public var position: Double
    public var rate: Double
    /// Milliseconds since the Unix epoch.
    public var serverTime: Double
    public var sequence: UInt64

    public init(state: PlayState, position: Double, rate: Double, serverTime: Double, sequence: UInt64) {
        self.state = state
        self.position = position
        self.rate = rate
        self.serverTime = serverTime
        self.sequence = sequence
    }

    enum CodingKeys: String, CodingKey {
        case state, position, rate, sequence
        case serverTime = "server_time"
    }

    /// Refuses NaN, infinities and out-of-range values: the server is not trusted blindly.
    public func validate() throws(SyncError) {
        guard SyncProtocol.validPosition(position), rate.isFinite, SyncProtocol.rateRange.contains(rate), serverTime.isFinite else {
            throw .protocol("invalid playback state")
        }
    }
}

public enum Presence: String, Decodable, Sendable {
    case connected, reconnecting, disconnected
}

public struct Participant: Decodable, Equatable, Sendable {
    public var participantID: String
    public var displayName: String
    public var presence: Presence
    public var isHost: Bool

    public init(participantID: String, displayName: String, presence: Presence = .connected, isHost: Bool = false) {
        self.participantID = participantID
        self.displayName = displayName
        self.presence = presence
        self.isHost = isHost
    }

    enum CodingKeys: String, CodingKey {
        case presence
        case participantID = "participant_id", displayName = "display_name", isHost = "is_host"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        participantID = try c.decode(String.self, forKey: .participantID)
        displayName = try c.decode(String.self, forKey: .displayName)
        presence = try c.decodeIfPresent(Presence.self, forKey: .presence) ?? .connected
        isHost = try c.decodeIfPresent(Bool.self, forKey: .isHost) ?? false
    }
}

public enum ControlMode: String, Codable, Sendable {
    case everyone
    case hostOnly = "host_only"
}

/// `room_state.room`.
public struct RoomView: Decodable, Equatable, Sendable {
    public var roomID: String
    public var hostID: String
    public var controlMode: ControlMode
    public var chatEnabled: Bool
    public var participants: [Participant]
    public var media: MediaRef?
    public var playback: PlaybackSnapshot

    public init(roomID: String, hostID: String, controlMode: ControlMode = .everyone, chatEnabled: Bool = false,
                participants: [Participant] = [], media: MediaRef? = nil, playback: PlaybackSnapshot) {
        self.roomID = roomID
        self.hostID = hostID
        self.controlMode = controlMode
        self.chatEnabled = chatEnabled
        self.participants = participants
        self.media = media
        self.playback = playback
    }

    enum CodingKeys: String, CodingKey {
        case participants, media, playback
        case roomID = "room_id", hostID = "host_id", controlMode = "control_mode", chatEnabled = "chat_enabled"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        roomID = try c.decode(String.self, forKey: .roomID)
        hostID = try c.decode(String.self, forKey: .hostID)
        controlMode = try c.decodeIfPresent(ControlMode.self, forKey: .controlMode) ?? .everyone
        chatEnabled = try c.decodeIfPresent(Bool.self, forKey: .chatEnabled) ?? false
        participants = try c.decodeIfPresent([Participant].self, forKey: .participants) ?? []
        media = try c.decodeIfPresent(MediaRef.self, forKey: .media)
        playback = try c.decode(PlaybackSnapshot.self, forKey: .playback)
    }
}

public struct ChatMessage: Decodable, Equatable, Sendable {
    public var id: UInt64
    public var senderID: String
    public var senderName: String
    public var text: String
    /// Milliseconds since the Unix epoch.
    public var timestamp: Double

    public init(id: UInt64, senderID: String, senderName: String, text: String, timestamp: Double) {
        self.id = id
        self.senderID = senderID
        self.senderName = senderName
        self.text = text
        self.timestamp = timestamp
    }

    enum CodingKeys: String, CodingKey {
        case id, text, timestamp
        case senderID = "sender_id", senderName = "sender_name"
    }
}

/// `sync_correction`, tagged by `action`.
public enum Correction: Decodable, Equatable, Sendable {
    case adjustRate(rate: Double, durationMs: Double, sequence: UInt64)
    case seek(position: Double, sequence: UInt64)

    enum CodingKeys: String, CodingKey {
        case action, rate, position, sequence
        case durationMs = "duration_ms"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .action) {
        case "adjust_rate":
            self = try .adjustRate(rate: c.decode(Double.self, forKey: .rate), durationMs: c.decode(Double.self, forKey: .durationMs),
                                   sequence: c.decode(UInt64.self, forKey: .sequence))
        case "seek":
            self = try .seek(position: c.decode(Double.self, forKey: .position), sequence: c.decode(UInt64.self, forKey: .sequence))
        default:
            throw DecodingError.dataCorruptedError(forKey: .action, in: c, debugDescription: "unknown correction")
        }
    }
}

public enum PlaybackKind: Sendable {
    case play, pause, seek, rateChanged
}

/// Server → client messages that matter to the client. Anything else is `unknown`.
public enum ServerMessage: Equatable, Sendable {
    case roomState(room: RoomView, you: String, serverTime: Double)
    case participantJoined(Participant)
    case participantLeft(participantID: String, reason: String)
    case presenceChanged(participantID: String, presence: Presence)
    case mediaSelected(media: MediaRef, playback: PlaybackSnapshot, by: String)
    case playback(kind: PlaybackKind, by: String?, snapshot: PlaybackSnapshot)
    case syncState(snapshot: PlaybackSnapshot)
    case syncCorrection(Correction)
    case roomUpdated(hostID: String?, controlMode: ControlMode?, chatEnabled: Bool?, reason: String)
    case roomClosed(reason: String)
    case chat(ChatMessage)
    case chatHistory([ChatMessage])
    case pong(clientTime: Double, serverTime: Double)
    case error(code: String, message: String)
    /// The type, cut to 64 characters.
    case unknown(String)
}

/// Client → server messages.
public enum ClientMessage: Equatable, Sendable {
    case ping(clientTime: Double, rttMs: Double?)
    case selectMedia(MediaRef)
    case play(position: Double?, sequence: UInt64?)
    case pause(position: Double?, sequence: UInt64?)
    case seek(position: Double, sequence: UInt64?)
    case rate(rate: Double, sequence: UInt64?)
    case syncRequest
    case syncReport(position: Double, sequence: UInt64, state: PlayState, buffering: Bool, rttMs: Double?)
    case chat(text: String)
    case updateRoom(controlMode: ControlMode?, chatEnabled: Bool?)
    case closeRoom
    case leave

    /// The frame to send. An absent optional is left out, never `null`: the server
    /// reads a missing field as "not provided".
    public var json: String {
        var p = OutPayload()
        let type: String
        switch self {
        case let .ping(clientTime, rttMs): type = "ping"; p.clientTime = clientTime; p.rttMs = rttMs
        case let .selectMedia(m): type = "select_media"; p.media = m
        case let .play(position, sequence): type = "playback_play"; p.position = position; p.sequence = sequence
        case let .pause(position, sequence): type = "playback_pause"; p.position = position; p.sequence = sequence
        case let .seek(position, sequence): type = "playback_seek"; p.position = position; p.sequence = sequence
        case let .rate(rate, sequence): type = "playback_rate_changed"; p.rate = rate; p.sequence = sequence
        case .syncRequest: type = "sync_request"
        case let .syncReport(position, sequence, state, buffering, rttMs):
            type = "sync_report"; p.position = position; p.sequence = sequence; p.state = state; p.buffering = buffering; p.rttMs = rttMs
        case let .chat(text): type = "chat_message"; p.text = text
        case let .updateRoom(controlMode, chatEnabled): type = "update_room"; p.controlMode = controlMode; p.chatEnabled = chatEnabled
        case .closeRoom: type = "close_room"
        case .leave: type = "leave_room"
        }
        // NaN and infinities have no JSON form: serde writes them as null, which is then dropped.
        p.clientTime = p.clientTime.flatMap(finite); p.rttMs = p.rttMs.flatMap(finite)
        p.position = p.position.flatMap(finite); p.rate = p.rate.flatMap(finite)
        if let duration = p.media?.durationSecs { p.media?.durationSecs = finite(duration) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Only strings, integers, booleans and finite doubles: encoding cannot fail.
        let data = try! encoder.encode(Frame(type: type, payload: p))
        return String(decoding: data, as: UTF8.self)
    }
}

private func finite(_ d: Double) -> Double? { d.isFinite ? d : nil }

// MARK: Wire shapes

private struct Envelope: Decodable {
    let version: Int?
    let type: String
    enum CodingKeys: String, CodingKey {
        case type
        case version = "protocol_version"
    }
}

private struct Wrapped<P: Decodable>: Decodable {
    let payload: P
}

private struct Frame: Encodable {
    let version = SyncProtocol.version
    let type: String
    let payload: OutPayload
    enum CodingKeys: String, CodingKey {
        case type, payload
        case version = "protocol_version"
    }
}

/// Every field a client message can carry; `nil` fields are not written.
private struct OutPayload: Encodable {
    var clientTime: Double?
    var rttMs: Double?
    var media: MediaRef?
    var position: Double?
    var sequence: UInt64?
    var rate: Double?
    var state: PlayState?
    var buffering: Bool?
    var text: String?
    var controlMode: ControlMode?
    var chatEnabled: Bool?
    enum CodingKeys: String, CodingKey {
        case media, position, sequence, rate, state, buffering, text
        case clientTime = "client_time", rttMs = "rtt_ms", controlMode = "control_mode", chatEnabled = "chat_enabled"
    }
}

private struct RoomStatePayload: Decodable {
    let room: RoomView
    let you: String
    let serverTime: Double?
    enum CodingKeys: String, CodingKey {
        case room, you
        case serverTime = "server_time"
    }
}

private struct ParticipantJoinedPayload: Decodable {
    let participant: Participant
}

private struct ParticipantLeftPayload: Decodable {
    let participantID: String
    let reason: String?
    enum CodingKeys: String, CodingKey {
        case reason
        case participantID = "participant_id"
    }
}

private struct PresenceChangedPayload: Decodable {
    let participantID: String
    let presence: Presence
    enum CodingKeys: String, CodingKey {
        case presence
        case participantID = "participant_id"
    }
}

private struct MediaSelectedPayload: Decodable {
    let media: MediaRef
    let playback: PlaybackSnapshot
    let by: String?
}

/// A snapshot with an optional `by` next to its fields.
private struct SnapshotPayload: Decodable {
    let by: String?
    let snapshot: PlaybackSnapshot
    enum CodingKeys: String, CodingKey { case by }
    init(from decoder: any Decoder) throws {
        by = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .by)
        snapshot = try PlaybackSnapshot(from: decoder)
    }
}

private struct RoomUpdatedPayload: Decodable {
    let hostID: String?
    let controlMode: ControlMode?
    let chatEnabled: Bool?
    let reason: String?
    enum CodingKeys: String, CodingKey {
        case reason
        case hostID = "host_id", controlMode = "control_mode", chatEnabled = "chat_enabled"
    }
}

private struct RoomClosedPayload: Decodable {
    let reason: String?
}

private struct ChatHistoryPayload: Decodable {
    let messages: [ChatMessage]?
}

private struct PongPayload: Decodable {
    let clientTime: Double
    let serverTime: Double
    enum CodingKeys: String, CodingKey {
        case clientTime = "client_time", serverTime = "server_time"
    }
}

private struct ErrorPayload: Decodable {
    let code: String
    let message: String?
}
