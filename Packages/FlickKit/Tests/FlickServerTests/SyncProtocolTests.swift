import Foundation
import Testing
@testable import FlickServer

// Port of DESK `crates/flicksync/src/protocol.rs` tests.
@Suite struct SyncProtocolTests {
    private func frame(_ type: String, _ payload: String) -> String {
        #"{"protocol_version":1,"type":"\#(type)","payload":\#(payload)}"#
    }

    @Test func parsesAPauseBroadcast() throws {
        let f = frame("playback_pause", #"{"by":"alice","state":"paused","position":123.42,"rate":1.0,"server_time":1790887546683,"sequence":42}"#)
        guard case let .playback(kind, by, snapshot) = try SyncProtocol.parse(f) else {
            Issue.record("not a playback message")
            return
        }
        #expect(kind == .pause)
        #expect(by == "alice")
        #expect(snapshot.sequence == 42)
        #expect(snapshot.state == .paused)
    }

    @Test func parsesRoomStateAndIgnoresUnknownFields() throws {
        let f = frame("room_state", #"""
        {"room":{"room_id":"R","state":"playing","host_id":"alice","control_mode":"host_only","chat_enabled":true,"future":1,
        "participants":[{"participant_id":"alice","display_name":"Alice","presence":"connected","is_host":true,"joined_at":1}],
        "media":{"provider":"jellyfin","server_id":"s1","media_id":"m1","media_type":"movie","title":"T"},
        "playback":{"state":"playing","position":102.0,"rate":1.0,"server_time":1790887546683,"sequence":3}},
        "you":"bob","server_time":1790887546683}
        """#)
        guard case let .roomState(room, you, _) = try SyncProtocol.parse(f) else {
            Issue.record("not a room state")
            return
        }
        #expect(you == "bob")
        #expect(room.controlMode == .hostOnly)
        #expect(room.participants[0].isHost)
        #expect(room.media?.provider == .jellyfin)
    }

    @Test func unknownTypesAreIgnoredNotErrors() throws {
        #expect(try SyncProtocol.parse(frame("brand_new", "{}")) == .unknown("brand_new"))
        let long = String(repeating: "x", count: 100)
        #expect(try SyncProtocol.parse(frame(long, "{}")) == .unknown(String(repeating: "x", count: 64)))
    }

    @Test func rejectsMalformedFrames() {
        #expect(throws: SyncError.self) { try SyncProtocol.parse("not json") }
        #expect(throws: SyncError.self) { try SyncProtocol.parse(frame("playback_pause", #"{"state":"paused"}"#)) }
        #expect(throws: SyncError.self) { try SyncProtocol.parse(frame("playback_pause", "42")) }
    }

    @Test func rejectsHostileValues() {
        let badPos = frame("sync_state", #"{"state":"playing","position":-1,"rate":1.0,"server_time":1,"sequence":1}"#)
        #expect(throws: SyncError.self) { try SyncProtocol.parse(badPos) }
        let badRate = frame("sync_state", #"{"state":"playing","position":1,"rate":99.0,"server_time":1,"sequence":1}"#)
        #expect(throws: SyncError.self) { try SyncProtocol.parse(badRate) }
        let huge = frame("sync_state", #"{"state":"playing","position":1e300,"rate":1.0,"server_time":1,"sequence":1}"#)
        #expect(throws: SyncError.self) { try SyncProtocol.parse(huge) }
        let badMedia = frame("media_selected", #"""
        {"media":{"provider":"plex","server_id":"s","media_id":"http://evil/x","media_type":"movie"},
        "playback":{"state":"paused","position":0,"rate":1.0,"server_time":1,"sequence":1},"by":"a"}
        """#)
        #expect(throws: SyncError.self) { try SyncProtocol.parse(badMedia) }
    }

    @Test func rejectsOtherProtocolVersions() {
        let f = #"{"protocol_version":2,"type":"pong","payload":{"client_time":1,"server_time":2}}"#
        #expect(throws: SyncError.incompatibleVersion) { try SyncProtocol.parse(f) }
    }

    @Test func correctionsAreValidated() throws {
        let ok = frame("sync_correction", #"{"action":"adjust_rate","rate":1.03,"duration_ms":10000,"drift_ms":-300.0,"sequence":7,"server_time":1}"#)
        guard case .syncCorrection(.adjustRate(_, let durationMs, 7)) = try SyncProtocol.parse(ok) else {
            Issue.record("not a rate correction")
            return
        }
        #expect(durationMs == 10000)
        let bad = frame("sync_correction", #"{"action":"seek","position":-5,"sequence":7}"#)
        #expect(throws: SyncError.self) { try SyncProtocol.parse(bad) }
    }

    @Test func clientMessagesDropNullOptionsAndCarryTheVersion() throws {
        let json = ClientMessage.play(position: nil, sequence: 4).json
        let v = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(v["protocol_version"] as? Int == 1)
        #expect(v["type"] as? String == "playback_play")
        let payload = try #require(v["payload"] as? [String: Any])
        #expect(payload["position"] == nil)
        #expect(payload["sequence"] as? Int == 4)
        #expect(!json.contains("null"))
    }

    @Test func mediaIDsAreChecked() {
        #expect(SyncProtocol.validID("abc-1.2_3:x"))
        #expect(!SyncProtocol.validID(""))
        #expect(!SyncProtocol.validID("a/b"))
        #expect(!SyncProtocol.validID(String(repeating: "a", count: 129)))
    }
}
