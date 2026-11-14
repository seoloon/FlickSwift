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
}
