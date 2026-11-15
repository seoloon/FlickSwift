import Foundation
import FlickCore

/// Display formatting, ported from `ui/src/lib/format.ts`.
enum Format {
    /// "1 h 32" / "44 min"; empty when unknown.
    static func runtime(ms: Int?) -> String {
        guard let ms, ms > 0 else { return "" }
        let m = Int((Double(ms) / 60_000).rounded())
        let h = m / 60
        return h > 0 ? L("\(h) h \(String(format: "%02d", m % 60))") : L("\(m) min")
    }

    /// Player clock: "10:24", "1:02:05".
    static func clock(ms: Int) -> String {
        let total = max(0, ms / 1000)
        let (h, m, s) = (total / 3600, (total % 3600) / 60, total % 60)
        let mm = h > 0 ? String(format: "%02d", m) : String(m)
        return "\(h > 0 ? "\(h):" : "")\(mm):\(String(format: "%02d", s))"
    }

    /// Wall-clock time at which `leftMs` of playback started now would end,
    /// with a two-digit hour as on the desktop ("09:05 PM", "21:05").
    static func endTime(leftMs: Int, now: Date = Date(), locale: Locale = .autoupdatingCurrent,
                        timeZone: TimeZone = .autoupdatingCurrent) -> String {
        endDate(leftMs: leftMs, now: now)
            .formatted(Date.FormatStyle(locale: locale, timeZone: timeZone).hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits))
    }

    /// The moment `leftMs` of playback started at `now` would end.
    static func endDate(leftMs: Int, now: Date = Date()) -> Date {
        now.addingTimeInterval(Double(max(0, leftMs)) / 1000)
    }

    /// "1 h 20 left", empty under a minute.
    static func remaining(_ item: MediaItem) -> String {
        let left = (item.runtimeMs ?? 0) - item.user.positionMs
        return left > 60_000 ? L("\(runtime(ms: left)) left") : ""
    }

    /// Watched fraction in `0...1`, `0` when unknown.
    static func progress(_ item: MediaItem) -> Double {
        let rt = item.runtimeMs ?? 0
        return rt > 0 && item.user.positionMs > 0 ? min(1, Double(item.user.positionMs) / Double(rt)) : 0
    }

    /// "S1 E4", "Season 2", or empty.
    static func episodeLabel(_ item: MediaItem) -> String {
        guard let e = item.episode else { return "" }
        if let s = e.seasonNumber, let n = e.episodeNumber { return L("S\(s) E\(n)") }
        if let s = e.seasonNumber { return L("Season \(s)") }
        return ""
    }

    static func videoCodec(_ c: VideoCodec) -> String {
        if case .other(let s) = c { return s.uppercased() }
        return c.label
    }

    static func audioCodec(_ c: AudioCodec) -> String {
        switch c {
        case .aac: "AAC"
        case .ac3: "Dolby Digital"
        case .eac3: "Dolby Digital+"
        case .dts: "DTS"
        case .dtsHD: "DTS-HD"
        case .trueHD: "TrueHD"
        case .flac: "FLAC"
        case .alac: "ALAC"
        case .opus: "Opus"
        case .vorbis: "Vorbis"
        case .mp3: "MP3"
        case .pcm: "PCM"
        case .other(let s): s.uppercased()
        }
    }

    static func channels(_ n: Int) -> String {
        switch n {
        case 1: L("Mono")
        case 2: L("Stereo")
        case 6: "5.1"
        case 7: "6.1"
        case 8: "7.1"
        default: L("\(n) ch")
        }
    }

    /// Resolution class by size (the desktop scale, with no 1440p step).
    static func resolution(width w: Int, height h: Int) -> String {
        if w >= 7000 { return "8K" }
        if w >= 3200 || h >= 2000 { return "4K" }
        if w >= 1700 || h >= 1000 { return "1080p" }
        if w >= 1100 || h >= 700 { return "720p" }
        return "SD"
    }

    /// Technical badges from *server metadata*: never claims what the file lacks.
    static func badges(_ source: MediaSource?) -> [String] {
        guard let source else { return [] }
        var out: [String] = []
        if let v = source.primaryVideo {
            out.append(resolution(width: v.width, height: v.height))
            switch v.range {
            case .dolbyVision: out.append("Dolby Vision")
            case .hdr10: out.append("HDR10")
            case .hdr10Plus: out.append("HDR10+")
            case .hlg: out.append("HLG")
            case .sdr, .unknown: break
            }
        }
        if let a = source.defaultAudio {
            switch a.spatial {
            case .dolbyAtmos: out.append("Atmos")
            case .dtsX: out.append("DTS:X")
            case nil: break
            }
            out.append(channels(a.channels))
        }
        return out
    }

    /// "40.0 Mb/s" / "640 kb/s"; empty when unknown or zero.
    static func bitrate(bps: Int?) -> String {
        guard let bps, bps > 0 else { return "" }
        return bps >= 1_000_000
            ? String(format: "%.1f Mb/s", Double(bps) / 1e6)
            : "\(Int((Double(bps) / 1e3).rounded())) kb/s"
    }
}
