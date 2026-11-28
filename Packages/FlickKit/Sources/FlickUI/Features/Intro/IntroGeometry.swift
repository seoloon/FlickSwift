import SwiftUI

/// The shapes of the launch animation, word for word from the desktop's
/// `features/intro/mark.ts` and `wordmark.ts`.
enum IntroGeometry {
    // MARK: The mark (`flick-mark.svg`), in its own 488.64 × 480 space.

    static let markW = 488.64
    static let markH = 480.0
    /// Every edge of the F leans by the same italic: dx/dy = 84.64 / 480 (10°).
    static let slant = 84.64 / 480

    static let stem = SVGPath.polygon("84.64,0 208.64,0 124,480 0,480")
    static let top = SVGPath.polygon("224.64,0 488.64,0 468.89,112 204.89,112")
    /// The middle bar carries a play-arrow notch on its left end.
    static let mid = SVGPath.polygon("192.19,184 408.19,184 377.86,356 161.86,356 323.23,270")

    /// The bars slide out from behind the stem: they are clipped to the right
    /// of the line halfway across the 16-unit gap, parallel to the stem.
    static let behindStem: Path = {
        func lineX(_ y: Double) -> Double { 216.64 - IntroGeometry.slant * y }
        var p = Path()
        p.move(to: CGPoint(x: lineX(-400), y: -400))
        p.addLine(to: CGPoint(x: 2000, y: -400))
        p.addLine(to: CGPoint(x: 2000, y: 880))
        p.addLine(to: CGPoint(x: lineX(880), y: 880))
        p.closeSubpath()
        return p
    }()

    /// `#flick-floor`: the stem rises out of the baseline.
    static let floor = Path(CGRect(x: -400, y: -400, width: 1400, height: markH + 400))

    /// A gradient ramp: (offset, colour).
    typealias Ramp = [(offset: Double, color: RGBA)]

    /// Metal fills, the same ramps as the app icon (`flick-icon.svg`).
    static let metal: (stem: Ramp, top: Ramp, mid: Ramp) = (
        stem: [(0, hex(0xfbfbfc)), (0.4, hex(0xd3d4d7)), (0.75, hex(0xb0b2b6)), (1, hex(0x8f9195))],
        top: [(0, hex(0xffffff)), (0.55, hex(0xeeeff0)), (1, hex(0xcfd0d3))],
        mid: [(0, hex(0xecedef)), (0.5, hex(0xc9cacd)), (1, hex(0xa2a4a8))]
    )

    // MARK: The F·lick wordmark (`export/flick-wordmark.svg`).

    static let wordViewBox = CGRect(x: 0, y: -5, width: 1524.36, height: 491.06)
    /// The F is the mark, cut to the height of the letters (scaled about its bottom-left).
    static let wordMarkScale = 0.94096

    /// Letters l, i, c, k: outlined Inter 900, already skewed, in viewBox units.
    static let wordLetters = [
        "M616.64 28.34 537.01 480.00H415.15L494.79 28.34Z",
        "M586.43 480.00 646.18 141.11H768.04L708.28 480.00ZM712.90 106.55Q688.04 106.55 673.35 90.17Q658.66 73.78 662.71 50.84Q666.83 27.43 687.27 11.22Q707.71 -5.00 732.57 -5.00Q757.34 -5.00 772.11 11.18Q786.88 27.37 782.75 50.83Q778.69 73.81 758.18 90.18Q737.67 106.55 712.90 106.55Z",
        "M919.72 486.06Q864.55 486.06 829.17 464.09Q793.79 442.11 779.95 402.85Q766.10 363.60 775.30 311.46Q784.49 259.32 812.18 220.07Q839.86 180.82 882.99 158.84Q926.12 136.86 981.29 136.86Q1016.45 136.86 1043.34 145.96Q1070.23 155.05 1088.33 171.87Q1106.43 188.70 1114.67 212.49Q1122.90 236.29 1120.75 265.69L1005.95 282.36Q1006.18 269.02 1003.88 258.87Q1001.58 248.72 996.75 241.74Q991.91 234.77 984.50 231.29Q977.08 227.80 967.07 227.80Q951.01 227.80 937.58 236.89Q924.16 245.99 914.38 264.48Q904.60 282.97 899.69 310.86Q894.82 338.44 898.02 357.23Q901.23 376.03 911.37 385.58Q921.50 395.12 937.57 395.12Q947.57 395.12 956.25 391.49Q964.92 387.85 972.39 380.73Q979.86 373.60 985.82 362.99Q991.79 352.38 996.01 338.74L1104.98 355.11Q1096.60 385.42 1079.93 409.52Q1063.25 433.62 1039.31 450.75Q1015.38 467.88 985.13 476.97Q954.88 486.06 919.72 486.06Z",
        "M1242.88 399.98 1268.43 255.08H1285.41L1387.35 141.11H1524.36L1355.42 318.74H1320.86ZM1119.65 480.00 1199.29 28.34H1321.14L1241.50 480.00ZM1328.80 480.00 1274.83 346.02 1369.53 259.32 1467.64 480.00Z",
    ].map(SVGPath.path)

    /// The letters' metal ramp, over the line box (`y1` → `y2`, in viewBox units).
    static let wordMetal: (y1: Double, y2: Double, stops: Ramp) = (
        y1: -56.23, y2: 564.57,
        stops: [(0.22, hex(0xffffff)), (0.58, hex(0xe4e5e7)), (0.92, hex(0xb3b5b9))]
    )

    /// Font size of the outlined letters, in viewBox units (194 px × 3.2).
    static let wordEm = 620.8

    private static func hex(_ v: UInt32) -> RGBA {
        RGBA(r: Double(v >> 16 & 0xff) / 255, g: Double(v >> 8 & 0xff) / 255, b: Double(v & 0xff) / 255, a: 1)
    }
}
