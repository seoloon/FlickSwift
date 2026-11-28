import Foundation
import Synchronization
@testable import FlickServer

/// The player behind the room: it records every call and moves like a player would.
@MainActor final class FakePlayer: PlaybackController {
    var state = LocalPlayback(ready: true, position: 100, paused: false, buffering: false, rate: 1)
    var loadResult: LoadResult = .loaded
    private(set) var log: [String] = []
    private(set) var seeks: [Double] = []

    func calls(_ name: String) -> Int { log.filter { $0 == name }.count }

    func local() -> LocalPlayback { state }
    func play() { log.append("play"); state.paused = false }
    func pause() { log.append("pause"); state.paused = true }
    func seek(_ secs: Double) { log.append("seek"); seeks.append(secs); state.position = secs }
    func setRate(_ rate: Double) { log.append("rate"); state.rate = rate }
    func load(_ media: MediaRef) async -> LoadResult { log.append("load"); return loadResult }
    func unload() { log.append("unload") }
}

// Frames of the scripted server (DESK `tests/session.rs`). Server times are 0:
// without a pong the clock offset is 0 too, so the canonical position of a
// playing room is its position plus the client's own elapsed time.
enum Frames {
    static func roomState(_ state: String, _ position: Double, _ sequence: UInt64, host: String = "alice", media: Bool = true) -> String {
        let mediaJSON = media ? #","media":{"provider":"jellyfin","server_id":"srv","media_id":"m1","media_type":"movie","title":"A Movie"}"# : ""
        return #"""
        {"protocol_version":1,"type":"room_state","payload":{"room":{"room_id":"ROOM1","state":"\#(state)","host_id":"\#(host)","control_mode":"everyone","chat_enabled":true,\#
        "participants":[{"participant_id":"alice","display_name":"Alice","presence":"connected","is_host":true},{"participant_id":"me","display_name":"Me","presence":"connected","is_host":false}]\#(mediaJSON),\#
        "playback":{"state":"\#(state)","position":\#(position),"rate":1.0,"server_time":0,"sequence":\#(sequence)}},"you":"me","server_time":0}}
        """#
    }

    static func playback(_ kind: String, _ state: String, _ position: Double, _ sequence: UInt64) -> String {
        #"{"protocol_version":1,"type":"\#(kind)","payload":{"by":"alice","state":"\#(state)","position":\#(position),"rate":1.0,"server_time":0,"sequence":\#(sequence)}}"#
    }
}
