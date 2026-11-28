import SwiftUI
import ImageIO
import FlickCore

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
        loaded = nil
        blur = nil
        if let hash = ref?.blurhash { blur = await Self.blur(hash) }
        guard let ref, let loader, let image = await Self.fetch(ref, size: size, loader: loader), !Task.isCancelled else { return }
        withAnimation(.easeIn(duration: 0.25)) { loaded = image }
    }

    /// The decoded picture, or `nil` when it cannot be had (no server, network
    /// error, undecodable bytes, cancelled). Decoding runs off the main actor.
    static func fetch(_ ref: ImageRef, size: ImageSize, loader: ImageLoader) async -> CGImage? {
        guard let data = try? await loader.data(ref, size: size), !Task.isCancelled else { return nil }
        return await decode(data, maxPixels: size.maxWidth)
    }

    @concurrent private static func blur(_ hash: String) async -> CGImage? { BlurHash.cachedImage(hash) }

    @concurrent static func decode(_ data: Data, maxPixels: Int?) async -> CGImage? {
        ArtworkDecoder.decode(data, maxPixels: maxPixels)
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

    static func decode(_ data: Data, maxPixels: Int?) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              PaletteExtractor.acceptsSize(width: width, height: height)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxPixels ?? originalCap, originalCap),
        ] as CFDictionary)
    }
}
