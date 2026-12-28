import SwiftUI
import FlickCore
import FlickServer
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// The room, inside the player (`RoomPanel.tsx`): a card over the controls
/// showing either the room (code, participants, host settings, leave) or the
/// chat. Which one is decided by the player's two buttons, Watch room and Chat.
struct RoomPanel: View {
    enum Tab: Equatable, Sendable { case management, chat }

    @Environment(AppModel.self) private var app
    @Environment(\.metrics) private var metrics
    var room: RoomState
    var tab: Tab
    /// The management tab scrolls past this height (the desktop's 50 vh).
    var maxHeight: CGFloat
    /// tvOS: Left from the chat's field goes back to the video.
    var leaveChat: (() -> Void)? = nil

    /// The chat's messages get a set height: a scroller with only a ceiling
    /// shrank to its floor over the controls (macOS), or left the tvOS panel empty.
    private var chatHeight: CGFloat {
        #if os(tvOS)
        max(96.ui, maxHeight - 200.ui)
        #else
        max(96, min(288.ui, maxHeight - 120))
        #endif
    }

    /// The chat tab, unless the chat was turned off.
    static func showsChat(_ room: RoomState, _ tab: Tab) -> Bool { tab == .chat && room.chatEnabled }

    /// What a guest is told; nothing for the host.
    static func guestNote(_ room: RoomState) -> String? {
        if room.isHost { return nil }
        return room.controlMode == .hostOnly
            ? L("Only the host can choose what the room watches and control playback.")
            : L("Only the host can choose what the room watches.")
    }

    var body: some View {
        let chat = Self.showsChat(room, tab)
        let shape = RoundedRectangle(cornerRadius: metrics.radius2XL, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            Text(chat ? L("Chat") : L("Room"))
                .font(.flick(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            if chat { ChatView(room: room, listHeight: chatHeight, leave: leaveChat) } else { management }
        }
        .padding(12)
        #if os(tvOS)
        // A side panel on the right, as tall as what it shows (`PlayerScreen`).
        .frame(width: 480.ui, alignment: .leading)
        #else
        .frame(maxWidth: 416.ui)
        #endif
        .background { MenuCard(shape: shape, frosted: false) }
        .font(.flick(size: 14))
        .foregroundStyle(.white)
        // Focus stays in the card while it is open; on tvOS the bar beneath is out of reach (`PlayerScreen`).
        .modifier(MenuFocusSection())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(chat ? L("Room chat") : L("Watch room"))
    }

    private var code: String { room.shareCode.isEmpty ? room.roomID : room.shareCode }

    private var management: some View {
        // Sized to its rows: a bare ScrollView shrank to nothing over the controls.
        CappedScroll(maxHeight: maxHeight, rows: 3 + room.participants.count + (room.isHost ? 3 : 0)) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(L("Room code")).font(.flick(size: 12)).foregroundStyle(.white.opacity(0.55))
                        Text(verbatim: code).font(.flick(size: 18, weight: .semibold).monospacedDigit())
                    }
                    Spacer(minLength: 0)
                    #if !os(tvOS)
                    // tvOS has no pasteboard to copy to.
                    FlickButton(L("Copy"), icon: "doc.on.doc", size: .sm) { app.copyRoomCode(code) }
                    #endif
                }
                ParticipantsList(room: room)
                HostControls(room: room)
                if let note = Self.guestNote(room) {
                    Text(note).font(.flick(size: 12)).lineSpacing(3).foregroundStyle(.white.opacity(0.55))
                }
                FlickButton(L("Leave Room"), icon: "rectangle.portrait.and.arrow.right", variant: .danger, size: .sm) {
                    Task { await app.watch.leave() }
                }
                .takesRemoteFocusOnAppear()
                .tvFocusSection()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension AppModel {
    /// Puts a room code on the pasteboard; a failure is a toast with its code.
    func copyRoomCode(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(text, forType: .string) {
            show(L("Room code copied"))
        } else {
            show(FlickCode.uiClipboard.tag(L("Couldn't copy the code")))
        }
        #elseif os(iOS)
        UIPasteboard.general.string = text
        show(L("Room code copied"))
        #else
        show(FlickCode.uiClipboard.tag(L("Couldn't copy the code")))
        #endif
    }
}
