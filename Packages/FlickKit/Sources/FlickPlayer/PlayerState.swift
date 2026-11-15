import FlickCore

// Player state exposed to the UI. Port of `DESK/crates/player/src/state.rs`
// (Phase, LiveStats, Chapter, PlayerSnapshot) and `LiveTiming` from `lib.rs`.
// `LiveStats` is engine-neutral: mpv's `video-params` / `audio-params` nodes
// become typed values that AVPlayer can fill too.

public enum Phase: String, Hashable, Codable, Sendable {
    case idle, loading, playing, paused, buffering, ended, error
}

public struct Chapter: Hashable, Codable, Sendable {
    public var title: String?
    public var startMs: Int

    public init(title: String? = nil, startMs: Int) {
        self.title = title
        self.startMs = startMs
    }
}

/// One effective engine option applied for the current file, as text
/// (Technical Details). Auth headers are shown `<redacted>`.
public struct AppliedOption: Hashable, Codable, Sendable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

public struct PlayerSnapshot: Hashable, Codable, Sendable {
    public var phase: Phase = .idle
    public var item: ItemRef?
    public var positionMs = 0
    public var durationMs: Int?
    public var bufferedMs: Int?
    public var volume = 0.0
    public var muted = false
    public var tracks: [Track] = []
    public var chapters: [Chapter] = []
    public var decision: PlaybackDecision?
    /// The engine playing the title (the desktop's `presenter`).
    public var engine: EngineKind?
    /// Effective engine properties applied for this file (Technical Details).
    public var appliedOptions: [AppliedOption] = []
    public var error: String?

    public init() {}
}

/// Picture parameters as the engine measures them (mpv's `video-params` /
/// `video-target-params`, AVPlayer's track format).
public struct VideoParams: Hashable, Codable, Sendable {
    public var width: Int?
    public var height: Int?
    public var pixelFormat: String?
    public var primaries: String?
    /// Transfer function (`pq`, `hlg`, `bt.1886`…).
    public var gamma: String?

    public init(width: Int? = nil, height: Int? = nil, pixelFormat: String? = nil, primaries: String? = nil, gamma: String? = nil) {
        self.width = width
        self.height = height
        self.pixelFormat = pixelFormat
        self.primaries = primaries
        self.gamma = gamma
    }
}

/// Audio parameters as the engine measures them (mpv's `audio-params` /
/// `audio-out-params`).
public struct AudioParams: Hashable, Codable, Sendable {
    public var format: String?
    /// Channel layout (`stereo`, `5.1`…).
    public var channels: String?
    public var sampleRate: Int?

    public init(format: String? = nil, channels: String? = nil, sampleRate: Int? = nil) {
        self.format = format
        self.channels = channels
        self.sampleRate = sampleRate
    }
}

/// What the engine is *actually* doing (vs. what the decision planned).
public struct LiveStats: Hashable, Codable, Sendable {
    public var hwdec: String?
    public var videoIn: VideoParams?
    public var videoOut: VideoParams?
    public var audioIn: AudioParams?
    public var audioOut: AudioParams?
    public var currentAO: String?
    public var containerFPS: Double?
    public var displayFPS: Double?
    public var droppedFrames: Int?
    public var decoderDroppedFrames: Int?
    public var avsync: Double?
    public var videoBitrate: Double?
    public var audioBitrate: Double?

    public init(hwdec: String? = nil, videoIn: VideoParams? = nil, videoOut: VideoParams? = nil, audioIn: AudioParams? = nil, audioOut: AudioParams? = nil, currentAO: String? = nil, containerFPS: Double? = nil, displayFPS: Double? = nil, droppedFrames: Int? = nil, decoderDroppedFrames: Int? = nil, avsync: Double? = nil, videoBitrate: Double? = nil, audioBitrate: Double? = nil) {
        self.hwdec = hwdec
        self.videoIn = videoIn
        self.videoOut = videoOut
        self.audioIn = audioIn
        self.audioOut = audioOut
        self.currentAO = currentAO
        self.containerFPS = containerFPS
        self.displayFPS = displayFPS
        self.droppedFrames = droppedFrames
        self.decoderDroppedFrames = decoderDroppedFrames
        self.avsync = avsync
        self.videoBitrate = videoBitrate
        self.audioBitrate = audioBitrate
    }
}

/// Playback timing read live from the engine, for the watch-together sync
/// (the snapshot position is throttled, too coarse to measure drift).
public struct LiveTiming: Hashable, Codable, Sendable {
    public var positionSecs: Double
    public var speed: Double
    public var paused: Bool
    /// Stalled waiting for data (not a user pause).
    public var buffering: Bool
    /// When `positionSecs` was observed, on the monotonic uptime clock
    /// (`DispatchTime.now().uptimeNanoseconds`). The mpv engine answers from
    /// values it observed (it never reads libmpv on the main thread, R-T10-1).
    /// A consumer measuring drift ages the position only while it advances,
    /// `!paused && !buffering`, by `(now - capturedAt) × speed`; otherwise
    /// `positionSecs` stands as is. `nil` when the engine read the position at
    /// call time.
    public var capturedAt: UInt64?

    public init(positionSecs: Double, speed: Double = 1, paused: Bool = false, buffering: Bool = false, capturedAt: UInt64? = nil) {
        self.positionSecs = positionSecs
        self.speed = speed
        self.paused = paused
        self.buffering = buffering
        self.capturedAt = capturedAt
    }
}
