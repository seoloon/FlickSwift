import FlickCore
import FlickServer

/// What the room says, as toasts, for the whole life of the app (not just while
/// the Watch screen is open: leaving the screen does not leave the room).
/// Port of `WatchEvents.tsx`; opening the player is `RootView.openRoomPlayer`.
enum WatchEvents {
    /// A notice: its text and its code.
    static func noticeText(_ m: UserMessage) -> String { m.code.tag(m.text) }

    /// Why a session ended; nil when there is nothing to say (the person left).
    static func leftText(_ reason: String?) -> String? {
        switch reason {
        case "host_closed", "host_left", "closed": L("The room was closed.")
        case "expired", "empty": L("The room expired.")
        case "removed": L("You were removed from the room.")
        case "replaced": L("You joined this room from another device.")
        case "unavailable": FlickCode.syncDisconnected.tag(L("Lost the connection to the room. You can rejoin it."))
        default: nil
        }
    }

    /// The toast of an event: nothing is dropped silently except a quiet end.
    static func toast(for event: ClientEvent) -> (message: String, detail: String?)? {
        switch event {
        case .notice(let m): return (noticeText(m), nil)
        case .mediaUnavailable(let title):
            let still = L("You're still in the room.")
            guard let title, !title.isEmpty else { return (noticeText(.mediaUnavailable), still) }
            return (FlickCode.syncMediaUnavailable.tag(L("“\(title)” isn't available on your connected server.")), still)
        case .left(let reason):
            guard let text = leftText(reason) else { return nil }
            return (text, nil)
        }
    }
}

extension AppModel {
    /// Shows the room's events for the app's life (`WatchEvents`).
    func listenToWatch() {
        watch.onEvent = { [weak self] event in
            guard let toast = WatchEvents.toast(for: event) else { return }
            self?.show(toast.message, detail: toast.detail)
        }
    }
}
