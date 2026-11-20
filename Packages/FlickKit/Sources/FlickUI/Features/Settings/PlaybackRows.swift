import SwiftUI
import FlickCore

/// Settings › Playback, word for word from `Settings.tsx` (`LanguageDefaults`,
/// the Quality and Behaviour groups), plus the Apple engine choice (D4).
struct PlaybackRows: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        LanguageRows()
        SettingsGroup(L("Quality")) {
            SelectRow(L("Network limit"),
                      hint: L("Network: heavier files are converted by the server to this bitrate, at the resolution shown. Original keeps Direct Play. Also in the player's menu."),
                      selection: $app.settings.playback.maxBitrate, options: Self.bitrates(current: app.settings.playback.maxBitrate))
            ToggleRow(L("Allow Direct Stream"), hint: L("Let the server repackage files it will not send as-is."),
                      isOn: $app.settings.playback.allowDirectStream)
            ToggleRow(L("Allow server transcoding"), hint: L("When off, files this device cannot play are refused instead of converted."),
                      isOn: $app.settings.playback.allowTranscode)
            SelectRow(L("Without a graphics decoder"), hint: Self.withoutDecoderHint,
                      selection: $app.settings.playback.transcodeWithoutHwdecMinHeight, options: [
                          Choice(nil, L("Decode on the processor")),
                          Choice(2160, L("Transcode 4K on the server")),
                          Choice(1080, L("Transcode 1080p+ on the server")),
                      ])
        }
        SettingsGroup(L("Behaviour")) {
            SelectRow(L("Resume"), selection: $app.settings.playback.resume, options: [
                Choice(.ask, L("Ask")), Choice(.resume, L("Always resume")), Choice(.startOver, L("Always start over")),
            ])
            // D13: the player is always full screen on iPhone, iPad and Apple TV.
            if OSKind.current == .macOS {
                ToggleRow(L("Fullscreen on play"), hint: L("Go fullscreen whenever a playback starts."), isOn: $app.settings.playback.fullscreenOnPlay)
            }
            ToggleRow(L("Play next episode automatically"), isOn: $app.settings.playback.autoplayNext)
            SliderRow(L("Countdown"), value: $app.settings.playback.autoplayCountdownSecs.double, in: 3...30, step: 1) { "\(Int($0)) s" }
                .disabled(!app.settings.playback.autoplayNext)
            SelectRow(L("Intros and recaps"), hint: L("Needs markers from the server (Plex, or Jellyfin with a segment plugin)."),
                      selection: $app.settings.playback.skipIntro, options: Self.skipModes)
            SelectRow(L("Credits"), hint: L("Shows on the last episode and on movies. With a next episode, the Up next card appears instead."),
                      selection: $app.settings.playback.skipCredits, options: Self.skipModes)
        }
        SettingsGroup(L("Engine")) {
            SelectRow(L("Player engine"),
                      hint: L("Automatic uses the system player when it plays a file better: Dolby Vision, Atmos, Picture in Picture, AirPlay."),
                      selection: $app.settings.playback.playerEngine, options: [
                          Choice(.automatic, L("Automatic")), Choice(.alwaysMPV, L("Always mpv")),
                      ])
        }
    }

    /// `QUALITY_TIERS` as `qualityText`; a cap from an older file stays shown.
    static func bitrates(current: Int?) -> [Choice<Int?>] {
        var tiers = Quality.tiers
        if !tiers.contains(where: { $0.bitrate == current }) { tiers.append(Quality.tier(for: current)) }
        return tiers.map { Choice($0.bitrate, Quality.text($0)) }
    }

    static var skipModes: [Choice<SkipMode>] {
        [Choice(.button, L("Show a skip button")), Choice(.auto, L("Skip automatically")), Choice(.off, L("Never"))]
    }

    /// The desktop's hint on macOS; elsewhere "this device" (as R-T13-2).
    static var withoutDecoderHint: String {
        #if os(macOS)
        L("What to do when this computer would decode a stream on the processor.")
        #else
        L("What to do when this device would decode a stream on the processor.")
        #endif
    }
}

/// The Languages group (`LanguageDefaults`).
private struct LanguageRows: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let s = app.settings.subtitles
        let value = LanguageDefaults.subtitleValue(s)
        SettingsGroup(L("Languages"), content: {
            SelectRow(L("Default audio"), selection: Binding(
                get: { LanguageDefaults.audioValue(app.settings.playback) },
                set: { LanguageDefaults.chooseAudio($0, in: &app.settings.playback) }
            ), options: [Choice("", L("Original"))] + LanguageDefaults.languages)
            SelectRow(L("Default subtitles"), hint: value == "forced" ? L("Only signs and foreign dialogue.") : nil, selection: Binding(
                get: { LanguageDefaults.subtitleValue(app.settings.subtitles) },
                set: { LanguageDefaults.choose($0, in: &app.settings.subtitles) }
            ), options: [Choice("off", L("Off")), Choice("forced", L("Forced only"))] + LanguageDefaults.languages)
            ToggleRow(L("Only when audio differs"), hint: LanguageDefaults.onlyWhenHint(s), isOn: Binding(
                get: { LanguageDefaults.onlyWhenAudioDiffers(app.settings.subtitles) },
                set: { LanguageDefaults.setOnlyWhenAudioDiffers($0, in: &app.settings.subtitles) }
            ))
            .disabled(!LanguageDefaults.hasLanguage(s))
        }, note: {
            Text(L("Used when a title offers the language; otherwise the file's own default track plays. You can always switch in the player."))
        })
    }
}

/// Default audio and subtitle languages. Subtitles map onto the engine's
/// modes: a language with "only when audio differs" is `smart` (subtitles
/// appear when the audio is in another language), without it `always`.
enum LanguageDefaults {
    /// Languages the engine matches against file tags (ISO 639-1/2, see
    /// `TrackSelection.sameLanguage`).
    static let codes = ["fr", "en", "de", "es", "it", "pt", "nl", "ru", "ja", "ko", "zh"]

    /// Each language named in its own language (`nativeName`).
    static var languages: [Choice<String>] { codes.map { Choice($0, nativeName($0)) } }

    static func nativeName(_ code: String) -> String {
        let locale = Locale(identifier: code)
        guard let name = locale.localizedString(forLanguageCode: code), let first = name.first else { return code.uppercased() }
        return String(first).uppercased(with: locale) + name.dropFirst()
    }

    /// The *Default subtitles* row: `off`, `forced` (Forced only, or a mode
    /// without a language) or the language.
    static func subtitleValue(_ s: SubtitleSettings) -> String {
        if s.mode == .off { return "off" }
        guard s.mode != .forcedOnly, let language = s.languages.first else { return "forced" }
        return language
    }

    static func hasLanguage(_ s: SubtitleSettings) -> Bool {
        let value = subtitleValue(s)
        return value != "off" && value != "forced"
    }

    static func choose(_ value: String, in s: inout SubtitleSettings) {
        switch value {
        case "off": s.mode = .off
        case "forced": s.mode = .forcedOnly
        default:
            // Keep "only when audio differs" as it was; on by default.
            if s.mode != .always { s.mode = .smart }
            s.languages = [value]
        }
    }

    static func onlyWhenAudioDiffers(_ s: SubtitleSettings) -> Bool {
        hasLanguage(s) && s.mode == .smart
    }

    static func setOnlyWhenAudioDiffers(_ on: Bool, in s: inout SubtitleSettings) {
        s.mode = on ? .smart : .always
    }

    static func onlyWhenHint(_ s: SubtitleSettings) -> String {
        guard hasLanguage(s), let code = s.languages.first else { return L("Choose a subtitle language first.") }
        let name = nativeName(code)
        return L("Hide \(name) subtitles when the audio is already in \(name).")
    }

    static func audioValue(_ p: PlaybackSettings) -> String { p.preferredAudioLanguages.first ?? "" }

    static func chooseAudio(_ value: String, in p: inout PlaybackSettings) {
        p.preferredAudioLanguages = value.isEmpty ? [] : [value]
    }
}

extension Binding where Value == Int {
    /// A whole-number setting on a slider.
    var double: Binding<Double> {
        Binding<Double>(get: { Double(wrappedValue) }, set: { wrappedValue = Int($0.rounded()) })
    }
}
