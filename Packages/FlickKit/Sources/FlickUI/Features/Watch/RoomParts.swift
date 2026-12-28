import SwiftUI
import FlickCore
import FlickServer

/// What the room's pieces compute, apart from drawing it (`RoomParts.tsx`).
enum RoomParts {
    /// Up to two initials of a name, "?" for none.
    static func initials(_ name: String) -> String {
        let letters = name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap { $0.first.map { String($0).uppercased() } }.joined()
        return letters.isEmpty ? "?" : letters
    }

    /// What a participant is doing, from what the room and the connection say.
    static func participantState(_ p: Participant, room: RoomState) -> String {
        if p.presence != .connected { return L("Reconnecting…") }
        if room.media == nil { return L("Waiting") }
        return room.playback?.state == .playing ? L("Watching") : L("Paused")
    }

    /// Hour and minutes of a message. Never fails: a bad timestamp from the
    /// server gives "" (JavaScript dates stop at ±8.64e15 ms), it never takes the screen down.
    static func chatTime(_ ms: Double) -> String {
        guard ms.isFinite, abs(ms) <= 8.64e15 else { return "" }
        return Date(timeIntervalSince1970: ms / 1000).formatted(date: .omitted, time: .shortened)
    }

    /// One chat message as drawn: plain text, never markup.
    struct ChatLine: Equatable {
        var id: UInt64
        var sender: String
        var time: String
        var text: String
    }

    static func chatLine(_ m: ChatMessage) -> ChatLine {
        ChatLine(id: m.id, sender: m.senderName, time: chatTime(m.timestamp), text: m.text)
    }

    /// What the chat shows.
    enum ChatContent: Equatable {
        case disabled
        case empty
        case messages([ChatLine])
    }

    static func chatContent(_ room: RoomState) -> ChatContent {
        guard room.chatEnabled else { return .disabled }
        return room.chat.isEmpty ? .empty : .messages(room.chat.map(chatLine))
    }

    /// The connection pill of the room's header; nothing while connected.
    static func connectionLabel(_ state: ConnectionState) -> (text: String, warn: Bool)? {
        switch state {
        case .connected: nil
        case .connecting: (L("Connecting…"), false)
        case .reconnecting: (L("Reconnecting…"), true)
        default: (L("Disconnected"), true)
        }
    }
}

extension AppModel {
    /// Runs a room action; a refusal shows as a toast, never as a silent failure (`act`).
    func roomAct(_ body: () throws(FlickError) -> Void) {
        do throws(FlickError) { try body() } catch { show(error.message) }
    }
}

struct ParticipantsList: View {
    var room: RoomState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(room.participants, id: \.participantID) { p in
                HStack(spacing: 12) {
                    Circle().fill(.white.opacity(0.15)).frame(width: 40.ui, height: 40.ui)
                        .overlay { Text(verbatim: RoomParts.initials(p.displayName)).font(.flick(size: 14, weight: .bold)) }
                    HStack(spacing: 4) {
                        Text(verbatim: p.displayName).fontWeight(.medium)
                        if p.participantID == room.you { Text(L("(you)")).foregroundStyle(Theme.mutedForeground) }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    if p.isHost { Pill(L("Host"), tone: .strong) }
                    Text(RoomParts.participantState(p, room: room))
                        .font(.flick(size: 14)).foregroundStyle(Theme.mutedForeground)
                }
                .opacity(p.presence == .connected ? 1 : 0.6)
            }
        }
    }
}

/// Host-only room settings. Nothing for a guest (the server enforces it anyway).
struct HostControls: View {
    @Environment(AppModel.self) private var app
    var room: RoomState

    /// Only the host has them.
    static func visible(_ room: RoomState) -> Bool { room.isHost }

    var body: some View {
        if Self.visible(room) {
            VStack(alignment: .leading, spacing: 12) {
                ToggleRow(L("Everyone can control playback"), hint: L("When off, only you can play, pause and seek."),
                          isOn: Binding(get: { room.controlMode == .everyone },
                                        set: { on in app.roomAct { () throws(FlickError) in try app.watch.updateRoom(hostOnly: !on, chatEnabled: nil) } }))
                ToggleRow(L("Chat"), isOn: Binding(get: { room.chatEnabled },
                                                   set: { on in app.roomAct { () throws(FlickError) in try app.watch.updateRoom(hostOnly: nil, chatEnabled: on) } }))
                FlickButton(L("Close Room for Everyone"), variant: .danger, size: .sm) {
                    app.roomAct { () throws(FlickError) in try app.watch.closeRoom() }
                }
                .tvFocusSection()
            }
        }
    }
}

struct ChatView: View {
    @Environment(AppModel.self) private var app
    var room: RoomState
    /// The messages' height; `nil`: 96 to 288 pt (the room page).
    var listHeight: CGFloat? = nil
    /// The player's panel (tvOS): Left from the field, the video being on that side.
    var leave: (() -> Void)? = nil
    @State private var text = ""

    var body: some View {
        let content = RoomParts.chatContent(room)
        Group {
            if content == .disabled {
                Text(L("Chat is turned off in this room.")).font(.flick(size: 14)).foregroundStyle(Theme.mutedForeground)
            } else {
                VStack(alignment: .leading, spacing: 12) { messages(content); composer }
            }
        }
        // Nothing is unread while the chat is on screen.
        .onAppear { app.watch.chatOpen = true }
        .onDisappear { app.watch.chatOpen = false }
    }

    private func messages(_ content: RoomParts.ChatContent) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if content == .empty { Text(L("No messages yet.")).foregroundStyle(Theme.mutedForeground) }
                    ForEach(lines(content), id: \.id) { m in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(verbatim: m.sender).fontWeight(.semibold)
                                Text(verbatim: m.time).font(.flick(size: 12)).foregroundStyle(Theme.mutedForeground)
                            }
                            // Plain text only: the server's text is never rendered as markup.
                            Text(verbatim: m.text).foregroundStyle(.white.opacity(0.85))
                                #if !os(tvOS)
                                .textSelection(.enabled)
                                #endif
                        }
                        .id(m.id)
                    }
                }
                .font(.flick(size: 14))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: listHeight ?? 96.ui, maxHeight: listHeight ?? 288.ui)
            .onChange(of: room.chat.count, initial: true) { if let last = room.chat.last { proxy.scrollTo(last.id, anchor: .bottom) } }
        }
    }

    private func lines(_ content: RoomParts.ChatContent) -> [RoomParts.ChatLine] {
        if case .messages(let lines) = content { lines } else { [] }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            FlickTextField(L("Message"), text: $text, prompt: L("Say something…"), onSubmit: send)
                .takesRemoteFocusOnAppear()
                #if os(tvOS)
                // Send is off with nothing typed, and the keyboard's "done" sends: Left has nowhere else to go.
                .onMoveCommand { if $0 == .left { leave?() } }
                #endif
            FlickButton(icon: "paperplane", size: .icon, label: L("Send"), action: send)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .tvFocusSection()
        .onChange(of: text) { if text.count > 500 { text = String(text.prefix(500)) } }
    }

    private func send() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        text = ""
        app.roomAct { () throws(FlickError) in try app.watch.chat(t) }
    }
}
