import Foundation
import FlickCore

// Default track selection. Port of `DESK/crates/playback/src/tracks.rs`.

/// Which track the user asked for. JSON like the desktop: `{"type":"auto"}`,
/// `{"type":"off"}`, `{"type":"index","index":3}`.
public enum TrackRequest: Hashable, Codable, Sendable {
    /// Let the engine choose from preferences and file defaults.
    case auto
    case off
    case index(Int)

    private enum CodingKeys: String, CodingKey { case type, index }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "auto": self = .auto
        case "off": self = .off
        case "index": self = .index(try c.decode(Int.self, forKey: .index))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown track request `\(other)`")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .auto: try c.encode("auto", forKey: .type)
        case .off: try c.encode("off", forKey: .type)
        case .index(let i):
            try c.encode("index", forKey: .type)
            try c.encode(i, forKey: .index)
        }
    }
}

public enum TrackSelection {
    /// Normalises ISO 639-1/639-2 codes so "fr", "fre" and "fra" compare equal.
    public static func sameLanguage(_ a: String, _ b: String) -> Bool {
        func norm(_ s: String) -> String {
            let s = asciiLowercased(s)
            switch s {
            case "fre", "fra": return "fr"
            case "eng": return "en"
            case "ger", "deu": return "de"
            case "spa": return "es"
            case "ita": return "it"
            case "jpn": return "ja"
            case "por": return "pt"
            case "dut", "nld": return "nl"
            case "chi", "zho": return "zh"
            case "kor": return "ko"
            case "rus": return "ru"
            default:
                return s.split(omittingEmptySubsequences: false) { $0 == "-" || $0 == "_" }.first.map(String.init) ?? ""
            }
        }
        return norm(a) == norm(b)
    }

    /// `original`: the language the title was made in, used when no preferred
    /// language is set ("Original"): the file's first track is often a dub.
    public static func selectAudio(_ source: MediaSource, request: TrackRequest, languages: [String], original: String?) -> AudioStream? {
        let languages = languages.isEmpty ? (original.map { [$0] } ?? []) : languages
        func key(_ a: AudioStream) -> (Int, Int) { (a.isDefault ? 1 : 0, a.channels) }
        switch request {
        case .off:
            return nil
        case .index(let i):
            return source.audio.first { $0.index == i } ?? source.defaultAudio
        case .auto:
            for lang in languages {
                // Prefer the richest non-commentary track in the preferred language.
                let candidates = source.audio.filter { a in
                    !a.isCommentary && a.language.map { sameLanguage($0, lang) } == true
                }
                // Rust's `max_by_key` keeps the last of equal maxima.
                let best = candidates.reduce(nil as AudioStream?) { best, a in
                    guard let best else { return a }
                    return key(a) >= key(best) ? a : best
                }
                if let best { return best }
            }
            return source.defaultAudio
        }
    }

    /// A subtitle that only covers signs or foreign-language lines. Many files
    /// say so in the title only ("French Forced", "Signs & Songs") without the
    /// forced flag, and picking one of those as the full subtitles leaves most
    /// dialogue untranslated.
    public static func isPartial(_ s: SubtitleStream) -> Bool {
        let markers = ["forced", "forcé", "forzad", "forzat", "erzwungen", "signs", "songs"]
        guard !s.forced else { return true }
        guard let title = s.title?.lowercased() else { return false }
        return markers.contains { title.contains($0) }
    }

    public static func selectSubtitle(_ source: MediaSource, request: TrackRequest, prefs: SubtitleSettings, audio: AudioStream?) -> SubtitleStream? {
        switch request {
        case .off:
            return nil
        case .index(let i):
            return source.subtitles.first { $0.index == i }
        case .auto:
            let audioLang = audio?.language
            func inLang(_ s: SubtitleStream, _ lang: String) -> Bool {
                s.language.map { sameLanguage($0, lang) } == true
            }
            // A flagged forced track beats one recognised by its title only.
            // (`min_by_key`, like `min(by:)`, keeps the first of equal minima.)
            func forcedForAudio() -> SubtitleStream? {
                source.subtitles
                    .filter { s in isPartial(s) && (audioLang.map { inLang(s, $0) } ?? true) }
                    .min { $0.forced && !$1.forced }
            }
            // Full subtitles only: never a partial track, whatever its flags.
            // The file's default comes first, then plain over SDH.
            func fullInPrefs() -> SubtitleStream? {
                func key(_ s: SubtitleStream) -> (Int, Int) { (s.isDefault ? 0 : 1, s.hearingImpaired ? 1 : 0) }
                for lang in prefs.languages {
                    if let s = source.subtitles.filter({ !isPartial($0) && inLang($0, lang) }).min(by: { key($0) < key($1) }) {
                        return s
                    }
                }
                return nil
            }
            switch prefs.mode {
            case .off:
                return nil
            case .forcedOnly:
                return forcedForAudio()
            case .always:
                return fullInPrefs() ?? forcedForAudio()
            case .smart:
                let audioIsPreferred = audioLang.map { al in
                    prefs.languages.isEmpty || prefs.languages.contains { sameLanguage($0, al) }
                } ?? false
                return audioIsPreferred ? forcedForAudio() : (fullInPrefs() ?? forcedForAudio())
            }
        }
    }

    /// Rust's `to_ascii_lowercase`: only A–Z change.
    private static func asciiLowercased(_ s: String) -> String {
        String(decoding: s.utf8.map { (65...90).contains($0) ? $0 + 32 : $0 }, as: UTF8.self)
    }
}
