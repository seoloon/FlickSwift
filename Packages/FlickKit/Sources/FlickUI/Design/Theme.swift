import SwiftUI

/// An sRGB colour with alpha, kept as numbers so tokens can be tested.
struct RGBA: Hashable, Sendable {
    var r: Double, g: Double, b: Double, a: Double

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }

    static func srgbEncode(_ x: Double) -> Double {
        x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055
    }

    /// `oklch(L 0 0 / alpha)`: for chroma 0, linear light is `L³`.
    static func grey(_ l: Double, _ alpha: Double = 1) -> RGBA {
        let v = srgbEncode(l * l * l)
        return RGBA(r: v, g: v, b: v, a: alpha)
    }

    /// Full oklch → sRGB (Björn Ottosson), gamut-clamped.
    static func oklch(_ l: Double, _ c: Double, _ hueDegrees: Double, _ alpha: Double = 1) -> RGBA {
        let h = hueDegrees * .pi / 180
        let a = c * cos(h), b = c * sin(h)
        let l_ = pow(l + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m_ = pow(l - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s_ = pow(l - 0.0894841775 * a - 1.2914855480 * b, 3)
        let lin = (
            4.0767416621 * l_ - 3.3077115913 * m_ + 0.2309699292 * s_,
            -1.2684380046 * l_ + 2.6097574011 * m_ - 0.3413193965 * s_,
            -0.0041960863 * l_ - 0.7034186147 * m_ + 1.7076147010 * s_
        )
        func enc(_ x: Double) -> Double { srgbEncode(min(max(x, 0), 1)) }
        return RGBA(r: enc(lin.0), g: enc(lin.1), b: enc(lin.2), a: alpha)
    }
}

/// Flick's tokens (`ui/src/index.css`): monochrome, colour comes from artwork.
enum Theme {
    static let backgroundRGBA = RGBA.grey(0.11)
    static let destructiveRGBA = RGBA.oklch(0.7, 0.17, 25)

    /// Near-black ground, `oklch(0.11 0 0)`.
    static let background = backgroundRGBA.color
    static let foreground = RGBA.grey(0.985).color
    static let card = RGBA.grey(0.18).color
    /// White 58 %.
    static let mutedForeground = RGBA.grey(1, 0.58).color
    /// White 38 %.
    static let subtle = RGBA.grey(1, 0.38).color
    static let secondary = RGBA.grey(1, 0.10).color
    static let accent = RGBA.grey(1, 0.12).color
    static let border = RGBA.grey(1, 0.10).color
    static let hairline = RGBA.grey(1, 0.08).color
    static let input = RGBA.grey(1, 0.14).color
    static let ring = RGBA.grey(1, 0.60).color
    static let destructive = destructiveRGBA.color
    /// `glass-strong` with the blur switched off: `oklch(0.18 0 0 / 97%)`.
    static let glassStrongOpaque = RGBA.grey(0.18, 0.97).color
    /// `glass` with the blur switched off: `oklch(0.2 0 0 / 88%)`.
    static let glassOpaque = RGBA.grey(0.2, 0.88).color
    /// Tailwind amber-200 / red-300, used by notices only.
    static let warning = Color(.sRGB, red: 0.992, green: 0.902, blue: 0.541)
    static let errorText = Color(.sRGB, red: 0.988, green: 0.647, blue: 0.647)
}
