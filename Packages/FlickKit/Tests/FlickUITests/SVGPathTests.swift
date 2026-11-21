import Testing
import SwiftUI
@testable import FlickUI

private func points(_ path: Path) -> [CGPoint] {
    var out: [CGPoint] = []
    path.forEach { e in
        switch e {
        case .move(let p), .line(let p): out.append(p)
        case .quadCurve(let p, _), .curve(let p, _, _): out.append(p)
        case .closeSubpath: break
        }
    }
    return out
}

@Suite struct SVGPathTests {
    @Test func parsesExponents() {
        let p = points(SVGPath.path("M1e1 0L2e-1,3E0Z"))  // Path stores Float coordinates
        #expect(p.count == 2)
        #expect(abs(p[0].x - 10) < 1e-4 && p[0].y == 0)
        #expect(abs(p[1].x - 0.2) < 1e-4 && abs(p[1].y - 3) < 1e-4)
    }

    @Test func malformedAfterCloseDoesNotHang() {
        let p = SVGPath.path("M0 0L1 1Z 5 5")
        #expect(points(p) == [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1)])
    }

    @Test func implicitSeparators() {
        #expect(points(SVGPath.path("M-1-2l3.5.5")) == [CGPoint(x: -1, y: -2), CGPoint(x: 2.5, y: -1.5)])
    }

    /// Arcs (the TMDB logo's rounded ends) end where they say and bulge by their radius.
    @Test func arcsBecomeCurves() {
        let half = SVGPath.path("M0 0A5 5 0 0 1 10 0")
        let end = points(half).last!
        #expect(abs(end.x - 10) < 1e-4 && abs(end.y) < 1e-4)
        let box = half.boundingRect
        #expect(abs(box.minY + 5) < 0.05 && abs(box.width - 10) < 0.05, "\(box)")
        // Flags may touch the numbers that follow, and a too-small radius is scaled up.
        #expect(abs(SVGPath.path("M0 0a1 1 0 1110 0").boundingRect.width - 10) < 0.05)
        #expect(SVGPath.path("M0 0A1 1 0 0 1 10 0").boundingRect.width > 9.9)
    }

    @Test func theTMDBLogoIsDrawn() {
        let box = TMDBLogo.Mark().path(in: CGRect(x: 0, y: 0, width: 273.42, height: 35.52)).boundingRect
        #expect(box.width > 270 && box.height > 35, "\(box)")
    }
}
