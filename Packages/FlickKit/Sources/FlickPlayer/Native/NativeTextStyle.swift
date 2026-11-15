import AVFoundation
import CoreMedia
import FlickCore

/// The subtitle settings as AVPlayer text styles, at best effort (D15).
/// `AVTextStyleRule` covers the font, bold, size, colour and background of
/// text subtitles (WebVTT, tx3g); the outline becomes a uniform character
/// edge. ASS styling does not exist on AVPlayer (those files stay on mpv, D3).
public enum NativeTextStyle {
    /// `kCMTextMarkupAttribute_*` attributes for `settings`. `pip` enlarges
    /// the text by `MPVOptions.pipSubtitleScale`, as on mpv.
    public static func attributes(_ settings: SubtitleSettings, pip: Bool) -> [String: Any] {
        var a: [String: Any] = [
            kCMTextMarkupAttribute_FontFamilyName as String: MPVOptions.subtitleFont(settings.fontFamily),
            kCMTextMarkupAttribute_BoldStyle as String: settings.bold,
            // Percent of the default size.
            kCMTextMarkupAttribute_RelativeFontSize as String: max(settings.scale, 0.1) * (pip ? MPVOptions.pipSubtitleScale : 1) * 100,
            kCMTextMarkupAttribute_ForegroundColorARGB as String: argb(settings.color, alpha: 1),
            // Transparent when the background is off, so the system's own
            // caption box does not show either.
            kCMTextMarkupAttribute_BackgroundColorARGB as String: argb(settings.background, alpha: min(max(settings.backgroundOpacity, 0), 1)),
            kCMTextMarkupAttribute_CharacterEdgeStyle as String: settings.outline > 0
                ? kCMTextMarkupCharacterEdgeStyle_Uniform as String
                : kCMTextMarkupCharacterEdgeStyle_DropShadow as String,
        ]
        // 100 = bottom (the default placement is left alone).
        if settings.position < 100 {
            a[kCMTextMarkupAttribute_OrthogonalLinePositionPercentageRelativeToWritingDirection as String] = Double(max(settings.position, 0))
        }
        return a
    }

    /// The rules to set on `AVPlayerItem.textStyleRules`.
    public static func rules(_ settings: SubtitleSettings, pip: Bool) -> [AVTextStyleRule] {
        AVTextStyleRule(textMarkupAttributes: attributes(settings, pip: pip)).map { [$0] } ?? []
    }

    /// `[alpha, red, green, blue]`, each 0…1, from `#rrggbb` (white when unreadable).
    static func argb(_ hex: String, alpha: Double) -> [Double] {
        let digits = hex.trimmingCharacters(in: .whitespaces).drop { $0 == "#" }
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return [alpha, 1, 1, 1] }
        func channel(_ shift: UInt32) -> Double { Double((value >> shift) & 0xFF) / 255 }
        return [alpha, channel(16), channel(8), channel(0)]
    }
}
