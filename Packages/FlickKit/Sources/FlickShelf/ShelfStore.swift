import Foundation

/// The Top Shelf snapshot on disk, in the App Group's container: `shelf.json`
/// and its pictures under `TopShelf/`. The app writes it, the extension reads it.
public struct ShelfStore: Sendable {
    /// Shared by the tvOS app and `FlickTopShelf` (both need the entitlement).
    public static let appGroup = "group.com.seoloon.flick"

    public let directory: URL

    public init(container: URL) {
        directory = container.appending(path: "TopShelf", directoryHint: .isDirectory)
    }

    private var snapshotFile: URL { directory.appending(path: "shelf.json") }
    public var imagesDirectory: URL { directory.appending(path: "Images", directoryHint: .isDirectory) }

    /// The picture of `item`; `nil` for a name that is not a plain file name.
    public func imageURL(_ item: ShelfSnapshot.Item) -> URL? {
        Self.isPlain(item.image) ? imagesDirectory.appending(path: item.image) : nil
    }

    /// Writes the pictures, then the snapshot (each atomically), then removes
    /// every picture the snapshot no longer names.
    public func write(_ snapshot: ShelfSnapshot, images: [String: Data]) throws {
        let files = FileManager.default
        try files.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
        for (name, data) in images where Self.isPlain(name) {
            try data.write(to: imagesDirectory.appending(path: name), options: .atomic)
        }
        try JSONEncoder().encode(snapshot).write(to: snapshotFile, options: .atomic)
        let named = Set(snapshot.sections.flatMap { $0.items.map(\.image) })
        for file in try files.contentsOfDirectory(at: imagesDirectory, includingPropertiesForKeys: nil)
        where !named.contains(file.lastPathComponent) {
            try? files.removeItem(at: file)
        }
    }

    /// The last snapshot written; empty when there is none or it cannot be read.
    public func read() -> ShelfSnapshot {
        guard let data = try? Data(contentsOf: snapshotFile),
              let snapshot = try? JSONDecoder().decode(ShelfSnapshot.self, from: data) else { return .empty }
        return snapshot
    }

    /// No folder part: a name can never reach outside the images folder.
    private static func isPlain(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\")
    }
}
