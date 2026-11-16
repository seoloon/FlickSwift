import Testing
import FlickCore
import FlickPlayer

// `PlaybackFlow`: the marker and Up Next rules of
// `DESK/ui/src/features/player/PlayerView.tsx` (`activeMarker`, `skipMode`,
// `showNext`) and its numbers.
@Suite struct PlaybackFlowTests {
    private let intro = Marker(kind: .intro, startMs: 10_000, endMs: 40_000)
    private let recap = Marker(kind: .recap, startMs: 0, endMs: 8_000)
    private let credits = Marker(kind: .credits, startMs: 1_700_000, endMs: 1_790_000)

    @Test func theDesktopNumbers() {
        #expect(PlaybackFlow.hideAfter == .milliseconds(3500))
        #expect(PlaybackFlow.seekStepMs == 10_000)
        #expect(PlaybackFlow.nextUpWindowMs == 30_000)
        #expect(PlaybackFlow.skipShown == .seconds(12))
        #expect(PlaybackFlow.prerollLookup == .seconds(3))
    }

    /// With a next episode, the credits are Up Next's job: the skip button
    /// is for the last episode and for movies.
    @Test func creditsSkipOnlyWithoutANextEpisode() {
        let markers = [recap, intro, credits]
        #expect(PlaybackFlow.activeMarker(markers, positionMs: 1_750_000, hasNext: true) == nil)
        #expect(PlaybackFlow.activeMarker(markers, positionMs: 1_750_000, hasNext: false) == credits)
        #expect(PlaybackFlow.activeMarker(markers, positionMs: 20_000, hasNext: true) == intro, "intros skip either way")
        #expect(PlaybackFlow.activeMarker(markers, positionMs: 2_000, hasNext: true) == recap)
        let others = [Marker(kind: .preview, startMs: 0, endMs: 60_000), Marker(kind: .commercial, startMs: 0, endMs: 60_000)]
        #expect(PlaybackFlow.activeMarker(others, positionMs: 30_000, hasNext: false) == nil, "previews and commercials have no button")

        var settings = Settings()
        settings.playback.skipIntro = .auto
        settings.playback.skipCredits = .off
        #expect(PlaybackFlow.skipMode(for: credits, settings: settings) == .off)
        #expect(PlaybackFlow.skipMode(for: intro, settings: settings) == .auto)
        #expect(PlaybackFlow.skipMode(for: recap, settings: settings) == .auto, "recaps follow Intros and recaps")
        #expect(PlaybackFlow.skipMode(for: nil, settings: settings) == .off)
    }

    /// Active from its start until one second before its end.
    @Test func markerEndsOneSecondEarly() {
        #expect(PlaybackFlow.activeMarker([intro], positionMs: 9_999, hasNext: false) == nil)
        #expect(PlaybackFlow.activeMarker([intro], positionMs: 10_000, hasNext: false) == intro)
        #expect(PlaybackFlow.activeMarker([intro], positionMs: 38_999, hasNext: false) == intro)
        #expect(PlaybackFlow.activeMarker([intro], positionMs: 39_000, hasNext: false) == nil)
    }

    @Test func nextUpShowsAtCreditsOrThirtySecondsBeforeTheEnd() {
        let settings = Settings()
        func shows(_ pos: Int, markers: [Marker] = [], duration: Int? = 1_800_000, next: Bool = true, dismissed: Bool = false) -> Bool {
            PlaybackFlow.showsNextUp(positionMs: pos, durationMs: duration, markers: markers, hasNext: next, dismissed: dismissed, settings: settings)
        }
        #expect(!shows(1_769_999))
        #expect(shows(1_770_000), "30 s before the end")
        #expect(shows(1_700_000, markers: [credits]), "or as soon as the credits start")
        #expect(!shows(1_699_999, markers: [credits]))
        let lateCredits = Marker(kind: .credits, startMs: 1_790_000, endMs: 1_800_000)
        #expect(!shows(1_775_000, markers: [intro, lateCredits]), "a credits marker replaces the 30 s window")
        #expect(!shows(1_790_000, next: false), "nothing to play next")
        #expect(!shows(1_790_000, dismissed: true), "View Credits closed it")
        #expect(!shows(1_790_000, duration: nil), "no duration yet")
        #expect(!shows(10_000, duration: 0))
        #expect(PlaybackFlow.nextUpStart(durationMs: 1_800_000, markers: []) == 1_770_000)
        #expect(PlaybackFlow.nextUpStart(durationMs: 1_800_000, markers: [intro, credits]) == 1_700_000)
        #expect(PlaybackFlow.nextUpStart(durationMs: nil, markers: [credits]) == nil)
    }

    @Test func nextUpRespectsTheNotificationSetting() {
        var settings = Settings()
        settings.notifications.nextEpisode = false
        #expect(!PlaybackFlow.showsNextUp(positionMs: 1_790_000, durationMs: 1_800_000, markers: [], hasNext: true, dismissed: false, settings: settings))
        settings.notifications.nextEpisode = true
        #expect(PlaybackFlow.showsNextUp(positionMs: 1_790_000, durationMs: 1_800_000, markers: [], hasNext: true, dismissed: false, settings: settings))
    }
}
