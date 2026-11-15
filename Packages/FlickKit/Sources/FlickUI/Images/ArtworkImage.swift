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

    @Environment(\.imageLoader) private var loader
    @State private var loaded: CGImage?
    @State private var blur: CGImage?

    private struct LoadKey: Hashable { var ref: ImageRef?; var size: ImageSize }

    public init(_ ref: ImageRef?, size: ImageSize, contentMode: ContentMode = .fill) {
        self.ref = ref
        self.size = size
        self.contentMode = contentMode
    }

    public var body: some View {
        ZStack {
            Theme.card
            if let blur {
                Image(decorative: blur, scale: 1).resizable().aspectRatio(contentMode: contentMode)
            }
            if let loaded {
                Image(decorative: loaded, scale: 1).resizable().aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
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

    @concurrent private static func decode(_ data: Data, maxPixels: Int?) async -> CGImage? {
        ArtworkDecoder.decode(data, maxPixels: maxPixels)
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
              (1...PaletteExtractor.maxDimension).contains(width), (1...PaletteExtractor.maxDimension).contains(height)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxPixels ?? originalCap, originalCap),
        ] as CFDictionary)
    }
}
