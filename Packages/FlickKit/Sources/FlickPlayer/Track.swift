// Tracks as the engine sees them. Port of the types of
// `DESK/crates/player/src/tracks.rs`; `mpv_id` becomes `engineID`.

public enum TrackType: String, Hashable, Codable, Sendable, CaseIterable {
    case video, audio, sub

    /// mpv property selecting a track of this type.
    public var mpvProperty: String {
        switch self {
        case .video: "vid"
        case .audio: "aid"
        case .sub: "sid"
        }
    }
}

/// A track as the engine sees it, enriched for the UI.
public struct Track: Hashable, Codable, Sendable {
    public var kind: TrackType
    /// The engine's own id: mpv's per-type track id (from 1), or the
    /// `AVMediaSelectionOption` index on AVPlayer (D22).
    public var engineID: Int
    /// Container stream index (provider numbering), if embedded.
    public var streamIndex: Int?
    public var externalURL: String?
    public var title: String?
    public var language: String?
    public var codec: String?
    public var channels: Int?
    public var `default`: Bool
    public var forced: Bool
    public var selected: Bool
    public var width: Int?
    public var height: Int?

    public init(kind: TrackType, engineID: Int, streamIndex: Int? = nil, externalURL: String? = nil, title: String? = nil, language: String? = nil, codec: String? = nil, channels: Int? = nil, default isDefault: Bool = false, forced: Bool = false, selected: Bool = false, width: Int? = nil, height: Int? = nil) {
        self.kind = kind
        self.engineID = engineID
        self.streamIndex = streamIndex
        self.externalURL = externalURL
        self.title = title
        self.language = language
        self.codec = codec
        self.channels = channels
        self.default = isDefault
        self.forced = forced
        self.selected = selected
        self.width = width
        self.height = height
    }
}
