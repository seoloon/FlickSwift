import SwiftUI
import FlickCore

/// Settings › Subtitles, word for word from `Settings.tsx`: the preview,
/// then the look of plain-text subtitles. The default language lives in
/// Playback, with the default audio.
struct SubtitleRows: View {
    /// Opens another section (*Default subtitle language* → Playback).
    var open: (SettingsSection) -> Void
    @Environment(AppModel.self) private var app

    private static func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }

    var body: some View {
        @Bindable var app = app
        SubtitlePreview(subtitles: app.settings.subtitles)
        SettingsGroup(content: {
            LinkRow(L("Default subtitle language"), hint: L("Chosen in Playback, with the default audio.")) { open(.playback) }
            SelectRow(L("Font"), selection: $app.settings.subtitles.fontFamily, options: SubtitleFonts.options(
                families: SubtitleFonts.families(os: .current, installed: OSKind.current == .macOS ? SubtitleFonts.installedFamilies : []),
                current: app.settings.subtitles.fontFamily
            ))
            ToggleRow(L("Bold"), isOn: $app.settings.subtitles.bold)
            SliderRow(L("Size"), value: $app.settings.subtitles.scale, in: 0.6...2, step: 0.05, format: Self.percent)
            SelectRow(L("Colour"), selection: $app.settings.subtitles.color, options: Self.colours(current: app.settings.subtitles.color))
            SliderRow(L("Background"), value: $app.settings.subtitles.backgroundOpacity, in: 0...1, step: 0.05) {
                $0 == 0 ? L("None") : Self.percent($0)
            }
            SliderRow(L("Outline"), value: $app.settings.subtitles.outline, in: 0...6, step: 0.5)
            SliderRow(L("Position"), value: $app.settings.subtitles.position.double, in: 50...100, step: 1) { "\(Int($0)) %" }
            ToggleRow(L("Apply to styled subtitles"), hint: L("Override the look of ASS/SSA subtitles too."), isOn: $app.settings.subtitles.overrideASS)
        }, note: {
            Text(L("Applies to plain-text subtitles (SRT, WebVTT). Picture-based subtitles (Blu-ray, DVD) are shown as authored."))
        })
    }

    /// White, Yellow, Pale blue; a colour from the settings file stays shown.
    static func colours(current: String) -> [Choice<String>] {
        var options = [Choice("#ffffff", L("White")), Choice("#ffe066", L("Yellow")), Choice("#cfe8ff", L("Pale blue"))]
        if !options.contains(where: { $0.value == current }) { options.append(Choice(current, current)) }
        return options
    }
}
