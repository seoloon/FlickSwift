import FlickCore

/// The rules of the playback flow around the picture: when the controls
/// hide, which marker offers a skip, when Up Next shows. Port of the
/// constants and the marker / next-episode logic of
/// `DESK/ui/src/features/player/PlayerView.tsx` (`HIDE_AFTER`, `SEEK_STEP`,
/// `NEXT_UP_WINDOW`, `SKIP_SHOWN`, `PREROLL_LOOKUP_MS`, `activeMarker`,
/// `skipMode`, `showNext`). Pure: `PlayerModel` (FlickUI) applies them.
public enum PlaybackFlow {
    /// The controls hide after this long of playback without input.
    public static let hideAfter = Duration.milliseconds(3500)
    /// Back / Forward 10 seconds, and left / right on the timeline.
    public static let seekStepMs = 10_000
    /// Up Next shows this long before the end when the title has no credits marker.
    public static let nextUpWindowMs = 30_000
    /// A Skip button stays up this long, then only comes back with the controls.
    public static let skipShown = Duration.seconds(12)
    /// How long the server gets to name the prerolls before the title starts anyway.
    public static let prerollLookup = Duration.seconds(3)

    /// The marker a Skip applies to at `positionMs`: an intro or a recap,
    /// or the credits when nothing follows (with a next episode, the credits
    /// are Up Next's job). Active from its start until one second before its end.
    public static func activeMarker(_ markers: [Marker], positionMs: Int, hasNext: Bool) -> Marker? {
        markers.first { m in
            (m.kind == .intro || m.kind == .recap || (m.kind == .credits && !hasNext)) && positionMs >= m.startMs && positionMs < m.endMs - 1000
        }
    }

    /// What *Credits* or *Intros and recaps* asks for `marker`; `.off` without one.
    public static func skipMode(for marker: Marker?, settings: Settings) -> SkipMode {
        guard let marker else { return .off }
        return marker.kind == .credits ? settings.playback.skipCredits : settings.playback.skipIntro
    }

    /// Whether the Up Next card shows: a next episode, not dismissed (View
    /// Credits), a known duration, the *Next episode* notification on, and
    /// the position at the credits marker, or 30 s before the end without one.
    public static func showsNextUp(positionMs: Int, durationMs: Int?, markers: [Marker], hasNext: Bool, dismissed: Bool, settings: Settings) -> Bool {
        guard hasNext, !dismissed, settings.notifications.nextEpisode, let start = nextUpStart(durationMs: durationMs, markers: markers) else { return false }
        return positionMs >= start
    }

    /// Where Up Next starts: the credits marker, else 30 s before the end;
    /// `nil` without a known duration. Leaving a title from there counts as
    /// watched (ruling R-T13-1), with or without a next episode.
    public static func nextUpStart(durationMs: Int?, markers: [Marker]) -> Int? {
        guard let duration = durationMs, duration > 0 else { return nil }
        return markers.first { $0.kind == .credits }?.startMs ?? duration - nextUpWindowMs
    }
}
