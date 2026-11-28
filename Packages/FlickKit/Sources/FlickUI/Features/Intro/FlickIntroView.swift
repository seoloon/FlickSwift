import SwiftUI

/// The launch animation, from `start`: the F builds itself (the stem rises,
/// both bars flick out from behind it), slides aside for the letters, catches
/// one specular sweep, then clears to the page colour. Port of the desktop's
/// `FlickIntro.tsx` (a Remotion composition, drawn here in a `Canvas`); its
/// values come from `IntroTimeline`.
///
/// Sized by the window's height (`u = height / 1080`, the mark 150 pt tall at
/// 1080), so there is no letterboxing whatever the aspect ratio.
///
/// Adapted: the desktop's directional motion blurs (`feGaussianBlur` with
/// x ≠ y) become an isotropic blur of radius `max(x, y) × 0.5`, as a `Canvas`
/// has no directional blur.
struct FlickIntroView: View {
    var start: Date

    var body: some View {
        TimelineView(.animation) { context in
            let frame = min(IntroTimeline.frames, max(0, Int(context.date.timeIntervalSince(start) * IntroTimeline.fps)))
            Canvas { ctx, size in
                Self.draw(&ctx, size: size, IntroTimeline.values(frame: frame, height: size.height))
            }
        }
        .accessibilityHidden(true)
    }

    private typealias G = IntroGeometry

    /// The mark is drawn 150 pt tall at 1080.
    private static let markPt = 150.0

    private static func draw(_ ctx: inout GraphicsContext, size: CGSize, _ v: IntroTimeline.Values) {
        let u = size.height / 1080
        drawStage(&ctx, size: size, u: u, glow: v.glow)

        let vb = G.wordViewBox
        let k = G.wordMarkScale
        let s = markPt * u / G.markH // points per viewBox unit
        let markRight = G.markW * k

        // The mark alone sits in the middle, then slides aside for the letters.
        let shift = (1 - v.slide) * (vb.width - markRight) * s / 2
        // viewBox → screen: the wordmark centred, moved by `shift`, scaled about its centre.
        let word = CGAffineTransform(translationX: -vb.minX, y: -vb.minY)
            .concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(translationX: -vb.width * s / 2, y: -vb.height * s / 2))
            .concatenating(CGAffineTransform(scaleX: v.wordScale, y: v.wordScale))
            .concatenating(CGAffineTransform(translationX: size.width / 2 + shift, y: size.height / 2))
        // The F: the mark, cut to the height of the letters, on the baseline.
        let mark = CGAffineTransform(scaleX: k, y: k)
            .concatenating(CGAffineTransform(translationX: 0, y: G.markH * (1 - k)))
            .concatenating(word)
        let pointsPerUnit = s * v.wordScale

        // One band crosses the whole wordmark (pt from its left edge). It lives
        // in viewBox units, so the F and the letters share a single continuous light.
        let bandW = 90 * u
        let band = -2.2 * bandW + v.sweep * (vb.width * s + 4.4 * bandW)
        let gx1 = vb.minX + (band - 2 * bandW) / s
        let gx2 = vb.minX + (band + 2 * bandW) / s
        // The F sits in a scaled group: bring the band into its local units.
        func toF(_ g: Double) -> Double { (g - G.slant * G.markH * (1 - k)) / k }

        var root = ctx
        root.opacity = 1 - v.out
        if v.out > 0 { root.addFilter(.blur(radius: v.out * 6 * u)) }
        root.drawLayer { layer in
            drawF(layer, v, mark: mark, pointsPerUnit: pointsPerUnit * k, sweep: sweep(toF(gx1), toF(gx2)))

            // Letters arrive one after the other: fade, slide in from the left, unblur.
            let wordSweep = sweep(gx1, gx2)
            for (i, letter) in G.wordLetters.enumerated() {
                let p = v.letters[i]
                guard p > 0 else { continue }
                var faded = layer
                faded.opacity = p
                piece(faded, blur: p < 1 ? (1 - p) * 14 * u * v.wordScale : 0) { l in
                    l.concatenate(CGAffineTransform(translationX: -(1 - p) * 0.32 * G.wordEm, y: 0).concatenating(word))
                    l.fill(letter, with: wordMetal)
                    l.fill(letter, with: wordSweep)
                }
            }
        }
    }

    /// The page colour and a soft radial glow (`760u × 440u` ellipse).
    private static func drawStage(_ ctx: inout GraphicsContext, size: CGSize, u: Double, glow: Double) {
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.background))
        guard glow > 0 else { return }
        var halo = ctx
        halo.opacity = glow
        halo.translateBy(x: size.width / 2, y: size.height / 2)
        let squash = 440.0 / 760
        halo.scaleBy(x: 1, y: squash)
        let cover = CGRect(x: -size.width / 2, y: -size.height / 2 / squash, width: size.width, height: size.height / squash)
        halo.fill(Path(cover), with: .radialGradient(haloGradient, center: .zero, startRadius: 0, endRadius: 760 * u))
    }

    /// The F, in mark units: three metal pieces, then the sweep over them.
    private static func drawF(_ layer: GraphicsContext, _ v: IntroTimeline.Values, mark: CGAffineTransform,
                              pointsPerUnit: Double, sweep: GraphicsContext.Shading) {
        let stemD = G.markH * 1.04
        let stemT = CGAffineTransform(translationX: -G.slant * v.stemRest * stemD, y: v.stemRest * stemD)
        // A motion blur along the move, in points (see the type's note).
        func blur(_ speed: Double) -> Double { min(abs(speed) * 0.32, 22) * 0.5 * pointsPerUnit }

        piece(layer, clip: G.floor.applying(mark), blur: v.stemV > 0.05 ? blur(v.stemV) : 0) { l in
            l.concatenate(stemT.concatenating(mark))
            l.fill(G.stem, with: stemMetal)
        }
        let behind = G.behindStem.applying(mark)
        for (shape, x, speed, metal) in [(G.top, v.topX, v.topV, topMetal), (G.mid, v.midX, v.midV, midMetal)] {
            piece(layer, clip: behind, blur: abs(speed) > 0.05 ? blur(speed) : 0) { l in
                l.concatenate(CGAffineTransform(translationX: x, y: 0).concatenating(mark))
                l.fill(shape, with: metal)
            }
        }

        // The sweep, unclipped on purpose: bars still hidden behind the stem
        // are shaded where they will land. Each piece takes the band in its
        // own (moved) units, as an SVG `userSpaceOnUse` gradient does.
        var f = layer
        f.concatenate(mark)
        var stem = f
        stem.concatenate(stemT)
        stem.clip(to: G.floor) // on the moved stem itself, as the desktop's clip-path
        stem.fill(G.stem, with: sweep)
        var bars = f
        bars.clip(to: G.behindStem)
        for (shape, x) in [(G.top, v.topX), (G.mid, v.midX)] {
            var bar = bars
            bar.translateBy(x: x, y: 0)
            bar.fill(shape, with: sweep)
        }
    }

    /// Draws a piece in its own layer: blurred by `blur` points, then clipped
    /// to `clip` (screen space), as an SVG filter inside a clipped group.
    private static func piece(_ base: GraphicsContext, clip: Path? = nil, blur: Double, _ draw: (inout GraphicsContext) -> Void) {
        var c = base
        if let clip { c.clip(to: clip) }
        if blur > 0 { c.addFilter(.blur(radius: blur)) }
        c.drawLayer(content: draw)
    }

    // MARK: Fills

    private static let haloGradient = Gradient(stops: [
        .init(color: .white.opacity(0.075), location: 0),
        .init(color: .white.opacity(0.02), location: 0.45),
        .init(color: .white.opacity(0), location: 0.75),
    ])

    /// `x1=0 y1=0 x2=0 y2=1` over the shape's bounding box.
    private static func vertical(_ ramp: G.Ramp, over shape: Path) -> GraphicsContext.Shading {
        let box = shape.boundingRect
        return .linearGradient(gradient(ramp), startPoint: CGPoint(x: box.minX, y: box.minY), endPoint: CGPoint(x: box.minX, y: box.maxY))
    }

    private static let stemMetal = vertical(G.metal.stem, over: G.stem)
    private static let topMetal = vertical(G.metal.top, over: G.top)
    private static let midMetal = vertical(G.metal.mid, over: G.mid)
    private static let wordMetal = GraphicsContext.Shading.linearGradient(
        gradient(G.wordMetal.stops), startPoint: CGPoint(x: 0, y: G.wordMetal.y1), endPoint: CGPoint(x: 0, y: G.wordMetal.y2))

    private static func gradient(_ ramp: G.Ramp) -> Gradient {
        Gradient(stops: ramp.map { .init(color: $0.color.color, location: $0.offset) })
    }

    /// The light, across 4 band widths: nothing behind it, a white peak, a
    /// darker metal ahead of it (the pad beyond the last stop keeps that shade).
    private static let light = Gradient(stops: [
        .init(color: .white.opacity(0), location: 0),
        .init(color: .white.opacity(0), location: 0.3),
        .init(color: .white.opacity(0.9), location: 0.5),
        .init(color: .black.opacity(0.3), location: 0.72),
        .init(color: .black.opacity(0.3), location: 1),
    ])

    /// The band, leaning like the F: the desktop's gradient from `x1` to `x2`
    /// at y = 0 under `skewX(-atan(slant))`. Its lines of equal colour are
    /// `x + slant·y = const`, so the unskewed gradient runs along (1, slant).
    private static func sweep(_ x1: Double, _ x2: Double) -> GraphicsContext.Shading {
        let along = (x2 - x1) / (1 + G.slant * G.slant)
        return .linearGradient(light, startPoint: CGPoint(x: x1, y: 0), endPoint: CGPoint(x: x1 + along, y: along * G.slant))
    }
}
