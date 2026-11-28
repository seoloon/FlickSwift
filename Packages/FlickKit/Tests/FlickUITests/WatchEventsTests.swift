import Testing
import FlickServer
@testable import FlickUI

/// `WatchEvents.tsx` and `leftText` of `store.ts`: nothing the room says is dropped silently.
@Suite struct WatchEventsTests {
    @Test func leftTextSaysWhyTheRoomEnded() {
        for reason in ["host_closed", "host_left", "closed"] { #expect(WatchEvents.leftText(reason) == "The room was closed.") }
        for reason in ["expired", "empty"] { #expect(WatchEvents.leftText(reason) == "The room expired.") }
        #expect(WatchEvents.leftText("removed") == "You were removed from the room.")
        #expect(WatchEvents.leftText("replaced") == "You joined this room from another device.")
        #expect(WatchEvents.leftText("unavailable") == "[FLK-SYNC-017] Lost the connection to the room. You can rejoin it.")
        #expect(WatchEvents.leftText(nil) == nil, "the person left: nothing to say")
        #expect(WatchEvents.leftText("something_new") == nil)
    }

    @Test func noticesCarryTheirText_andCode() {
        let toast = WatchEvents.toast(for: .notice(.controlDenied))
        #expect(toast?.message == "[FLK-SYNC-002] Only the host can control playback in this room.")
        #expect(toast?.detail == nil)
    }

    @Test func aTitleNotFoundKeepsTheRoom() {
        let named = WatchEvents.toast(for: .mediaUnavailable(title: "Arrival"))
        #expect(named?.message == "[FLK-SYNC-012] “Arrival” isn't available on your connected server.")
        #expect(named?.detail == "You're still in the room.")
        for title in [nil, ""] {
            let bare = WatchEvents.toast(for: .mediaUnavailable(title: title))
            #expect(bare?.message == "[FLK-SYNC-012] This item isn't available on your connected server.")
            #expect(bare?.detail == "You're still in the room.")
        }
    }

    @Test func leftEventsToastOnlyWhenThereIsSomethingToSay() {
        #expect(WatchEvents.toast(for: .left(reason: "host_closed"))?.message == "The room was closed.")
        #expect(WatchEvents.toast(for: .left(reason: nil)) == nil)
    }
}
