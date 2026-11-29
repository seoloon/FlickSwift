import SwiftUI
import FlickServer

/// A small notice over the video when someone writes in the room (`ChatBanner.tsx`):
/// the latest message only (a new one replaces it), gone after 5 s. It stays out
/// of the way: not while the chat itself is open, never for your own messages,
/// and never for what was already in the chat when the player opened.
struct ChatBanner: View {
    @Environment(AppModel.self) private var app
    @State private var shown: ChatMessage?
    /// The id of the last message accounted for (inner `nil`: an empty chat; outer `nil`: nothing seen yet).
    @State private var seen: UInt64?? = nil

    /// How long a message stays on screen.
    static let duration = Duration.seconds(5)

    /// What to do when the room changed. `seen` is the id of the last message
    /// already accounted for (outer `nil`: nothing yet, so the chat as it is
    /// now is history, not news); `show` is the message to put on screen, if any.
    static func banner(room: RoomState?, seen: UInt64??, chatOpen: Bool) -> (seen: UInt64?, show: ChatMessage?) {
        let last = room?.chat.last
        let id = last?.id
        guard let seen, id != seen else { return (id, nil) }
        let news = last != nil && room?.chatEnabled == true && !chatOpen && last?.senderID != room?.you
        return (id, news ? last : nil)
    }

    var body: some View {
        let watch = app.watch
        let hidden = watch.chatOpen || watch.room?.chatEnabled != true
        ZStack {
            if let shown, !hidden {
                VStack(alignment: .leading, spacing: 0) {
                    Text(shown.senderName.isEmpty ? L("Someone") : shown.senderName)
                        .fontWeight(.semibold)
                    // Plain text only: the server's text is never rendered as markup.
                    Text(verbatim: shown.text).lineLimit(2).foregroundStyle(.white.opacity(0.85))
                }
                .font(.flick(size: 14))
                .foregroundStyle(.white)
                .padding(.horizontal, 16.ui).padding(.vertical, 10.ui)
                .frame(maxWidth: 384.ui, alignment: .leading)
                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 16.ui, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 16.ui, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1) }
                .id(shown.id)
                .transition(.opacity.combined(with: .offset(y: -10)))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }
        }
        #if os(tvOS)
        // On the right, where the room's side panel opens: clear of the info panel's tabs.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(.top, 64).padding(.trailing, 32)
        #else
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 64).padding(.leading, 32)
        #endif
        .flickAnimation(Motion.enter, value: shown?.id)
        .allowsHitTesting(false)
        // A new message from someone else, once; the chat there at the start is history.
        .onChange(of: watch.room?.chat.last?.id, initial: true) {
            let next = Self.banner(room: watch.room, seen: seen, chatOpen: watch.chatOpen)
            seen = .some(next.seen)
            if let message = next.show { shown = message }
        }
        // One message at a time, for a limited time (a new one restarts the clock).
        .task(id: shown?.id) {
            guard shown != nil else { return }
            do { try await Task.sleep(for: Self.duration) } catch { return }
            shown = nil
        }
        // Reading the chat, or chat turned off: nothing left to announce.
        .onChange(of: hidden) { if hidden { shown = nil } }
    }
}
