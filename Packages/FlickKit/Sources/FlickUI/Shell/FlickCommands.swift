#if os(macOS) || os(iOS)
import SwiftUI
import FlickPlayer
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The menu bar (macOS, and iPadOS's, where holding ⌘ lists the same keys):
/// Settings ⌘,, About Flick (macOS), Go, View › Toggle Sidebar and Flick
/// Frame, Playback and Help › Diagnostics. Every item acts on the active
/// window (`FocusedValues`), and is off without one. Installed by the app
/// (`FlickApp`); tvOS has no menu bar.
public struct FlickCommands: Commands {
    @FocusedValue(\.windowRouter) private var router
    @FocusedValue(\.playerModel) private var player
    @FocusedValue(\.textEditing) private var textEditing
    private let app = AppModel.shared

    public init() {}

    /// The router to navigate: none under "Who's watching?" (the shell is out
    /// of reach there) nor over a dialog that cannot be closed.
    private var window: Router? {
        guard let router, !app.showsPicker, router.dialog?.dismissible != false else { return nil }
        return router
    }

    private var playback: PlayerModel? {
        Shortcuts.playbackEnabled(playerOpen: player != nil, textEditing: textEditing ?? false) ? player : nil
    }

    public var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button(L("Settings…")) { window?.go(.settings(section: nil)) }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(window == nil)
        }
        #if os(macOS)
        CommandGroup(replacing: .appInfo) {
            Button(L("About Flick")) { Self.about() }
        }
        #endif
        CommandMenu(L("Go")) { go }
        CommandGroup(after: .sidebar) {
            Button(L("Toggle Sidebar")) { app.toggleSidebar(reduceMotion: Self.reduceMotion) }
                // iPadOS 26: its View › Show Sidebar has ⌃⌘S, and a key twice in the menu bar is an exception (crash at launch, 0.1.0 (7)).
                #if os(macOS)
                .keyboardShortcut("s", modifiers: [.control, .command])
                #endif
                .disabled(window == nil || !FrameMode.available || app.frame)
            // The desktop's Menu key, which Apple keyboards lack.
            Button(L("Flick Frame")) { Task { await AppModel.shared.toggleFrame() } }
                .keyboardShortcut("f", modifiers: [.shift, .command])
                .disabled(!FrameMode.available)
        }
        CommandMenu(L("Playback")) { playbackItems }
        CommandGroup(replacing: .help) {
            Button(L("Diagnostics")) { window?.go(.debug) }
                .disabled(window == nil)
        }
    }

    // MARK: Go

    @ViewBuilder private var go: some View {
        let entries = Shortcuts.goItems(app.navItems)
        ForEach(entries.indices, id: \.self) { i in
            let item = entries[i].0
            Button(item.label) { window?.go(item.route) }
                .keyboardShortcut(entries[i].1, modifiers: .command)
        }
        .disabled(window == nil || window?.player != nil)
        Button(L("Search")) { window?.go(.search) }
            // iPadOS 26: Edit › Find has ⌘F (see Toggle Sidebar).
            #if os(macOS)
            .keyboardShortcut("f", modifiers: .command)
            #endif
            .disabled(window == nil || window?.player != nil)
        Divider()
        // Escape stays in the window (`BackCommands`); the player reads its own Back.
        Button(L("Back")) { window?.back() }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(!(window.map { $0.player == nil && ($0.hasAppHistory || $0.dialog != nil) } ?? false))
    }

    // MARK: Playback

    @ViewBuilder private var playbackItems: some View {
        let model = playback
        Group {
            // Space already plays and pauses: no key shown.
            Button(L("Play/Pause")) { act { $0.togglePause() } }
            Button(L("Skip Back 10 Seconds")) { act { $0.seek(by: -PlaybackFlow.seekStepMs) } }
                .keyboardShortcut(.leftArrow, modifiers: .command)
            Button(L("Skip Forward 10 Seconds")) { act { $0.seek(by: PlaybackFlow.seekStepMs) } }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Divider()
            Button(L("Volume Up")) { act { Self.step($0, by: 10) } }
                .keyboardShortcut(.upArrow, modifiers: .command)
            Button(L("Volume Down")) { act { Self.step($0, by: -10) } }
                .keyboardShortcut(.downArrow, modifiers: .command)
            Divider()
            Button(L("Next Episode")) { act { $0.playNext() } }
                .keyboardShortcut(.rightArrow, modifiers: [.shift, .command])
                .disabled(model.map { $0.next == nil || !$0.canPick } ?? true)
            #if os(macOS)
            Button(L("Mini Player")) { act { $0.pictureInPicture() } }
                .keyboardShortcut("p", modifiers: [.option, .command])
                .disabled(model?.miniPlayer ?? true)
            #endif
            subtitles(model)
        }
        .disabled(model == nil)
    }

    /// The server's subtitle streams of the version playing, as the player's menu lists them.
    @ViewBuilder private func subtitles(_ model: PlayerModel?) -> some View {
        let streams = model?.subtitleStreams ?? []
        Picker(L("Subtitles"), selection: Binding(get: { model?.subtitleStream }, set: { index in act { $0.pickSubtitle(streamIndex: index) } })) {
            Text(L("Off")).tag(Int?.none)
            ForEach(streams, id: \.index) { stream in
                let label = PlayerMenu.label(stream)
                Text(verbatim: label.detail.isEmpty ? label.title : "\(label.title) · \(label.detail)").tag(Optional(stream.index))
            }
        }
    }

    /// The player shows its controls, as for its own keys, then acts.
    private func act(_ action: (PlayerModel) -> Void) {
        guard let model = playback else { return }
        model.poke()
        action(model)
    }

    /// ±10 on the bar's 0–100, from what it shows (0 while muted).
    private static func step(_ model: PlayerModel, by delta: Int) {
        guard let snapshot = model.snapshot else { return }
        let shown = snapshot.muted ? 0 : Int(snapshot.volume.rounded())
        model.setVolume(min(100, max(0, shown + delta)))
    }

    private static var reduceMotion: Bool {
        #if os(macOS)
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        #else
        UIAccessibility.isReduceMotionEnabled
        #endif
    }

    #if os(macOS)
    /// The standard panel, with the version, the credits and where the licences are.
    private static func about() {
        let credits = [
            "\(L("Developed by")) Seoloon",
            "\(L("Published by")) Maxime CHEMIN",
            L("Licences: Settings › Advanced"),
        ].joined(separator: "\n")
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let text = NSAttributedString(string: credits, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
        ])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: text])
    }
    #endif
}
#endif
