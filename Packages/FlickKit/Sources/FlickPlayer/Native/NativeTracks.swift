import AVFoundation
import FlickCore
import FlickPlayback

/// Mapping between provider streams and AVPlayer's media selection options
/// (D22). AVPlayer does not expose container indexes: a server stream is
/// matched to an option by its rank among the streams of the same type, then
/// by language when the rank's language disagrees. `Track.engineID` is the
/// option's index in its `AVMediaSelectionGroup` (or in the asset's tracks of
/// that type when the asset has no group, a single-track file).
public enum NativeTracks {
    /// What the matching reads from an `AVMediaSelectionOption` (or an
    /// `AVAssetTrack` when the asset has no selection group).
    public struct Option: Hashable, Sendable {
        /// BCP 47 / ISO 639 tag; `nil` or `und` when unknown.
        public var language: String?
        /// The option's display name, used only for an unmatched option.
        public var title: String?
        public var forced: Bool
        public var selected: Bool

        public init(language: String?, title: String? = nil, forced: Bool = false, selected: Bool = false) {
            self.language = language
            self.title = title
            self.forced = forced
            self.selected = selected
        }

        /// An option of a media selection group; `selected` when it is the
        /// group's current choice.
        public init(_ option: AVMediaSelectionOption, selected: Bool) {
            self.init(
                language: option.extendedLanguageTag ?? option.locale?.language.languageCode?.identifier,
                title: option.displayName,
                forced: option.hasMediaCharacteristic(.containsOnlyForcedSubtitles),
                selected: selected
            )
        }
    }

    /// Tracks for the media selection options of one type, in option order.
    public static func match(streams: MediaSource, options: [AVMediaSelectionOption], kind: TrackType, selected: AVMediaSelectionOption? = nil) -> [Track] {
        match(streams: streams, options: options.map { Option($0, selected: $0 == selected) }, kind: kind)
    }

    /// Tracks for `options` (index = engine id), matched to the server's
    /// embedded streams of `kind`: by rank when the language agrees (or one
    /// side does not say), else the first unused stream in the option's
    /// language, else no stream (`streamIndex == nil`).
    public static func match(streams: MediaSource, options: [Option], kind: TrackType) -> [Track] {
        let candidates = Self.candidates(streams, kind)
        var used = Set<Int>()
        return options.enumerated().map { rank, option in
            var match: Candidate?
            if rank < candidates.count, !used.contains(rank), compatible(candidates[rank].language, option.language) {
                match = candidates[rank]
                used.insert(rank)
            } else if let language = known(option.language),
                      let i = candidates.indices.first(where: { !used.contains($0) && known(candidates[$0].language).map { TrackSelection.sameLanguage($0, language) } == true }) {
                match = candidates[i]
                used.insert(i)
            }
            return Track(
                kind: kind,
                engineID: rank,
                streamIndex: match?.index,
                // The container's title, as mpv shows it; the option's own
                // name only for a stream the server did not list.
                title: match.map(\.title) ?? option.title,
                language: known(option.language) ?? match?.language,
                codec: match?.codec,
                channels: match?.channels,
                default: match?.isDefault ?? false,
                forced: option.forced || match?.forced == true,
                selected: option.selected
            )
        }
    }

    // MARK: - Server streams

    private struct Candidate {
        var index: Int
        var language: String?
        var title: String?
        var codec: String?
        var channels: Int?
        var isDefault: Bool
        var forced: Bool
    }

    /// Embedded streams of `kind` in container order (external subtitle
    /// files are never options of the asset).
    private static func candidates(_ source: MediaSource, _ kind: TrackType) -> [Candidate] {
        switch kind {
        case .video:
            source.video.sorted { $0.index < $1.index }.map {
                Candidate(index: $0.index, language: nil, title: $0.title, codec: codecName($0.codec), channels: nil, isDefault: $0.isDefault, forced: false)
            }
        case .audio:
            source.audio.sorted { $0.index < $1.index }.map {
                Candidate(index: $0.index, language: $0.language, title: $0.title, codec: codecName($0.codec), channels: $0.channels, isDefault: $0.isDefault, forced: false)
            }
        case .sub:
            source.subtitles.filter { !$0.external }.sorted { $0.index < $1.index }.map {
                Candidate(index: $0.index, language: $0.language, title: $0.title, codec: $0.format.rawValue, channels: nil, isDefault: $0.isDefault, forced: $0.forced)
            }
        }
    }

    /// A language that says something (`und` and empty say nothing).
    private static func known(_ language: String?) -> String? {
        guard let language, !language.isEmpty, language.lowercased() != "und" else { return nil }
        return language
    }

    private static func compatible(_ a: String?, _ b: String?) -> Bool {
        guard let a = known(a), let b = known(b) else { return true }
        return TrackSelection.sameLanguage(a, b)
    }

    /// FFmpeg-style names, as mpv reports them in `track-list`.
    private static func codecName(_ codec: VideoCodec) -> String {
        switch codec {
        case .h264: "h264"
        case .hevc: "hevc"
        case .av1: "av1"
        case .vp9: "vp9"
        case .vp8: "vp8"
        case .mpeg2: "mpeg2video"
        case .mpeg4: "mpeg4"
        case .vc1: "vc1"
        case .other(let s): s
        }
    }

    private static func codecName(_ codec: FlickCore.AudioCodec) -> String {
        switch codec {
        case .aac: "aac"
        case .ac3: "ac3"
        case .eac3: "eac3"
        case .dts, .dtsHD: "dts"
        case .trueHD: "truehd"
        case .flac: "flac"
        case .alac: "alac"
        case .opus: "opus"
        case .vorbis: "vorbis"
        case .mp3: "mp3"
        case .pcm: "pcm"
        case .other(let s): s
        }
    }
}
