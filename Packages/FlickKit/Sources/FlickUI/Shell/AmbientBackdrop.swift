import SwiftUI
import Observation
import CoreImage
import FlickCore

/// Adaptive background state (port of `lib/ambient.ts`): the focused or
/// selected item's artwork drives the whole screen; its palette tints it.
/// Palette requests are debounced and cached, so fast scrolling only loads
/// the item the person stops on.
@MainActor @Observable
public final class AmbientState {
    /// Artwork painted behind everything, blurred.
    private(set) var image: ImageRef?
    private(set) var palette: Palette?
    /// The item the person is looking at (focus / hover).
    private(set) var item: ItemRef?
    /// The colour `show(color:)` lit, while nothing has asked for anything since.
    @ObservationIgnored private var color: String?

    @ObservationIgnored private let images: ImageLoader?
    @ObservationIgnored private var cache: [String: Palette] = [:]
    @ObservationIgnored private var wanted = ""
    @ObservationIgnored private var pending: Task<Void, Never>?

    init(images: ImageLoader?) {
        self.images = images
    }

    static func artwork(for item: MediaItem) -> ImageRef? {
        item.images.backdrop ?? item.images.thumb ?? item.images.poster
    }

    private static func key(_ image: ImageRef) -> String { "\(image.item)|\(image.tag)" }

    /// Makes `item` the ambience. Cheap to call on every focus change.
    func show(_ item: MediaItem?) {
        guard let item else { return }
        if self.item != item.id { self.item = item.id }
        guard let image = Self.artwork(for: item) else { return }
        let key = Self.key(image)
        guard key != wanted else { return }
        wanted = key
        color = nil
        pending?.cancel()
        let hit = cache[key]
        // Nothing lit yet (a screen's first title): at once. Otherwise a known
        // palette waits like any other, so sweeping a visited shelf does not
        // restart the backdrop's fetch, blur and crossfade on every card.
        if let hit, self.image == nil { return apply(image, hit) }
        pending = Task { [weak self, images] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            // Palette unavailable: still show the artwork, untinted.
            var palette = hit
            if palette == nil { palette = try? await images?.palette(image) }
            guard let self, !Task.isCancelled, self.wanted == key else { return }
            if let palette { self.cache[key] = palette }
            self.apply(image, palette)
        }
    }

    private func apply(_ image: ImageRef?, _ palette: Palette?) {
        self.image = image
        self.palette = palette
    }

    /// A person's photo is the ambience: a server photo like artwork, a TMDB
    /// one as its palette alone (`tmdb_palette`; no picture to blur).
    func show(photo: PersonPhoto) {
        item = nil
        color = nil
        switch photo {
        case .server(let image):
            let key = Self.key(image)
            guard key != wanted else { return }
            wanted = key
            pending?.cancel()
            if let hit = cache[key] { return apply(image, hit) }
            pending = Task { [weak self, images] in
                let palette = try? await images?.palette(image)
                guard let self, !Task.isCancelled, self.wanted == key else { return }
                if let palette { self.cache[key] = palette }
                self.apply(image, palette)
            }
        case .tmdb(let path):
            let key = "tmdb|\(path)"
            guard key != wanted else { return }
            wanted = key
            pending?.cancel()
            if let hit = cache[key] { return apply(nil, hit) }
            pending = Task { [weak self, images] in
                let palette = try? await images?.tmdbPalette(path: path)
                guard let self, !Task.isCancelled, self.wanted == key else { return }
                if let palette { self.cache[key] = palette }
                self.apply(nil, palette)
            }
        }
    }

    /// No artwork, just soft light in `hex` (the profile picker). The base
    /// stays dark so white text keeps its contrast.
    func show(color hex: String) {
        wanted = ""
        pending?.cancel()
        let rgb = RGBHex(hex) ?? RGBHex(r: 0.5, g: 0.5, b: 0.5)
        image = nil
        item = nil
        palette = Palette(colors: [hex, hex], base: RGBHex(r: rgb.r * 0.12, g: rgb.g * 0.12, b: rgb.b * 0.12).hex, accent: hex)
        color = hex
    }

    /// Puts out the light `show(color: hex)` lit, unless something else
    /// has been asked for since (a screen under the picker, e.g. Home after
    /// a switch, seeding its own).
    func putOut(color hex: String) {
        if color == hex { reset() }
    }

    /// Forget the last artwork (a profile switch: nothing of the previous one stays).
    func reset() {
        wanted = ""
        color = nil
        pending?.cancel()
        image = nil
        palette = nil
        item = nil
    }
}

/// `#rrggbb` ↔ sRGB components.
struct RGBHex: Hashable, Sendable {
    var r: Double, g: Double, b: Double

    init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    init?(_ hex: String) {
        let digits = hex.hasPrefix("#") ? hex.dropFirst() : Substring(hex)
        guard digits.count == 6, let v = UInt32(digits, radix: 16) else { return nil }
        self.init(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255)
    }

    var hex: String {
        func byte(_ x: Double) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(r), byte(g), byte(b))
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
}

/// The screen's only source of colour: the selected artwork fills the
/// window, heavily blurred and darkened (brightness 0.62), with its palette
/// as two soft lights. *Artwork colour in background* scales it.
struct AmbientBackdrop: View {
    /// `appearance.backgroundIntensity`, 0…1.
    var strength: Double
    @Environment(AmbientState.self) private var ambient: AmbientState?

    var body: some View {
        ZStack {
            Theme.background
            BlurredArtwork(image: ambient?.image)
                .opacity(0.35 + strength * 0.65)
            PaletteLight(palette: ambient?.palette)
                .opacity(strength)
            // Keeps white text readable whatever the artwork.
            LinearGradient(stops: [.init(color: .black.opacity(0.25), location: 0),
                                   .init(color: .black.opacity(0.45), location: 0.6),
                                   .init(color: .black.opacity(0.7), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            Vignette()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The artwork, blurred once off the main actor (a small rendition, so
/// blurring is cheap and nothing is re-blurred per frame), crossfading on
/// `Motion.ambient`.
private struct BlurredArtwork: View {
    var image: ImageRef?
    @Environment(\.imageLoader) private var loader
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Shown?

    private struct Shown: Equatable {
        var ref: ImageRef
        var image: CGImage
        static func == (a: Shown, b: Shown) -> Bool { a.ref == b.ref }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let shown {
                    Image(decorative: shown.image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(1.15)
                        .id(shown.ref)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 1.25 / 1.15)), removal: .opacity))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .task(id: image) {
            guard let image, let loader, let raw = await ArtworkImage.fetch(image, size: .card, loader: loader),
                  let blurred = await Self.blur(raw), !Task.isCancelled else { return }
            withAnimation(Motion.reduced(Motion.ambient, intensity: intensity, reduceMotion: reduceMotion)) {
                shown = Shown(ref: image, image: blurred)
            }
        }
    }

    /// CSS `blur(72px) saturate(1.6) brightness(0.62)` on a window-sized
    /// image, done on the small rendition: the blur radius is scaled to it.
    @concurrent private static func blur(_ image: CGImage) async -> CGImage? {
        let input = CIImage(cgImage: image)
        let radius = Double(max(image.width, image.height)) * 0.05
        let blurred = input.clampedToExtent()
            .applyingGaussianBlur(sigma: radius)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.6])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.62, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0.62, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0.62, w: 0),
            ])
            .cropped(to: input.extent)
        return context.createCGImage(blurred, from: input.extent)
    }

    /// One for every blur: a context is costly to make, and safe to share across threads.
    private nonisolated(unsafe) static let context = CIContext(options: [.cacheIntermediates: false])
}

/// Two soft light sources from the palette: the first colour (else the
/// accent) high on the right, the second (else the base) low on the left,
/// as in the desktop's radial gradients. Mesh gradients crossfade smoothly
/// when the palette changes.
private struct PaletteLight: View {
    var palette: Palette?

    private var top: Color {
        guard let palette else { return .clear }
        return (RGBHex(palette.colors.first ?? palette.accent) ?? RGBHex(palette.accent))?.color.opacity(0.30) ?? .clear
    }
    private var bottom: Color {
        guard let palette else { return .clear }
        let hex = palette.colors.count > 1 ? palette.colors[1] : palette.base
        return (RGBHex(hex) ?? RGBHex(palette.base))?.color.opacity(0.26) ?? .clear
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                // radial-gradient(60% 55% at 85% 8%, c1 30%, transparent 70%)
                Light(color: top).frame(width: w * 0.6 * 1.4, height: h * 0.55 * 1.4).position(x: w * 0.85, y: h * 0.08)
                // radial-gradient(55% 60% at 5% 100%, c2 26%, transparent 70%)
                Light(color: bottom).frame(width: w * 0.55 * 1.4, height: h * 0.6 * 1.4).position(x: w * 0.05, y: h)
            }
        }
        .animation(.timingCurve(0.4, 0, 0.2, 1, duration: 1.2), value: palette)
    }

    /// A 3×3 mesh lit in the middle and clear on every edge: a soft blob
    /// that reaches nothing at its frame (the gradient's 70 %). No blur on
    /// top: the mesh is soft already, and the blur was paid at every frame.
    private struct Light: View {
        var color: Color
        var body: some View {
            MeshGradient(
                width: 3, height: 3,
                points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.5, 0.5], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
                colors: [.clear, .clear, .clear, .clear, color, .clear, .clear, .clear, .clear],
                smoothsColors: true
            )
        }
    }
}

/// `radial-gradient(120% 90% at 50% 30%, transparent 50%, black 55%)`.
private struct Vignette: View {
    var body: some View {
        GeometryReader { geo in
            EllipticalGradient(stops: [.init(color: .clear, location: 0.5), .init(color: .black.opacity(0.55), location: 1)],
                               center: .center)
                .frame(width: geo.size.width * 2.4, height: geo.size.height * 1.8)
                .position(x: geo.size.width * 0.5, y: geo.size.height * 0.3)
        }
        .clipped()
    }
}

#Preview {
    let ambient = AmbientState(images: nil)
    ambient.show(color: "#3a6df0")
    return AmbientBackdrop(strength: 0.6).environment(ambient)
}
