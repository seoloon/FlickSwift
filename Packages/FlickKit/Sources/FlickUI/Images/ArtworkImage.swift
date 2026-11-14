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

    /// Neutral dark card colour until `Theme.card` exists (task 11).
    private static let placeholder = Color(.sRGB, red: 0.07, green: 0.07, blue: 0.08)

    public init(_ ref: ImageRef?, size: ImageSize, contentMode: ContentMode = .fill) {
        self.ref = ref
        self.size = size
        self.contentMode = contentMode
    }

    public var body: some View {
        ZStack {
            Self.placeholder
            if let hash = ref?.blurhash, let blur = BlurHash.image(hash) {
                Image(decorative: blur, scale: 1).resizable().aspectRatio(contentMode: contentMode)
            }
            if let loaded {
                Image(decorative: loaded, scale: 1).resizable().aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            }
        }
        .clipped()
        .task(id: ref) { await load() }
    }

    private func load() async {
        loaded = nil
        guard let ref, let loader else { return }
        guard let data = try? await loader.data(ref, size: size), !Task.isCancelled,
              let image = Self.decode(data, maxPixels: size.maxWidth) else { return }
        withAnimation(.easeIn(duration: 0.25)) { loaded = image }
    }

    private static func decode(_ data: Data, maxPixels: Int?) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        guard let maxPixels else { return CGImageSourceCreateImageAtIndex(source, 0, nil) }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary)
    }
}
