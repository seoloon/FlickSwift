import Testing
import FlickServer
@testable import FlickUI

// Port of `DESK/ui/src/features/watch/ChatBanner.test.ts`.
@MainActor @Suite struct ChatBannerTests {
    private func msg(_ id: UInt64, from: String = "alice") -> ChatMessage {
        ChatMessage(id: id, senderID: from, senderName: from, text: "m\(id)", timestamp: 0)
    }

    private func room(_ chat: [ChatMessage], chatEnabled: Bool = true) -> RoomState {
        var room = RoomState(roomID: "R", shareCode: "R-1", you: "bob")
        room.hostID = "alice"
        room.chatEnabled = chatEnabled
        room.chat = chat
        return room
    }

    /// `seen`: the desktop's `undefined` is `.none`, its `null` is `.some(nil)`.
    private func banner(_ room: RoomState?, _ seen: UInt64??, _ open: Bool = false) -> (seen: UInt64?, show: UInt64?) {
        let next = ChatBanner.banner(room: room, seen: seen, chatOpen: open)
        return (next.seen, next.show?.id)
    }

    @Test func treatsTheChatAlreadyThereAsHistory() {
        let next = banner(room([msg(1), msg(2)]), .none)
        #expect(next.seen == 2 && next.show == nil)
    }

    @Test func showsANewMessageFromSomeoneElseOnce() {
        #expect(banner(room([msg(1)]), .some(1)).show == nil)
        let news = banner(room([msg(1), msg(2)]), .some(1))
        #expect(news.show == 2)
        #expect(banner(room([msg(1), msg(2)]), .some(news.seen)).show == nil)
    }

    @Test func showsOnlyTheLatestWhenSeveralArrive() {
        #expect(banner(room([msg(1), msg(2), msg(3)]), .some(1)).show == 3)
    }

    @Test func staysQuietForOwnMessagesAnOpenChatAndAChatTurnedOff() {
        let own = banner(room([msg(1), msg(2, from: "bob")]), .some(1))
        #expect(own.seen == 2 && own.show == nil)
        let open = banner(room([msg(1), msg(2)]), .some(1), true)
        #expect(open.seen == 2 && open.show == nil)
        let off = banner(room([msg(1), msg(2)], chatEnabled: false), .some(1))
        #expect(off.seen == 2 && off.show == nil)
    }

    @Test func followsAFullChatHistory() {
        #expect(banner(room([msg(51), msg(52)]), .some(51)).show == 52)
    }

    @Test func handlesLeavingTheRoomAndAnEmptyChat() {
        let left = banner(nil, .some(5))
        #expect(left.seen == nil && left.show == nil)
        let empty = banner(room([]), .none)
        #expect(empty.seen == nil && empty.show == nil)
    }
}
