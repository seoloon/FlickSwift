import SwiftUI
import FlickCore

/// A still frame with a subtitle drawn from the current settings. Port of
/// `SubtitlePreview` in `Settings.tsx`: SwiftUI stands in for libass (same
/// family, weight, colour, relative size, edge and box), close enough to
/// judge a change without starting a video. Every change redraws it at once.
struct SubtitlePreview: View {
    var subtitles: SubtitleSettings
    @State private var width: CGFloat = 0

    /// mpv measures in lines of a 720-line frame; the frame is 21:9, so one
    /// of those units is (9 / 21 / 720) of the width.
    struct Metrics: Equatable {
        var width: Double
        var scale: Double
        var position: Int
        var outline: Double

        var height: Double { width * 9 / 21 }
        func unit(_ v: Double) -> Double { height * v / 720 }
        /// An ASS font size is the font's full line height (≈ 1.15 em for sans faces).
        var fontSize: Double { unit(40 * scale / 1.15) }
        /// `sub-pos` 100 is the bottom, above mpv's 22-unit margin.
        var bottom: Double { height * Double(100 - position) / 100 + unit(22) }
        var edge: Double { unit(outline) }
    }

    private var metrics: Metrics {
        Metrics(width: Double(width), scale: subtitles.scale, position: subtitles.position, outline: subtitles.outline)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Color.clear
            .aspectRatio(21 / 9, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .background { Self.backdrop }
            .overlay(alignment: .bottom) {
                if width > 0 {
                    caption
                        .padding(.horizontal, 24)
                        .padding(.bottom, metrics.bottom)
                }
            }
            .clipShape(shape)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .accessibilityHidden(true)
    }

    /// The desktop's gradients: a cool light at the top left, a warm one at
    /// the bottom right, over a dark ramp.
    private static var backdrop: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                LinearGradient(colors: [hex("#1b2027"), hex("#0d0f12")], startPoint: .top, endPoint: .bottom)
                // `radial-gradient(120% 90% at 30% 20%, #3b4a5c, transparent 60%)`
                EllipticalGradient(colors: [hex("#3b4a5c"), hex("#3b4a5c").opacity(0)], endRadiusFraction: 0.6)
                    .frame(width: w * 2.4, height: h * 1.8)
                    .position(x: w * 0.3, y: h * 0.2)
                // `radial-gradient(90% 80% at 85% 80%, #6b4a2e, transparent 60%)`
                EllipticalGradient(colors: [hex("#6b4a2e"), hex("#6b4a2e").opacity(0)], endRadiusFraction: 0.6)
                    .frame(width: w * 1.8, height: h * 1.6)
                    .position(x: w * 0.85, y: h * 0.8)
            }
        }
    }

    private var caption: some View {
        let m = metrics
        let family = subtitles.fontFamily.isEmpty ? SubtitleFonts.defaultFont : subtitles.fontFamily
        let font = Font.custom(family, fixedSize: m.fontSize).weight(subtitles.bold ? .bold : .regular)
        let box = subtitles.backgroundOpacity > 0
        let text = Text(L("We'll find her before nightfall,\nand then we all go home."))
            .font(font)
            .multilineTextAlignment(.center)
            .lineSpacing(m.fontSize * 0.15 * 0.5)
        return ZStack {
            // An outer edge of `outline` units: the text drawn around itself
            // in black (SwiftUI has no text stroke), under the fill.
            if !box && m.edge > 0 {
                ForEach(0..<8, id: \.self) { i in
                    let angle = Double(i) * .pi / 4
                    text.foregroundStyle(.black)
                        .offset(x: cos(angle) * m.edge, y: sin(angle) * m.edge)
                }
            }
            text.foregroundStyle(Self.hex(subtitles.color))
        }
        .padding(.vertical, box ? m.fontSize * 0.05 : 0)
        .padding(.horizontal, box ? m.fontSize * 0.3 : 0)
        .background {
            if box { Self.hex(subtitles.background).opacity(subtitles.backgroundOpacity) }
        }
        .shadow(color: .black.opacity(box ? 0 : 0.55), radius: m.unit(1.5) / 2, x: m.unit(1.2), y: m.unit(1.2))
    }

    /// `#rrggbb` (the settings' colours); anything else is white.
    static func hex(_ value: String) -> Color {
        let digits = value.hasPrefix("#") ? String(value.dropFirst()) : value
        guard digits.count == 6, let rgb = UInt32(digits, radix: 16) else { return .white }
        return Color(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }
}
