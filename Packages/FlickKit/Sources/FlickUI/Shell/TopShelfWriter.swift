import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import FlickCore
import FlickStorage
import FlickShelf
#if os(tvOS)
import TVServices
#endif

/// Writes the Top Shelf snapshot (§3.7) after Home loads: Continue Watching,
/// then Next Up, at most 10 each, with 16:9 JPEG copies of the cards'
/// pictures. Nothing personal reaches the living-room screen: the snapshot is
/// empty for a PIN profile, nobody picked, no server or offline. Holds no
/// token and no server address (the pictures are re-encoded copies).
/// The type builds everywhere (tests); only tvOS gives it a store (`live`).
@MainActor
final class TopShelfWriter {
    nonisolated static let width = 1280
    nonisolated static let height = 720
    nonisolated static let quality = 0.8

    /// A card's picture at `.large`, cache first (`ImageLoader`); `nil` when there is none.
    typealias Art = @Sendable (ImageRef) async -> Data?

    private let store: ShelfStore?
    private let art: Art
    /// Bumped by every update: an older one still loading pictures never writes over a newer (a clear).
    private var generation = 0

    init(store: ShelfStore?, art: @escaping Art) {
        self.store = store
        self.art = art
    }

    /// The app's: the App Group's container on tvOS. Without the entitlement
    /// (not yet on the account) there is no container and nothing is written.
    static func live(images: ImageLoader) -> TopShelfWriter {
        let art: Art = { [images] ref in try? await images.data(ref, size: .large) }
        #if DEBUG
        // Demo launches never write anything real.
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-FlickDemo") }) { return TopShelfWriter(store: nil, art: art) }
        #endif
        #if os(tvOS)
        let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ShelfStore.appGroup)
        return TopShelfWriter(store: container.map(ShelfStore.init(container:)), art: art)
        #else
        return TopShelfWriter(store: nil, art: art)
        #endif
    }

    /// Empties the shelf (profile change, last server removed).
    func clear() async {
        await update(rows: [], profileProtected: true, online: false)
    }

    func update(rows: [HomeRow], profileProtected: Bool, online: Bool) async {
        guard let store else { return }
        generation &+= 1
        let mine = generation
        guard !profileProtected, online, !rows.isEmpty else { return write(.empty, images: [:], to: store) }
        var sections: [ShelfSnapshot.Section] = []
        var images: [String: Data] = [:]
        for (kind, title) in [(HomeRowKind.continueWatching, L("Continue Watching")), (.nextUp, L("Next Up"))] {
            var items: [ShelfSnapshot.Item] = []
            for item in rows.filter({ $0.kind == kind }).flatMap(\.items) where items.count < ShelfSnapshot.maxItems {
                guard let entry = await entry(item, images: &images) else { continue }
                items.append(entry)
            }
            sections.append(.init(title: title, items: items))
        }
        // A clear (or a newer Home) came while the pictures loaded: it wins.
        guard mine == generation else { return }
        write(.make(sections: sections), images: images, to: store)
    }

    /// One card, or `nil` without a picture (the Top Shelf has no text-only tile).
    private func entry(_ item: MediaItem, images: inout [String: Data]) async -> ShelfSnapshot.Item? {
        guard let ref = item.images.thumb ?? item.images.backdrop ?? item.images.poster else { return nil }
        // The picture's identity (item, image tag, size), hashed: a file already
        // written under this name is this picture, kept as it is.
        let name = cacheKey(ref, size: .large) + ".jpg"
        if images[name] == nil, !written(name) {
            guard let data = await art(ref) else { return nil }
            // Decoding, scaling and encoding stay off the main actor.
            guard let jpeg = await Task.detached(operation: { TopShelfWriter.jpeg(data) }).value else { return nil }
            images[name] = jpeg
        }
        let server = item.id.server.uuid
        let series = item.episode?.seriesTitle
        let label = Format.episodeLabel(item)
        let subtitle = series == nil ? nil : [label, item.title].filter { !$0.isEmpty }.joined(separator: " · ")
        let progress = Format.progress(item)
        return ShelfSnapshot.Item(
            id: item.id.description, title: series ?? item.title, subtitle: subtitle, image: name,
            progress: progress > 0 ? progress : nil,
            open: ShelfLink.item(server: server, key: item.id.key).url,
            play: ShelfLink.play(server: server, key: item.id.key).url)
    }

    /// Whether the store's images folder already holds `name`.
    private func written(_ name: String) -> Bool {
        guard let store else { return false }
        return FileManager.default.fileExists(atPath: store.imagesDirectory.appending(path: name).path(percentEncoded: false))
    }

    /// Writes, then tells tvOS: without that it keeps showing its cached sections.
    /// The same shelf as on disk, every picture already there, writes nothing and
    /// tells nothing (Home loads often). An empty shelf is always written: it
    /// fails closed, and if it cannot be written the whole folder goes
    /// (`read()` gives empty for a missing file).
    private func write(_ snapshot: ShelfSnapshot, images: [String: Data], to store: ShelfStore) {
        if snapshot != .empty, images.isEmpty, snapshot == store.read() { return }
        do { try store.write(snapshot, images: images) } catch {
            // shortcut: a failed non-empty write leaves the previous snapshot; the next Home load writes again.
            if snapshot == .empty { try? FileManager.default.removeItem(at: store.directory) }
        }
        #if os(tvOS)
        TVTopShelfContentProvider.topShelfContentDidChange()
        #endif
    }

    /// The picture filling 1280 × 720 (centred crop), as JPEG at quality 0.8.
    nonisolated static func jpeg(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        guard w > 0, h > 0 else { return nil }
        let scale = max(CGFloat(width) / w, CGFloat(height) / h)
        let size = CGSize(width: w * scale, height: h * scale)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: (CGFloat(width) - size.width) / 2, y: (CGFloat(height) - size.height) / 2,
                                       width: size.width, height: size.height))
        guard let resized = context.makeImage() else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, resized, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }
}
