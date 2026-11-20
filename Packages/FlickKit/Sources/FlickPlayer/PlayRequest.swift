import Foundation
import FlickCore
import FlickPlayback

/// Who started the title on the app's one session (D8): each player screen
/// has its own, and every start it asks for carries it (relaunches,
/// fallbacks, purpose switches and episode switches keep it). The session
/// belongs to the last one (`PlayerSession.owner`), so two windows on the
/// same title never both think they own it.
public struct PlaybackOwner: Hashable, Sendable {
    private let id = UUID()

    public init() {}
}

/// What to play. Port of `PlayRequest` in `DESK/crates/player/src/lib.rs`;
/// the item is required here (the desktop's "There is nothing to play."
/// cannot happen).
public struct PlayRequest: Hashable, Sendable {
    public var item: ItemRef
    /// A specific version; `nil` plays the first offer.
    public var sourceID: String?
    public var startMs: Int?
    public var audio: TrackRequest
    public var subtitle: TrackRequest
    /// Prerolls: played, never reported to the server.
    public var silent: Bool
    /// The title starts paused (a paused title moved to another purpose:
    /// Picture in Picture, AirPlay). Otherwise a title always starts playing,
    /// reloads included (R-T18-4).
    public var startPaused: Bool

    public init(item: ItemRef, sourceID: String? = nil, startMs: Int? = nil, audio: TrackRequest = .auto, subtitle: TrackRequest = .auto, silent: Bool = false, startPaused: Bool = false) {
        self.item = item
        self.sourceID = sourceID
        self.startMs = startMs
        self.audio = audio
        self.subtitle = subtitle
        self.silent = silent
        self.startPaused = startPaused
    }
}
