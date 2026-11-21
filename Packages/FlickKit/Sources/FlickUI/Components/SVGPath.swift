import SwiftUI

/// A small SVG path-data parser (`d` attribute): M L H V C S Q T A Z, absolute
/// and relative, with implicit command repetition. Arcs become cubic curves.
enum SVGPath {
    static func path(_ d: String) -> Path {
        var path = Path()
        var scanner = Scanner(d)
        var cmd: Character = "M"
        var cur = CGPoint.zero, start = CGPoint.zero
        var lastCubic: CGPoint?, lastQuad: CGPoint?

        while true {
            let before = scanner.position
            guard let next = scanner.nextCommand() else { break }
            cmd = next ?? cmd
            let rel = cmd.isLowercase
            func abs(_ p: CGPoint) -> CGPoint { rel ? CGPoint(x: cur.x + p.x, y: cur.y + p.y) : p }
            switch cmd.uppercased().first! {
            case "M":
                guard let p = scanner.point() else { return path }
                cur = abs(p); start = cur; path.move(to: cur)
                cmd = rel ? "l" : "L"; lastCubic = nil; lastQuad = nil
            case "L":
                guard let p = scanner.point() else { return path }
                cur = abs(p); path.addLine(to: cur); lastCubic = nil; lastQuad = nil
            case "H":
                guard let x = scanner.number() else { return path }
                cur = CGPoint(x: rel ? cur.x + x : x, y: cur.y); path.addLine(to: cur); lastCubic = nil; lastQuad = nil
            case "V":
                guard let y = scanner.number() else { return path }
                cur = CGPoint(x: cur.x, y: rel ? cur.y + y : y); path.addLine(to: cur); lastCubic = nil; lastQuad = nil
            case "C":
                guard let a = scanner.point(), let b = scanner.point(), let e = scanner.point() else { return path }
                let (c1, c2, end) = (abs(a), abs(b), abs(e))
                path.addCurve(to: end, control1: c1, control2: c2)
                cur = end; lastCubic = c2; lastQuad = nil
            case "S":
                guard let b = scanner.point(), let e = scanner.point() else { return path }
                let c1 = lastCubic.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                let (c2, end) = (abs(b), abs(e))
                path.addCurve(to: end, control1: c1, control2: c2)
                cur = end; lastCubic = c2; lastQuad = nil
            case "Q":
                guard let a = scanner.point(), let e = scanner.point() else { return path }
                let (c, end) = (abs(a), abs(e))
                path.addQuadCurve(to: end, control: c)
                cur = end; lastQuad = c; lastCubic = nil
            case "T":
                guard let e = scanner.point() else { return path }
                let c = lastQuad.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                let end = abs(e)
                path.addQuadCurve(to: end, control: c)
                cur = end; lastQuad = c; lastCubic = nil
            case "A":
                guard let r = scanner.point(), let rot = scanner.number(), let large = scanner.flag(), let sweep = scanner.flag(),
                      let e = scanner.point() else { return path }
                let end = abs(e)
                addArc(&path, from: cur, rx: r.x, ry: r.y, rotation: rot, large: large, sweep: sweep, to: end)
                cur = end; lastCubic = nil; lastQuad = nil
            case "Z":
                path.closeSubpath(); cur = start; lastCubic = nil; lastQuad = nil
            default:
                return path
            }
            // Always make progress: stray numbers (e.g. after Z) end the parse.
            if scanner.position == before { return path }
        }
        return path
    }

    /// An elliptical arc (SVG implementation notes F.6): the endpoint form
    /// becomes a centre form, cut into cubic curves of at most 90 degrees.
    private static func addArc(_ path: inout Path, from p0: CGPoint, rx rx0: Double, ry ry0: Double, rotation: Double,
                               large: Bool, sweep: Bool, to p1: CGPoint) {
        guard p0 != p1 else { return }
        var rx = Swift.abs(rx0), ry = Swift.abs(ry0)
        guard rx > 0, ry > 0 else { path.addLine(to: p1); return }
        let phi = rotation * .pi / 180, cosP = cos(phi), sinP = sin(phi)
        let dx = (p0.x - p1.x) / 2, dy = (p0.y - p1.y) / 2
        let x1 = cosP * dx + sinP * dy, y1 = -sinP * dx + cosP * dy
        let lambda = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry)
        if lambda > 1 { rx *= lambda.squareRoot(); ry *= lambda.squareRoot() }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        let coef = (large == sweep ? -1.0 : 1.0) * max(0, num / den).squareRoot()
        let cxp = coef * rx * y1 / ry, cyp = -coef * ry * x1 / rx
        let cx = cosP * cxp - sinP * cyp + (p0.x + p1.x) / 2
        let cy = sinP * cxp + cosP * cyp + (p0.y + p1.y) / 2
        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let theta = angle(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry)
        var delta = angle((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry)
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }
        let segments = max(1, Int((Swift.abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / Double(segments)
        let k = 4.0 / 3.0 * tan(step / 4)
        func point(_ ex: Double, _ ey: Double) -> CGPoint {
            CGPoint(x: cx + cosP * rx * ex - sinP * ry * ey, y: cy + sinP * rx * ex + cosP * ry * ey)
        }
        for i in 0..<segments {
            let a = theta + Double(i) * step, b = a + step
            let c1 = point(cos(a) - k * sin(a), sin(a) + k * cos(a))
            let c2 = point(cos(b) + k * sin(b), sin(b) - k * cos(b))
            let end = i == segments - 1 ? p1 : point(cos(b), sin(b))
            path.addCurve(to: end, control1: c1, control2: c2)
        }
    }

    /// `points="x,y x,y …"` of an SVG polygon.
    static func polygon(_ points: String) -> Path {
        var scanner = Scanner(points)
        var path = Path()
        var first = true
        while let p = scanner.point() {
            if first { path.move(to: p); first = false } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }

    private struct Scanner {
        private let chars: [Character]
        private var i = 0
        init(_ s: String) { chars = Array(s) }
        var position: Int { i }

        private mutating func skipSeparators() {
            while i < chars.count, chars[i] == " " || chars[i] == "," || chars[i] == "\n" || chars[i] == "\t" { i += 1 }
        }

        /// Next command letter (`.some(letter)`), `.some(nil)` when numbers
        /// continue the previous command, `nil` at the end.
        mutating func nextCommand() -> Character?? {
            skipSeparators()
            guard i < chars.count else { return nil }
            if chars[i].isLetter { defer { i += 1 }; return .some(chars[i]) }
            return .some(nil)
        }

        mutating func number() -> Double? {
            skipSeparators()
            let begin = i
            if i < chars.count, chars[i] == "-" || chars[i] == "+" { i += 1 }
            var seenDot = false
            while i < chars.count {
                let c = chars[i]
                if c.isNumber { i += 1 } else if c == ".", !seenDot { seenDot = true; i += 1 } else { break }
            }
            guard i > begin else { return nil }
            // Exponent: e/E, optional sign, at least one digit.
            if i < chars.count, chars[i] == "e" || chars[i] == "E" {
                var j = i + 1
                if j < chars.count, chars[j] == "-" || chars[j] == "+" { j += 1 }
                if j < chars.count, chars[j].isNumber {
                    while j < chars.count, chars[j].isNumber { j += 1 }
                    i = j
                }
            }
            return Double(String(chars[begin..<i]))
        }

        /// An arc flag: one `0` or `1`, which may touch the next number.
        mutating func flag() -> Bool? {
            skipSeparators()
            guard i < chars.count, chars[i] == "0" || chars[i] == "1" else { return nil }
            defer { i += 1 }
            return chars[i] == "1"
        }

        mutating func point() -> CGPoint? {
            guard let x = number(), let y = number() else { return nil }
            return CGPoint(x: x, y: y)
        }
    }
}

extension Path {
    /// Fits `self` (in a `viewBox` coordinate space) into `rect`, preserving aspect, centred.
    func fitted(viewBox: CGRect, in rect: CGRect) -> Path {
        guard viewBox.width > 0, viewBox.height > 0 else { return self }
        let scale = min(rect.width / viewBox.width, rect.height / viewBox.height)
        return applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                          tx: rect.midX - viewBox.midX * scale,
                                          ty: rect.midY - viewBox.midY * scale))
    }
}
