import Foundation

/// Every animated value of the launch animation at one frame: `useFlick` of
/// the desktop's `FlickIntro.tsx` (a Remotion composition), line for line.
struct IntroTimeline {
    static let fps = 60.0
    /// 2.55 s.
    static let frames = 153

    struct Values: Equatable {
        /// Stem: 1 below the baseline, 0 in place; its speed in mark units per frame.
        var stemRest, stemV: Double
        /// Bars: their offset from rest and their speed, in mark units (per frame).
        var topX, topV, midX, midV: Double
        var slide, out, wordScale, glow: Double
        /// The progress of each letter (l, i, c, k).
        var letters: [Double]
        /// Where the light band is across the wordmark, 0 → 1.
        var sweep: Double
    }

    // Timeline, in seconds (`T`).
    private static let stem = (0.1, 0.8)
    private static let topStart = 0.4, midStart = 0.52
    private static let slideSpan = (1.0, 1.6)
    /// + 45 ms per letter, 0.6 s each.
    private static let lettersStart = 1.06
    private static let sweepSpan = (1.45, 2.0)
    private static let outSpan = (2.15, 2.55)

    private static let ease = CubicBezier(0.76, 0, 0.24, 1)
    private static let easeOut = CubicBezier(0.16, 1, 0.3, 1)
    private static let easeIn = CubicBezier(0.7, 0, 0.84, 0)
    private static let sweepEase = CubicBezier(0.45, 0, 0.3, 1)

    /// `height` is the composition's; every value here is in mark units, so
    /// none depends on it (the view applies `u = height / 1080`).
    static func values(frame: Int, height: Double) -> Values {
        let t = Double(frame) / fps

        // Stem: rises out of the baseline along its own slant.
        func stemAt(_ s: Double) -> Double { 1 - ramp(s, stem.0, stem.1, easeOut) }
        let stemRest = stemAt(t)

        // Bars: flick out from behind the stem on a spring (a hair of overshoot).
        func bar(_ start: Double, _ travel: Double) -> (x: Double, v: Double) {
            func at(_ f: Double) -> Double { spring(frame: f - start * fps) }
            let p = at(Double(frame))
            return (-(1 - p) * travel, (p - at(Double(frame) - 1)) * travel)
        }
        let top = bar(topStart, 290), mid = bar(midStart, 250)

        let settle = 0.965 + 0.035 * ramp(t, 0, 1.7, easeOut)
        let out = ramp(t, outSpan.0, outSpan.1, easeIn)
        return Values(
            stemRest: stemRest,
            stemV: (stemAt(t - 1 / fps) - stemRest) * IntroGeometry.markH,
            topX: top.x, topV: top.v, midX: mid.x, midV: mid.v,
            slide: ramp(t, slideSpan.0, slideSpan.1),
            out: out,
            wordScale: settle * (1 + 0.035 * out),
            glow: ramp(t, 0.1, 1.3, easeOut) * (1 - out),
            // Letters arrive one after the other.
            letters: (0..<4).map { i in
                let t0 = lettersStart + Double(i) * 0.045
                return ramp(t, t0, t0 + 0.6, easeOut)
            },
            sweep: ramp(t, sweepSpan.0, sweepSpan.1, sweepEase)
        )
    }

    private static func ramp(_ t: Double, _ t0: Double, _ t1: Double, _ easing: CubicBezier = ease) -> Double {
        easing(min(1, max(0, (t - t0) / (t1 - t0))))
    }

    /// Remotion's `spring` from 0 to 1 with the bars' config (damping 17,
    /// stiffness 190, mass 0.9), initial velocity 0, at rest at 0 before frame 0.
    /// Remotion steps `springCalculation` frame by frame, each step the exact
    /// solution of the oscillator over that step; exact solutions compose, so
    /// this evaluates the same solution once at `t` (`advance` from rest).
    static func spring(frame: Double) -> Double {
        let damping = 17.0, stiffness = 190.0, mass = 0.9
        let t = max(0, frame) / fps
        let x0 = 1.0, v0 = 0.0
        let zeta = damping / (2 * (stiffness * mass).squareRoot()) // damping ratio
        let omega0 = (stiffness / mass).squareRoot()
        if zeta < 1 {
            // Under damped.
            let omega1 = omega0 * (1 - zeta * zeta).squareRoot()
            let envelope = exp(-zeta * omega0 * t)
            return 1 - envelope * (sin(omega1 * t) * ((v0 + zeta * omega0 * x0) / omega1) + x0 * cos(omega1 * t))
        }
        // Critically damped (Remotion uses it for every zeta >= 1).
        return 1 - exp(-omega0 * t) * (x0 + (v0 + omega0 * x0) * t)
    }
}

/// A CSS cubic Bézier easing: Remotion's `Easing.bezier` (React Native's
/// `bezier.js`): x(t) solved by Newton–Raphson from a sampled guess, or by
/// bisection where the curve is too flat.
struct CubicBezier: Sendable {
    private let x1, y1, x2, y2: Double
    /// x at t = 0, 0.1, … 1, rounded to Float like the desktop's `Float32Array`.
    private let samples: [Double]

    private static let newtonIterations = 4
    private static let newtonMinSlope = 0.001
    private static let subdivisionPrecision = 0.0000001
    private static let subdivisionMaxIterations = 10
    private static let tableSize = 11
    private static let step = 1.0 / Double(tableSize - 1)

    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
        samples = (0..<Self.tableSize).map { Double(Float(Self.calc(Double($0) * Self.step, x1, x2))) }
    }

    func callAsFunction(_ x: Double) -> Double {
        let x = min(1, max(0, x))
        if x1 == y1 && x2 == y2 { return x } // linear
        // Guarantee the extremes.
        if x == 0 || x == 1 { return x }
        return Self.calc(solve(x), y1, y2)
    }

    private static func calc(_ t: Double, _ a1: Double, _ a2: Double) -> Double {
        (((1 - 3 * a2 + 3 * a1) * t + (3 * a2 - 6 * a1)) * t + 3 * a1) * t
    }

    private static func slope(_ t: Double, _ a1: Double, _ a2: Double) -> Double {
        3 * (1 - 3 * a2 + 3 * a1) * t * t + 2 * (3 * a2 - 6 * a1) * t + 3 * a1
    }

    /// The t at which the curve's x is `x`.
    private func solve(_ x: Double) -> Double {
        var intervalStart = 0.0
        var current = 1
        let last = Self.tableSize - 1
        while current != last && samples[current] <= x {
            intervalStart += Self.step
            current += 1
        }
        current -= 1
        // Interpolate to provide an initial guess for t.
        let dist = (x - samples[current]) / (samples[current + 1] - samples[current])
        let guess = intervalStart + dist * Self.step
        let initialSlope = Self.slope(guess, x1, x2)
        if initialSlope >= Self.newtonMinSlope {
            var t = guess
            for _ in 0..<Self.newtonIterations {
                let s = Self.slope(t, x1, x2)
                if s == 0 { return t }
                t -= (Self.calc(t, x1, x2) - x) / s
            }
            return t
        }
        if initialSlope == 0 { return guess }
        // Binary subdivision.
        var a = intervalStart, b = intervalStart + Self.step
        var t = 0.0, error = 0.0, i = 0
        repeat {
            t = a + (b - a) / 2
            error = Self.calc(t, x1, x2) - x
            if error > 0 { b = t } else { a = t }
            i += 1
        } while abs(error) > Self.subdivisionPrecision && i < Self.subdivisionMaxIterations
        return t
    }
}
