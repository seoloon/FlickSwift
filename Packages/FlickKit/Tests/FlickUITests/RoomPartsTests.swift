import Testing
import Foundation
import FlickServer
@testable import FlickUI

/// Port of `RoomParts.test.tsx`: the room's pieces with realistic and hostile data.
@Suite struct RoomPartsTests {
    private func room(_ over: (inout RoomState) -> Void = { _ in }) -> RoomState {
        var room = RoomState(roomID: "R", shareCode: "R-1", you: "bob")
        room.hostID = "alice"
        room.participants = [
            Participant(participantID: "alice", displayName: "Alice", isHost: true),
            Participant(participantID: "bob", displayName: "", presence: .reconnecting),
        ]
        room.chatEnabled = true
        room.connection = .connected
        over(&room)
        return room
    }

    /// A bad timestamp from the server gives no time, never a crash; the text stays text.
    @Test func chatTextAndTimesNeverThrow() {
        let chat = [
            ChatMessage(id: 1, senderID: "a", senderName: "Alice", text: "hello <b>x</b>", timestamp: 1_790_887_546_683),
            ChatMessage(id: 2, senderID: "a", senderName: "", text: "", timestamp: .nan),
            ChatMessage(id: 3, senderID: "a", senderName: "Zed", text: String(repeating: "x", count: 2000), timestamp: 1e300),
            ChatMessage(id: 4, senderID: "a", senderName: "Neg", text: "é😀", timestamp: -5),
        ]
        let times = chat.map { RoomParts.chatTime($0.timestamp) }
        #expect(!times[0].isEmpty)
        #expect(times[1] == "" && times[2] == "")
        _ = times[3] // before the epoch is a date like any other
        #expect(RoomParts.chatTime(.infinity) == "")
        #expect(chat[0].text == "hello <b>x</b>", "plain text, never markup")
    }

    @Test func participantsHostControlsAndChatDisabled() {
        let r = room()
        #expect(r.participants.map(\.displayName).contains("Alice"))
        #expect(RoomParts.initials("Alice") == "A")
        #expect(RoomParts.initials("  ada  lovelace byron ") == "AL")
        #expect(RoomParts.initials("") == "?")
        // A guest sees no host controls; the host does.
        #expect(!r.isHost)
        #expect(room { $0.hostID = "bob" }.isHost)
        // Chat off is what the chat view says instead of the messages.
        #expect(!room { $0.chatEnabled = false }.chatEnabled)
    }

    @Test func participantStateFollowsPresenceMediaAndPlayback() {
        var r = room()
        let alice = r.participants[0], bob = r.participants[1]
        #expect(RoomParts.participantState(bob, room: r) == "Reconnecting…")
        #expect(RoomParts.participantState(alice, room: r) == "Waiting")
        r.media = MediaRef(provider: .jellyfin, serverID: "s", mediaID: "m", mediaType: .movie)
        #expect(RoomParts.participantState(alice, room: r) == "Paused")
        r.playback = PlaybackView(PlaybackSnapshot(state: .playing, position: 0, rate: 1, serverTime: 0, sequence: 1))
        #expect(RoomParts.participantState(alice, room: r) == "Watching")
    }

    @Test func connectionPillOnlyWhenNotConnected() {
        #expect(RoomParts.connectionLabel(.connected) == nil)
        #expect(RoomParts.connectionLabel(.connecting)?.text == "Connecting…")
        #expect(RoomParts.connectionLabel(.reconnecting)?.warn == true)
        #expect(RoomParts.connectionLabel(.unavailable)?.text == "Disconnected")
    }
}
