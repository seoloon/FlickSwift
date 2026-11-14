import SwiftUI

/// A small SVG path-data parser (`d` attribute): M L H V C S Q T Z, absolute
/// and relative, with implicit command repetition. Arcs (A) are not needed by
/// Flick's artwork and are rejected (the rest of the path is dropped).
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
