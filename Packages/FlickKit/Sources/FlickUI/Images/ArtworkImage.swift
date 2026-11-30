import SwiftUI
import ImageIO
import FlickCore
import FlickStorage

extension EnvironmentValues {
    /// Injected by the app (task 12); `nil` keeps every `ArtworkImage` on its placeholder.
    @Entry public var imageLoader: ImageLoader? = nil
}

/// A server picture: placeholder (blurhash when known), then a 0.25 s fade-in.
public struct ArtworkImage: View {
    private let ref: ImageRef?
    private let size: ImageSize
    private let contentMode: ContentMode
    private let anchor: UnitPoint

    @Environment(\.imageLoader) private var loader
    @State private var loaded: CGImage?
    @State private var blur: CGImage?

    private struct LoadKey: Hashable { var ref: ImageRef?; var size: ImageSize }

    /// `anchor`: the point of the picture kept in place when it is cropped,
    /// like CSS `object-position` (`UnitPoint(x: 0.5, y: 0.3)` for "50% 30%").
    public init(_ ref: ImageRef?, size: ImageSize, contentMode: ContentMode = .fill, anchor: UnitPoint = .center) {
        self.ref = ref
        self.size = size
        self.contentMode = contentMode
        self.anchor = anchor
    }

    public var body: some View {
        // The frame comes from the base colour alone: an aspect-fill picture in a
        // ZStack would report its overflowing size and push the layout off-centre.
        Theme.card
            .overlay {
                ZStack {
                    if let blur {
                        Positioned(image: blur, contentMode: contentMode, anchor: anchor)
                    }
                    if let loaded {
                        Positioned(image: loaded, contentMode: contentMode, anchor: anchor)
                            .transition(.opacity)
                    }
                }
            }
            .clipped()
            .task(id: LoadKey(ref: ref, size: size)) { await load() }
    }

    private func load() async {
        // Already decoded (a card scrolled back into view): shown at once, no fade.
        if let ref, loader != nil, let known = DecodedArtwork.image(ref, size: size) {
            blur = nil
            loaded = known
            return
        }
        loaded = nil
        blur = nil
        if let hash = ref?.blurhash { blur = await Self.blur(hash) }
        guard let ref, let loader, let image = await Self.fetch(ref, size: size, loader: loader), !Task.isCancelled else { return }
        withAnimation(.easeIn(duration: 0.25)) { loaded = image }
    }

    /// The decoded picture, or `nil` when it cannot be had (no server, network
    /// error, undecodable bytes, cancelled). Decoding runs off the main actor;
    /// the result is kept in memory (`DecodedArtwork`).
    static func fetch(_ ref: ImageRef, size: ImageSize, loader: ImageLoader) async -> CGImage? {
        if let known = DecodedArtwork.image(ref, size: size) { return known }
        guard let data = try? await loader.data(ref, size: size), !Task.isCancelled,
              let image = await decode(data, maxWidth: size.maxWidth) else { return nil }
        DecodedArtwork.keep(image, ref, size: size)
        return image
    }

    @concurrent private static func blur(_ hash: String) async -> CGImage? { BlurHash.cachedImage(hash) }

    @concurrent static func decode(_ data: Data, maxPixels: Int?) async -> CGImage? {
        ArtworkDecoder.decode(data, maxPixels: maxPixels)
    }

    @concurrent private static func decode(_ data: Data, maxWidth: Int?) async -> CGImage? {
        ArtworkDecoder.decode(data, maxWidth: maxWidth)
    }
}

/// Decoded artwork in memory, under the disk cache's key for (picture, size):
/// a card that comes back into view is neither read from disk nor decoded again.
enum DecodedArtwork {
    // NSCache is thread-safe; it gives memory back under pressure by itself.
    nonisolated(unsafe) private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        #if os(tvOS)
        cache.totalCostLimit = 64 << 20
        #else
        cache.totalCostLimit = 100 << 20
        #endif
        return cache
    }()

    static func image(_ ref: ImageRef, size: ImageSize) -> CGImage? {
        cache.object(forKey: cacheKey(ref, size: size) as NSString)
    }

    static func keep(_ image: CGImage, _ ref: ImageRef, size: ImageSize) {
        cache.setObject(image, forKey: cacheKey(ref, size: size) as NSString, cost: image.bytesPerRow * image.height)
    }
}

/// A picture scaled to fit or fill, placed by `anchor` (CSS `object-position`).
struct Positioned: View {
    let image: CGImage
    let contentMode: ContentMode
    let anchor: UnitPoint

    var body: some View {
        GeometryReader { geo in
            let rect = Self.placement(CGSize(width: image.width, height: image.height), in: geo.size, contentMode, anchor)
            Image(decorative: image, scale: 1).resizable()
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
        }
    }

    /// Where the picture is drawn inside a box of `box` size: scaled to fit or
    /// fill, positioned by `anchor` (centred by default).
    nonisolated static func placement(_ image: CGSize, in box: CGSize, _ mode: ContentMode, _ anchor: UnitPoint) -> CGRect {
        let size = scaled(image, into: box, mode)
        return CGRect(x: (box.width - size.width) * anchor.x, y: (box.height - size.height) * anchor.y,
                      width: size.width, height: size.height)
    }

    nonisolated static func scaled(_ image: CGSize, into box: CGSize, _ mode: ContentMode) -> CGSize {
        guard image.width > 0, image.height > 0 else { return box }
        let ratios = (box.width / image.width, box.height / image.height)
        let scale = mode == .fill ? max(ratios.0, ratios.1) : min(ratios.0, ratios.1)
        return CGSize(width: image.width * scale, height: image.height * scale)
    }
}

/// Bounded decoding of server pictures: never a full decode of unknown size.
enum ArtworkDecoder {
    /// Cap for `.original` (4K).
    static let originalCap = 3840

    /// `maxPixels` caps the longest side.
    static func decode(_ data: Data, maxPixels: Int?) -> CGImage? {
        decode(data) { _, _ in maxPixels }
    }

    /// `maxWidth` caps the width (a size bucket's `maxWidth`): a portrait
    /// poster keeps the height its width calls for.
    static func decode(_ data: Data, maxWidth: Int?) -> CGImage? {
        decode(data) { width, height in maxWidth.map { longestSide(width: width, height: height, maxWidth: $0) } }
    }

    /// The longest side that brings `width` down to `maxWidth`, rounded up.
    static func longestSide(width: Int, height: Int, maxWidth: Int) -> Int {
        (maxWidth * max(width, height) + width - 1) / width
    }

    /// `longest` gives the cap of the longest side from the source's size (`nil`: `originalCap`).
    private static func decode(_ data: Data, longest: (_ width: Int, _ height: Int) -> Int?) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              PaletteExtractor.acceptsSize(width: width, height: height)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(longest(width, height) ?? originalCap, originalCap),
        ] as CFDictionary)
    }
}
