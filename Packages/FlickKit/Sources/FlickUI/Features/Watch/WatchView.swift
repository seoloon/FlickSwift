import SwiftUI
import FlickCore
import FlickServer
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Watch together: create or join a room, then follow it. The room is owned
/// by `WatchHub`; this screen only shows it and sends actions, so leaving the
/// screen never leaves the room. Port of `Watch.tsx`.
struct WatchView: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @Environment(\.metrics) private var metrics

    private var room: RoomState? {
        #if DEBUG
        if WatchDemo.isOn { return WatchDemo.room }
        #endif
        return app.watch.room
    }

    private var status: WatchStatus {
        #if DEBUG
        if WatchDemo.isOn { return WatchStatus(available: true, configured: true, inRoom: true) }
        #endif
        return app.watch.status
    }

    /// The status was read once; until then "not set up" would be a guess.
    private var known: Bool {
        #if DEBUG
        if WatchDemo.isOn { return true }
        #endif
        return app.watch.statusLoaded
    }

    var body: some View {
        if room == nil, !known {
            ScreenScroll { CenteredSpinner() }
        } else if room == nil, !status.configured {
            ScreenScroll {
                EmptyState(L("Watch together"),
                           icon: { Image(systemName: "person.2").font(.flick(size: 56)).foregroundStyle(.white.opacity(0.7)) },
                           message: { Text(L("Watch the same title at the same time as friends, each from their own server. Add the address of your Flick Server in Settings to turn it on.")) },
                           actions: { FlickButton(L("Set Up"), variant: .primary) { router.go(.settings(section: "flickserver", tab: "watch")) } })
                    .padding(.top, metrics.pageTop)
            }
        } else {
            Page {
                if let room {
                    RoomScreen(room: room)
                } else {
                    PageHeader(L("Watch Together"), lead: L("Everyone plays from their own server, in sync."))
                    if !status.available {
                        Notice(tone: .warn) { Text(WatchEvents.noticeText(status.message ?? .unavailable)) }
                    }
                    Lobby()
                }
            }
        }
    }
}

/// Two panels side by side where they fit, stacked otherwise.
private struct Panels<A: View, B: View>: View {
    @ViewBuilder var first: A
    @ViewBuilder var second: B

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) {
                first.frame(minWidth: 360.ui)
                second.frame(minWidth: 360.ui)
            }
            VStack(alignment: .leading, spacing: 24) { first; second }
        }
    }
}

private struct Lobby: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var code = ""
    @State private var hostOnly = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Panels {
                Panel(L("Create a room")) {
                    Text(L("You become the host and choose what everyone watches. Friends join with the code, and each plays the title from their own server."))
                        .font(.flick(size: 15)).lineSpacing(4).foregroundStyle(Theme.mutedForeground)
                    ToggleRow(L("Only I control playback"), hint: L("Others can still chat and leave."), isOn: $hostOnly)
                    FlickButton(L("Create Room"), icon: "person.2", variant: .primary, size: .lg, action: create)
                        .disabled(busy)
                        .takesRemoteFocusOnAppear()
                        .tvFocusSection()
                }
            } second: {
                Panel(L("Join a room")) {
                    FlickTextField(L("Room code"), text: $code, prompt: "ABCD-1234-WXYZ", onSubmit: join)
                    HStack(spacing: 12) {
                        FlickButton(L("Join"), variant: .primary, size: .lg, action: join)
                            .disabled(busy || code.trimmingCharacters(in: .whitespaces).isEmpty)
                        FlickButton(L("Cancel"), variant: .ghost, size: .lg) { router.goBack() }
                    }
                    .tvFocusSection()
                }
            }
            if let error { Notice(tone: .error) { Text(error) } }
        }
    }

    private func create() { run { () async throws(FlickError) in try await app.watch.create(hostOnly: hostOnly) } }

    private func join() {
        guard !code.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        run { () async throws(FlickError) in try await app.watch.join(code) }
    }

    private func run(_ action: @escaping @MainActor () async throws(FlickError) -> Void) {
        busy = true
        error = nil
        Task {
            do throws(FlickError) { try await action() } catch { self.error = error.message }
            busy = false
        }
    }
}

private struct RoomScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    var room: RoomState
    @State private var chat = false

    private var code: String { room.shareCode.isEmpty ? room.roomID : room.shareCode }

    var body: some View {
        let hub = app.watch
        VStack(alignment: .leading, spacing: 32) {
            PageHeader(code, lead: L("Share this code. Everyone watches from their own server."), monospacedTitle: true) {
                if let pill = RoomParts.connectionLabel(room.connection) { Pill(pill.text, tone: pill.warn ? .warn : .plain) }
                #if !os(tvOS)
                // tvOS has no pasteboard to copy to.
                FlickButton(L("Copy Code"), icon: "doc.on.doc") { copy() }
                #endif
                FlickButton(L("Leave"), icon: "rectangle.portrait.and.arrow.right", variant: .danger) { Task { await hub.leave() } }
            }
            .tvFocusRow()

            Panels {
                Panel(L("Participants")) { ParticipantsList(room: room) }
            } second: {
                Panel(L("Now playing")) { nowPlaying }
            }
            if HostControls.visible(room) {
                Panel(L("Room settings")) { HostControls(room: room) }
            }
            if room.chatEnabled {
                if chat {
                    Panel(L("Chat")) { ChatView(room: room) }
                } else {
                    FlickButton(chatTitle(hub.unread), icon: "bubble.left") { chat = true }.tvFocusRow()
                }
            }
        }
        // The player covers this screen without always unmounting it: close the
        // chat here so it does not count as read (and hide the banner) for the whole film.
        .onChange(of: router.player != nil) { _, playing in if playing { chat = false } }
    }

    @ViewBuilder private var nowPlaying: some View {
        if let media = room.media {
            Text(verbatim: media.title ?? L("Shared title")).font(.flick(size: 20, weight: .semibold))
            FlickButton(L("Open Player"), icon: "play.rectangle") {
                app.roomAct { () throws(FlickError) in try app.watch.resyncMedia() }
            }
            .tvFocusSection()
        } else {
            Text(L("Nothing yet.")).foregroundStyle(Theme.mutedForeground)
        }
        Text(room.isHost
             ? L("Open any movie or episode and press Play, or use Watch Together on its page, to share it with the room.")
             : L("Only the host can choose what the room watches."))
            .font(.flick(size: 14)).lineSpacing(4).foregroundStyle(Theme.mutedForeground)
        if !room.isHost, room.controlMode == .hostOnly {
            Text(L("Only the host controls playback in this room.")).font(.flick(size: 14)).foregroundStyle(Theme.mutedForeground)
        }
    }

    /// "Chat", with what is unread, else how many messages there are.
    private func chatTitle(_ unread: Int) -> String {
        let n = unread > 0 ? unread : room.chat.count
        return n > 0 ? L("Chat (\(n))") : L("Chat")
    }

    private func copy() { app.copyRoomCode(code) }
}

#if DEBUG
/// `-FlickDemoWatch`: a room without a server (captures).
enum WatchDemo {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-FlickDemoWatch") }

    static var room: RoomState {
        // `-FlickShowcase`: the catalogue's people and title.
        let cast = ShowcaseCatalog.current?.watchRoom ?? (names: ["Alice Martin", "Bob", "Cy"], title: "Arrival")
        var room = RoomState(roomID: "R", shareCode: "K7QM-4D2X-9PLA", you: "bob")
        room.hostID = "alice"
        room.participants = [
            Participant(participantID: "alice", displayName: cast.names[0], isHost: true),
            Participant(participantID: "bob", displayName: cast.names[1]),
            Participant(participantID: "cy", displayName: cast.names[2], presence: .reconnecting),
        ]
        room.media = MediaRef(provider: .jellyfin, serverID: "s", mediaID: "m", mediaType: .movie, title: cast.title)
        room.chatEnabled = true
        room.connection = .connected
        room.chat = [ChatMessage(id: 1, senderID: "alice", senderName: cast.names[0], text: "Ready when you are.",
                                 timestamp: Date().timeIntervalSince1970 * 1000)]
        return room
    }
}
#endif
