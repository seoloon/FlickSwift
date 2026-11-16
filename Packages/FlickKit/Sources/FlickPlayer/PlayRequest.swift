import FlickCore
import FlickPlayback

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

    public init(item: ItemRef, sourceID: String? = nil, startMs: Int? = nil, audio: TrackRequest = .auto, subtitle: TrackRequest = .auto, silent: Bool = false) {
        self.item = item
        self.sourceID = sourceID
        self.startMs = startMs
        self.audio = audio
        self.subtitle = subtitle
        self.silent = silent
    }
}
