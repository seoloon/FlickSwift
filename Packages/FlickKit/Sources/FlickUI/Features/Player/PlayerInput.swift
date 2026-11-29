import FlickPlayer

/// A key or remote button, as the player reads it: the actions of
/// `DESK/ui/src/nav/input.ts` (Space and the play / pause button, arrows and
/// swipes, Return and select, Escape and Menu, and a game controller's
/// through `InputRouter`). The media keys
/// (`MediaPlayPause`, `MediaFastForward`, `MediaRewind`) come through the
/// system's command center instead, with the lock screen and Control
/// Center (`NowPlaying`).
enum PlayerKey: Hashable, Sendable {
    case playPause
    case activate
    case back
    case move(Direction)

    typealias Direction = InputAction.Direction
}

/// What the screen does after a key.
enum PlayerKeyResult: Equatable, Sendable {
    /// Not the player's: focus navigation takes it.
    case ignored
    case handled
    /// Handled, and focus goes back to the timeline.
    case focusTimeline
    /// Handled (the Episodes panel closed): focus goes to its button.
    case focusEpisodes
    /// tvOS: up from the timeline, focus goes to Play / Pause above it.
    case focusTransport
}

extension PlayerModel {
    /// The keyboard / remote model of the desktop's player (`onAction` in
    /// `PlayerView.tsx`). Every key shows the controls. With them hidden,
    /// left / right seek at once and select pauses, and any other move only
    /// shows them: the first press never lands on a button nobody sees. On
    /// the timeline (focused by default), left / right step 10 s, select
    /// pauses and up opens the menu, unless a Skip button or Up Next sits
    /// above it (up then goes to them). Back closes an open panel (the Episodes
    /// panel gives focus to its button), else leaves full screen (Escape on
    /// macOS), else leaves the player. In the mini player (macOS) only the
    /// transport answers, and Back returns to the full player.
    ///
    /// tvOS: a swipe's preview playhead (`scrub`) takes select (seek there)
    /// and Back (drop it) before anything else. Down on the timeline opens
    /// the info panel, which stands in for the menu: up from the timeline
    /// puts focus on Play / Pause above it (said, not left to the focus
    /// engine, which did not get there), unless a Skip button or Up Next shows.
    func handle(_ key: PlayerKey, onTimeline: Bool) -> PlayerKeyResult {
        // One Siri Remote press may also reach the command center (R-T21a-1).
        if key == .playPause && !nowPlaying.inAppPlayPause() { return .handled }
        if miniPlayer { return handleInMiniPlayer(key) }
        let wasHidden = !chrome
        poke()
        if let preview = scrub {
            // A finger that only drifted while clicking is no swipe: drop the
            // preview and let the click act as usual (±10 s, play / pause).
            let drifted = abs(preview.targetMs - preview.originMs) < PlaybackFlow.seekStepMs
            if drifted, key == .activate || key == .move(.left) || key == .move(.right) {
                cancelScrub()
            } else {
                switch key {
                case .activate: commitScrub(); return .handled
                case .back: cancelScrub(); return .handled
                // A sideways swipe may also come as a move: it never seeks on its own.
                case .move(.left), .move(.right): return .handled
                default: break
                }
            }
        }
        // Back closes the room card first; Play / Pause always passes.
        if shownPanel != nil {
            switch key {
            case .back: roomPanel = nil; return .focusTimeline
            case .playPause: togglePause(); return .handled
            default: return .ignored
            }
        }
        if episodesOpen {
            switch key {
            case .back: episodesOpen = false; return .focusEpisodes
            case .playPause: togglePause(); return .handled
            default: return .ignored
            }
        }
        if infoPanelOpen {
            // Back on a page of the Playback tab returns to its list.
            if menuPage != .root && key == .back {
                menuPage = .root
                return .handled
            }
            switch key {
            case .back: infoPanelOpen = false; return .focusTimeline
            case .playPause: togglePause(); return .handled
            default: return .ignored
            }
        }
        if menuOpen {
            // Back or Left on a page returns to the root, on the row it came from.
            if menuPage != .root && (key == .back || key == .move(.left)) {
                menuPage = .root
                return .handled
            }
            switch key {
            case .back: menuOpen = false; return .focusTimeline
            case .playPause: togglePause(); return .handled
            default: return .ignored
            }
        }
        switch key {
        case .playPause:
            togglePause()
            return .handled
        case .move(let direction):
            if (wasHidden || onTimeline) && (direction == .left || direction == .right) {
                seek(by: direction == .left ? -PlaybackFlow.seekStepMs : PlaybackFlow.seekStepMs)
                return wasHidden ? .focusTimeline : .handled
            }
            if wasHidden { return .focusTimeline }
            #if os(tvOS)
            if onTimeline && direction == .down {
                infoPanelOpen = true
                return .handled
            }
            if onTimeline && direction == .up {
                if skipButtonVisible || nextUpVisible { return .ignored }
                return .focusTransport
            }
            #else
            if onTimeline && direction == .up {
                // A Skip button or Up Next sits above the timeline: up goes
                // there (focus navigation). Otherwise up is the menu's shortcut.
                if skipButtonVisible || nextUpVisible { return .ignored }
                menuOpen = true
                return .handled
            }
            #endif
            return .ignored
        case .activate:
            guard wasHidden || onTimeline else { return .ignored }
            togglePause()
            return .handled
        case .back:
            // In Flick Frame, Back leaves the player, as on the desktop.
            if fullscreen && !inFrame {
                fullscreen = false
                return .handled
            }
            leave()
            return .handled
        }
    }

    /// The desktop's keys in Picture in Picture: play / pause and select
    /// pause, left / right step, Back returns to the full player.
    private func handleInMiniPlayer(_ key: PlayerKey) -> PlayerKeyResult {
        switch key {
        case .playPause, .activate:
            togglePause()
        case .move(.left):
            seek(by: -PlaybackFlow.seekStepMs)
        case .move(.right):
            seek(by: PlaybackFlow.seekStepMs)
        case .back:
            exitMiniPlayer()
            return .focusTimeline
        case .move:
            return .ignored
        }
        return .handled
    }
}
