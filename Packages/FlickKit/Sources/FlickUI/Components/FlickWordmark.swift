import SwiftUI

/// The Flick wordmark (`flick-wordmark-flat.svg`): the mark, then the lettering.
/// `part` selects which half is drawn so the mark can stay put while the
/// lettering fades (collapsed sidebar).
struct FlickWordmarkShape: Shape {
    enum Part { case mark, letters }

    /// viewBox of the wordmark and width of its mark.
    static let viewBox = CGRect(x: 0, y: -5, width: 1524.36, height: 491.06)
    static let markWidth: Double = 459.79

    var part: Part

    private static let markPolygons = [
        "79.64,28.34 196.32,28.34 116.68,480.00 0.00,480.00",
        "211.38,28.34 459.79,28.34 441.21,133.73 192.79,133.73",
        "180.84,201.48 384.09,201.48 355.55,363.32 152.30,363.32 304.15,282.40",
    ]
    private static let letters = [
        "M616.64 28.34 537.01 480.00H415.15L494.79 28.34Z",
        "M586.43 480.00 646.18 141.11H768.04L708.28 480.00ZM712.90 106.55Q688.04 106.55 673.35 90.17Q658.66 73.78 662.71 50.84Q666.83 27.43 687.27 11.22Q707.71 -5.00 732.57 -5.00Q757.34 -5.00 772.11 11.18Q786.88 27.37 782.75 50.83Q778.69 73.81 758.18 90.18Q737.67 106.55 712.90 106.55Z",
        "M919.72 486.06Q864.55 486.06 829.17 464.09Q793.79 442.11 779.95 402.85Q766.10 363.60 775.30 311.46Q784.49 259.32 812.18 220.07Q839.86 180.82 882.99 158.84Q926.12 136.86 981.29 136.86Q1016.45 136.86 1043.34 145.96Q1070.23 155.05 1088.33 171.87Q1106.43 188.70 1114.67 212.49Q1122.90 236.29 1120.75 265.69L1005.95 282.36Q1006.18 269.02 1003.88 258.87Q1001.58 248.72 996.75 241.74Q991.91 234.77 984.50 231.29Q977.08 227.80 967.07 227.80Q951.01 227.80 937.58 236.89Q924.16 245.99 914.38 264.48Q904.60 282.97 899.69 310.86Q894.82 338.44 898.02 357.23Q901.23 376.03 911.37 385.58Q921.50 395.12 937.57 395.12Q947.57 395.12 956.25 391.49Q964.92 387.85 972.39 380.73Q979.86 373.60 985.82 362.99Q991.79 352.38 996.01 338.74L1104.98 355.11Q1096.60 385.42 1079.93 409.52Q1063.25 433.62 1039.31 450.75Q1015.38 467.88 985.13 476.97Q954.88 486.06 919.72 486.06Z",
        "M1242.88 399.98 1268.43 255.08H1285.41L1387.35 141.11H1524.36L1355.42 318.74H1320.86ZM1119.65 480.00 1199.29 28.34H1321.14L1241.50 480.00ZM1328.80 480.00 1274.83 346.02 1369.53 259.32 1467.64 480.00Z",
    ]

    func path(in rect: CGRect) -> Path {
        var p = Path()
        switch part {
        case .mark: for poly in Self.markPolygons { p.addPath(SVGPath.polygon(poly)) }
        case .letters: for d in Self.letters { p.addPath(SVGPath.path(d)) }
        }
        return p.fitted(viewBox: Self.viewBox, in: rect)
    }
}

/// The wordmark in the foreground style. `cropToMark` shows only the mark:
/// the width shrinks to the mark's and the lettering fades, so the mark does
/// not move (the collapsed sidebar animates this).
struct FlickWordmark: View {
    var cropToMark: Bool
    var title: String?

    init(cropToMark: Bool = false, title: String? = nil) {
        self.cropToMark = cropToMark
        self.title = title
    }

    private static let fullRatio = FlickWordmarkShape.viewBox.width / FlickWordmarkShape.viewBox.height
    private static let markRatio = FlickWordmarkShape.markWidth / FlickWordmarkShape.viewBox.height

    var body: some View {
        Color.clear
            .aspectRatio(cropToMark ? Self.markRatio : Self.fullRatio, contentMode: .fit)
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    ZStack {
                        FlickWordmarkShape(part: .mark).fill()
                        FlickWordmarkShape(part: .letters).fill().opacity(cropToMark ? 0 : 1)
                    }
                    .frame(width: geo.size.height * Self.fullRatio, height: geo.size.height)
                }
            }
            .clipped()
            .animation(Motion.panel, value: cropToMark)
            .accessibilityHidden(title == nil)
            .accessibilityLabel(title ?? "")
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 24) {
        FlickWordmark(title: "Flick").frame(height: 48)
        FlickWordmark(cropToMark: true).frame(height: 48)
    }
    .foregroundStyle(.white)
    .padding(40)
    .background(Theme.background)
}
