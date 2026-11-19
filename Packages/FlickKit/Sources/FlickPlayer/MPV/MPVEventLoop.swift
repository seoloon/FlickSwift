import Foundation
import Synchronization
import os
import FlickCore
import FlickNet

/// Why a file stopped playing. Port of `EndReason` in `DESK/crates/mpv/src/event.rs`.
enum MPVEndReason: Sendable, Equatable {
    case eof, stop, quit, error, redirect, unknown
}

/// One libmpv event, decoded. Port of `Event` in `DESK/crates/mpv/src/event.rs`;
/// `videoReconfig` carries the stream's `video-params/gamma` and the VO's
/// frame shape (`video-out-params`, for `MPVResizeSync`), both read with it.
enum MPVRawEvent: Sendable, Equatable {
    case shutdown
    case log(prefix: String, level: String, text: String)
    /// `entryID`: the playlist entry now loading (`mpv_event_start_file`).
    case startFile(entryID: Int? = nil)
    case fileLoaded
    case endFile(reason: MPVEndReason, error: String?)
    case videoReconfig(gamma: String?, shape: MPVResizeSync.Shape? = nil)
    case audioReconfig
    case playbackRestart
    case propertyChange(name: String, value: MPVNode)
    /// `result`: the command's result node (`loadfile`: `playlist_entry_id`).
    case commandReply(id: UInt64, error: String?, result: MPVNode = .none)
    case setPropertyReply(id: UInt64, error: String?)
    case getPropertyReply(id: UInt64, name: String, value: MPVNode?, error: String?)
    case other(String)
}

/// Where the loop reads events from: `MPVHandle`, or a scripted source in tests.
protocol MPVEventSource: AnyObject, Sendable {
    /// The next queued event without waiting; `nil` once the queue is empty.
    func nextEvent() -> MPVRawEvent?
}

/// Converts libmpv events into `EngineEvent`s and keeps the live caches.
/// Port of the event thread of `DESK/crates/player/src/engine.rs`.
///
/// It runs on the engine's serial queue, which mpv's wakeup callback feeds:
/// each wakeup drains every queued event (`mpv_wait_event(0)`). `time-pos`
/// and `demuxer-cache-time` reach the session at most every 250 ms
/// (`POSITION_INTERVAL`), and a `playback-restart` (after a seek) lets the
/// next ones through at once; the live timing keeps every value.
///
/// mpv reports a file's own properties (`duration`, `track-list`,
/// `chapter-list`) as it opens it, often before `file-loaded`: the loop holds
/// the latest of each and sends them right after `.fileLoaded`, so the
/// session always sees the file loaded first (then its duration, tracks and
/// chapters), whatever mpv's order.
///
/// External subtitles belong to the `loadfile` that brought them: they are
/// keyed by its reply, then by the playlist entry the reply names, and handed
/// out (`takeLoadedSubtitles`) at the `file-loaded` of that entry only. A
/// title replaced before it loads never receives the next title's subtitles.
///
/// `@unchecked Sendable`: its state is only touched on the engine's queue.
final class MPVEventLoop: @unchecked Sendable {
    static let positionInterval = Duration.milliseconds(250)

    /// The desktop's `OBSERVED` (only what the session reacts to), plus
    /// `speed` for the live timing. Diagnostics are read on demand (`MPVStats`).
    static let observed = [
        "time-pos", "duration", "pause", "paused-for-cache", "eof-reached", "volume", "mute",
        "track-list", "demuxer-cache-time", "hwdec-current", "chapter-list", "speed",
    ]

    let live: MPVLiveState
    /// Auth header values (and the tokens inside them) of the current title,
    /// masked in every log line on top of `Redact.tokens`.
    var secrets: [String] = []

    private let now: @Sendable () -> ContinuousClock.Instant
    private let log = Logger(subsystem: "com.seoloon.flick", category: "mpv")
    private var lastPosition: ContinuousClock.Instant?
    private var lastCache: ContinuousClock.Instant?
    private var endReached = false
    /// Between `file-loaded` and the file's end.
    private var fileOpen = false
    /// The file's properties seen before `file-loaded`, sent after it.
    private var held: (duration: EngineEvent?, tracks: EngineEvent?, chapters: EngineEvent?) = (nil, nil, nil)
    private var shutDown = false
    private var nextReplyID: UInt64 = 1
    /// What each asynchronous request was, for its reply (already redacted).
    private var requests: [UInt64: (label: String, isLoad: Bool)] = [:]
    /// External subtitles of a `loadfile` waiting for its reply.
    private var subtitlesByReply: [UInt64: [ExternalSubtitle]] = [:]
    /// External subtitles of a playlist entry waiting for its `file-loaded`.
    private var subtitlesByEntry: [Int: [ExternalSubtitle]] = [:]
    /// The entry of the last `start-file`.
    private var currentEntry: Int?
    /// What the last `file-loaded` brought, until taken.
    private var loadedSubtitles: [ExternalSubtitle] = []

    init(live: MPVLiveState, now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) {
        self.live = live
        self.now = now
    }

    /// A reply id for an asynchronous request; its failure is logged with
    /// `label`, and a failed `loadfile` (`isLoad`) also ends the file.
    /// `subtitles`: the external subtitles of that `loadfile`.
    func register(_ label: String, isLoad: Bool = false, subtitles: [ExternalSubtitle] = []) -> UInt64 {
        let id = nextReplyID
        nextReplyID += 1
        requests[id] = (redact(label), isLoad)
        if isLoad && !subtitles.isEmpty { subtitlesByReply[id] = subtitles }
        return id
    }

    /// The external subtitles of the file that just loaded (once).
    func takeLoadedSubtitles() -> [ExternalSubtitle] {
        defer { loadedSubtitles = [] }
        return loadedSubtitles
    }

    /// Forgets every pending external subtitle (`stop`, shutdown).
    func dropPendingSubtitles() {
        subtitlesByReply = [:]
        subtitlesByEntry = [:]
        loadedSubtitles = []
    }

    /// Converts every queued event; `raw` sees each one first (the worker's
    /// resize sync reads `videoReconfig`).
    func drain(_ source: any MPVEventSource, raw: (MPVRawEvent) -> Void = { _ in }, emit: (EngineEvent) -> Void) {
        while let event = source.nextEvent() {
            raw(event)
            for converted in convert(event) { emit(converted) }
        }
    }

    func convert(_ raw: MPVRawEvent) -> [EngineEvent] {
        switch raw {
        case .shutdown:
            guard !shutDown else { return [] }
            shutDown = true
            live.update { $0.loaded = false }
            return [.shutdown]
        case let .log(prefix, level, text):
            let line = redact(String(text.reversed().drop(while: \.isWhitespace).reversed()))
            if level == "error" || level == "fatal" {
                log.error("\(prefix, privacy: .public): \(line, privacy: .public)")
            } else {
                log.warning("\(prefix, privacy: .public): \(line, privacy: .public)")
            }
            return prefix == "ao" && line.hasPrefix("Failed to initialize audio driver") ? [.audioOutputFailed(line)] : []
        case .startFile(let entry):
            currentEntry = entry
            // Entry ids only grow: older entries will never load.
            if let entry { subtitlesByEntry = subtitlesByEntry.filter { $0.key >= entry } }
            endReached = false
            closeFile()
            lastPosition = nil
            lastCache = nil
            live.update {
                $0.loaded = false
                $0.position = nil
            }
            return []
        case .fileLoaded:
            endReached = false
            fileOpen = true
            live.update { $0.loaded = true }
            loadedSubtitles = currentEntry.flatMap { subtitlesByEntry.removeValue(forKey: $0) } ?? []
            let later = [held.duration, held.tracks, held.chapters].compactMap { $0 }
            held = (nil, nil, nil)
            return [.fileLoaded] + later
        case let .endFile(reason, error):
            closeFile()
            live.update {
                $0.loaded = false
                $0.position = nil
            }
            switch reason {
            case .error: return [.endFileError(error)]
            case .eof: return endOnce()
            case .stop, .quit, .redirect, .unknown: return []
            }
        case .videoReconfig(let gamma, _):
            return gamma.map { [.videoReconfig(gamma: $0)] } ?? []
        case .audioReconfig, .other:
            return []
        case .playbackRestart:
            lastPosition = nil
            lastCache = nil
            return [.playbackRestart]
        case let .propertyChange(name, value):
            return property(name, value)
        case let .commandReply(id, error, result):
            let subtitles = subtitlesByReply.removeValue(forKey: id)
            if error == nil, let subtitles, let entry = result["playlist_entry_id"]?.asInt {
                subtitlesByEntry[entry] = subtitles
            }
            return replied(id, error)
        case let .setPropertyReply(id, error):
            return replied(id, error)
        case let .getPropertyReply(id, name, value, _):
            if id == MPVStats.replyID { live.statsReply(name, value) }
            return []
        }
    }

    /// The end of an asynchronous request: a failure is logged, and a failed
    /// `loadfile` ends the file.
    private func replied(_ id: UInt64, _ error: String?) -> [EngineEvent] {
        guard let request = requests.removeValue(forKey: id), let error else { return [] }
        log.warning("\(request.label, privacy: .public) failed: \(self.redact(error), privacy: .public)")
        return request.isLoad ? [.endFileError(error)] : []
    }

    /// `text` with the current title's auth values and every URL token masked.
    func redact(_ text: String) -> String {
        var out = text
        for secret in secrets where !secret.isEmpty {
            out = out.replacingOccurrences(of: secret, with: "<redacted>")
        }
        return Redact.tokens(out)
    }

    /// What to mask for a set of auth headers: each value, and each token
    /// inside a value (Jellyfin's `…, Token="…"`).
    static func secrets(fromHeaders headers: [String: String]) -> [String] {
        var out: [String] = []
        for value in headers.values where !value.isEmpty {
            out.append(value)
            var rest = Substring(value)
            while let found = rest.range(of: "token=", options: .caseInsensitive) {
                let token = rest[found.upperBound...].drop { $0 == "\"" }.prefix { $0 != "\"" && $0 != "," && !$0.isWhitespace }
                if !token.isEmpty { out.append(String(token)) }
                rest = rest[found.upperBound...]
            }
        }
        // Longest first, so a value is masked whole before its token.
        return out.sorted { $0.count > $1.count }
    }

    // MARK: - Properties

    private func property(_ name: String, _ value: MPVNode) -> [EngineEvent] {
        switch name {
        case "time-pos":
            let secs = value.asDouble
            live.update {
                $0.position = secs
                $0.capturedAt = DispatchTime.now().uptimeNanoseconds
            }
            guard let secs, pass(&lastPosition) else { return [] }
            return [.position(ms: Self.ms(secs))]
        case "demuxer-cache-time":
            guard let secs = value.asDouble, pass(&lastCache) else { return [] }
            return [.buffered(ms: Self.ms(secs))]
        case "duration":
            guard let secs = value.asDouble else { return [] }
            return fileProperty(.duration(ms: Self.ms(secs)), into: \.duration)
        case "pause":
            guard let paused = value.asBool else { return [] }
            live.update { $0.paused = paused }
            return [.paused(paused)]
        case "paused-for-cache":
            guard let buffering = value.asBool else { return [] }
            live.update { $0.buffering = buffering }
            return [.buffering(buffering)]
        case "eof-reached":
            return value.asBool == true ? endOnce() : []
        case "volume":
            return value.asDouble.map { [.volume($0)] } ?? []
        case "mute":
            return value.asBool.map { [.muted($0)] } ?? []
        case "track-list":
            return fileProperty(.tracks(MPVTracks.parse(value)), into: \.tracks)
        case "chapter-list":
            let chapters = (value.asArray ?? []).map { c in
                Chapter(title: c["title"]?.asString, startMs: c["time"]?.asDouble.map(Self.ms) ?? 0)
            }
            return fileProperty(.chapters(chapters), into: \.chapters)
        case "hwdec-current":
            return value.asString.map { [.hwdec($0)] } ?? []
        case "speed":
            if let speed = value.asDouble { live.update { $0.speed = speed } }
            return []
        default:
            return []
        }
    }

    /// A file property: sent while the file is open, held (the latest wins) before.
    private func fileProperty(_ event: EngineEvent, into slot: WritableKeyPath<(duration: EngineEvent?, tracks: EngineEvent?, chapters: EngineEvent?), EngineEvent?>) -> [EngineEvent] {
        guard fileOpen else {
            held[keyPath: slot] = event
            return []
        }
        return [event]
    }

    private func closeFile() {
        fileOpen = false
        held = (nil, nil, nil)
    }

    /// `endReached` once per file (`eof-reached`, or an `end-file` at EOF
    /// when `keep-open` is overridden).
    private func endOnce() -> [EngineEvent] {
        guard !endReached else { return [] }
        endReached = true
        return [.endReached]
    }

    /// Whether a throttled value may go through now.
    private func pass(_ last: inout ContinuousClock.Instant?) -> Bool {
        let t = now()
        if let last, t - last < Self.positionInterval { return false }
        last = t
        return true
    }

    /// Seconds to milliseconds, never negative (the desktop's `ms`), rounded
    /// so that 1.26 s is 1260 ms despite binary floating point.
    static func ms(_ secs: Double) -> Int {
        Int((max(secs, 0) * 1000).rounded())
    }
}

/// What the main actor reads without calling libmpv: the live timing, the
/// last measured stats, and the core's state. Filled on the engine's queue,
/// read under a lock that is never held across a libmpv call (R-T10-1).
final class MPVLiveState: Sendable {
    struct State {
        var loaded = false
        var position: Double?
        var speed = 1.0
        var paused = false
        var buffering = false
        var capturedAt: UInt64?
        var stats = LiveStats()
        /// Replies still expected by the refresh in flight (0: none in flight).
        var statsPending = 0
        var statsValues: [String: MPVNode] = [:]
        var closed = false
        /// Why the core could not start, if it could not.
        var failure: String?
    }

    private let state = Mutex(State())

    func update<R: Sendable>(_ body: (inout State) -> R) -> R {
        state.withLock { body(&$0) }
    }

    /// The observed timing; `nil` without a loaded title.
    func timing() -> LiveTiming? {
        update { s in
            guard s.loaded, let position = s.position else { return nil }
            return LiveTiming(positionSecs: position, speed: s.speed, paused: s.paused, buffering: s.buffering, capturedAt: s.capturedAt)
        }
    }

    /// The cached stats, and whether the caller starts a refresh (none is in
    /// flight; one is then marked in flight).
    func beginStatsRead() -> (stats: LiveStats, refresh: Bool) {
        update { s in
            let refresh = s.statsPending == 0 && !s.closed
            if refresh {
                s.statsPending = MPVStats.properties.count
                s.statsValues = [:]
            }
            return (s.stats, refresh)
        }
    }

    /// One reply of the refresh; `nil` value: unavailable.
    func statsReply(_ name: String, _ value: MPVNode?) {
        update { s in
            guard s.statsPending > 0 else { return }
            if let value { s.statsValues[name] = value }
            s.statsPending -= 1
            if s.statsPending == 0 { s.stats = MPVStats.stats(s.statsValues) }
        }
    }

    /// `count` requests of the refresh could not be sent (or none at all).
    func statsRequestsFailed(_ count: Int) {
        update { s in
            guard s.statsPending > 0 else { return }
            s.statsPending = max(0, s.statsPending - count)
            if s.statsPending == 0 { s.stats = MPVStats.stats(s.statsValues) }
        }
    }
}

/// The properties behind `PlayerEngine.stats()`: those of `stats` in
/// `DESK/crates/player/src/lib.rs`, read with `mpv_get_property_async`.
enum MPVStats {
    /// Reply id of every stats read (other requests count up from 1).
    static let replyID = UInt64.max

    static let properties = [
        "hwdec-current", "video-params", "video-target-params", "audio-params", "audio-out-params",
        "current-ao", "container-fps", "estimated-display-fps", "display-fps", "frame-drop-count",
        "decoder-frame-drop-count", "avsync", "video-bitrate", "audio-bitrate",
    ]

    static func stats(_ v: [String: MPVNode]) -> LiveStats {
        LiveStats(
            hwdec: v["hwdec-current"]?.asString,
            videoIn: video(v["video-params"]),
            videoOut: video(v["video-target-params"]),
            audioIn: audio(v["audio-params"]),
            audioOut: audio(v["audio-out-params"]),
            currentAO: v["current-ao"]?.asString,
            containerFPS: v["container-fps"]?.asDouble,
            displayFPS: v["estimated-display-fps"]?.asDouble ?? v["display-fps"]?.asDouble,
            droppedFrames: v["frame-drop-count"]?.asInt,
            decoderDroppedFrames: v["decoder-frame-drop-count"]?.asInt,
            avsync: v["avsync"]?.asDouble,
            videoBitrate: v["video-bitrate"]?.asDouble,
            audioBitrate: v["audio-bitrate"]?.asDouble
        )
    }

    private static func video(_ n: MPVNode?) -> VideoParams? {
        guard let n, case .map = n else { return nil }
        return VideoParams(width: n["w"]?.asInt, height: n["h"]?.asInt, pixelFormat: n["pixelformat"]?.asString, primaries: n["primaries"]?.asString, gamma: n["gamma"]?.asString)
    }

    private static func audio(_ n: MPVNode?) -> AudioParams? {
        guard let n, case .map = n else { return nil }
        return AudioParams(format: n["format"]?.asString, channels: n["channels"]?.asString ?? n["hr-channels"]?.asString, sampleRate: n["samplerate"]?.asInt)
    }
}
