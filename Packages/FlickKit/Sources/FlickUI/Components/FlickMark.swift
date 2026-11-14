import SwiftUI

/// The Flick mark (`flick-mark.svg`), viewBox 488.64 × 480.
struct FlickMarkShape: Shape {
    static let viewBox = CGRect(x: 0, y: 0, width: 488.64, height: 480)
    private static let polygons = [
        "84.64,0 208.64,0 124,480 0,480",
        "224.64,0 488.64,0 468.89,112 204.89,112",
        "192.19,184 408.19,184 377.86,356 161.86,356 323.23,270",
    ]

    func path(in rect: CGRect) -> Path {
        var p = Path()
        for poly in Self.polygons { p.addPath(SVGPath.polygon(poly)) }
        return p.fitted(viewBox: Self.viewBox, in: rect)
    }
}

/// The mark in the surrounding foreground style (the `currentColor` of the desktop).
struct FlickMark: View {
    var title: String?

    init(title: String? = nil) { self.title = title }

    var body: some View {
        FlickMarkShape()
            .fill()
            .aspectRatio(FlickMarkShape.viewBox.width / FlickMarkShape.viewBox.height, contentMode: .fit)
            .accessibilityHidden(title == nil)
            .accessibilityLabel(title ?? "")
    }
}

#Preview {
    FlickMark(title: "Flick")
        .frame(height: 96)
        .foregroundStyle(.white)
        .padding(40)
        .background(Theme.background)
}
