import Foundation
import Testing
@testable import FlickServer

// Port of DESK `crates/flicksync/src/room.rs` tests.
@Suite struct RoomStateTests {
    private func msg(_ kind: String, _ payload: String) throws -> ServerMessage {
        try SyncProtocol.parse(#"{"protocol_version":1,"type":"\#(kind)","payload":\#(payload)}"#)
    }

    private func joined(_ id: String, host: Bool) throws -> ServerMessage {
        try msg("participant_joined", #"{"participant":{"participant_id":"\#(id)","display_name":"\#(id)","presence":"connected","is_host":\#(host)}}"#)
    }

    private func roomState(_ you: String) throws -> ServerMessage {
        try msg("room_state", #"""
        {"room":{"room_id":"R","state":"waiting","host_id":"alice","control_mode":"everyone","chat_enabled":true,
        "participants":[{"participant_id":"alice","display_name":"Alice","presence":"connected","is_host":true}],
        "media":null,"playback":{"state":"paused","position":0,"rate":1.0,"server_time":1,"sequence":0}},"you":"\#(you)","server_time":1}
        """#)
    }

    @Test func joinGivesOneCanonicalState() throws {
        var s = RoomState(roomID: "R", shareCode: "R", you: "")
        let change = try s.apply(roomState("bob"))
        #expect(change == .snapshot)
        #expect(s.you == "bob")
        #expect(!s.isHost)
        #expect(s.participants[0].isHost)
        #expect(s.chatEnabled)
    }

    @Test func participantsComeAndGo() throws {
        var s = RoomState()
        _ = try s.apply(roomState("bob"))
        _ = try s.apply(joined("bob", host: false))
        _ = try s.apply(joined("bob", host: false)) // idempotent
        #expect(s.participants.count == 2)
        _ = try s.apply(msg("presence_changed", #"{"participant_id":"bob","presence":"reconnecting"}"#))
        #expect(s.presence(of: "bob") == .reconnecting)
        _ = try s.apply(msg("participant_left", #"{"participant_id":"bob","reason":"left"}"#))
        #expect(s.participants.count == 1)
    }

    @Test func hostTransferUpdatesPermissionsImmediately() throws {
        var s = RoomState()
        _ = try s.apply(roomState("bob"))
        _ = try s.apply(joined("bob", host: false))
        let c = try s.apply(msg("room_updated",
                                #"{"host_id":"bob","control_mode":"host_only","chat_enabled":true,"state":"waiting","reason":"host_changed"}"#))
        #expect(c == .host(becameHost: true, lostHost: false))
        #expect(s.isHost)
        #expect(s.participants.first { $0.participantID == "bob" }?.isHost == true)
        #expect(s.participants.first { $0.participantID == "alice" }?.isHost == false)
        // And back: the former host loses controls.
        let back = try s.apply(msg("room_updated", #"{"host_id":"alice","reason":"host_changed"}"#))
        #expect(back == .host(becameHost: false, lostHost: true))
        #expect(!s.isHost)
    }

    @Test func controlModeDecidesWhetherGuestsMayControlPlayback() throws {
        var s = RoomState()
        _ = try s.apply(roomState("bob"))
        #expect(s.canControlPlayback)
        _ = try s.apply(msg("room_updated", #"{"control_mode":"host_only","reason":"settings_changed"}"#))
        #expect(!s.canControlPlayback)
    }

    @Test func roomClosureIsRecorded() throws {
        var s = RoomState()
        _ = try s.apply(roomState("bob"))
        let change = try s.apply(msg("room_closed", #"{"reason":"host_closed"}"#))
        #expect(change == .closed)
        #expect(s.closedReason == "host_closed")
    }

    @Test func mediaSelectionReplacesTheMedia() throws {
        var s = RoomState()
        _ = try s.apply(roomState("bob"))
        let m = try msg("media_selected", #"""
        {"media":{"provider":"plex","server_id":"s","media_id":"42","media_type":"episode","season_id":"7","episode_id":"42"},
        "playback":{"state":"paused","position":0,"rate":1.0,"server_time":1,"sequence":1},"by":"alice"}
        """#)
        let change = s.apply(m)
        #expect(change == .media)
        #expect(s.media?.mediaID == "42")
    }

    @Test func chatIsBoundedAndDeduplicated() throws {
        var s = RoomState()
        for id in 1...(RoomState.maxChat + 20) {
            _ = try s.apply(msg("chat_message", #"{"id":\#(id),"sender_id":"a","sender_name":"A","text":"hi","timestamp":1}"#))
        }
        #expect(s.chat.count == RoomState.maxChat)
        let before = s.chat.count
        _ = try s.apply(msg("chat_message", #"{"id":5,"sender_id":"a","sender_name":"A","text":"old","timestamp":1}"#))
        #expect(s.chat.count == before)
    }
}
