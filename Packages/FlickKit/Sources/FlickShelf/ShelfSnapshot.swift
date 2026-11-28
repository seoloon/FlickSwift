import Foundation

/// What the Top Shelf shows (§3.7): the active profile's Continue Watching
/// and Next Up, written by the app, read by the `FlickTopShelf` extension.
/// Holds titles, picture file names and `flick://` links only: never a
/// token, a server address or any other URL.
public struct ShelfSnapshot: Codable, Equatable, Sendable {
    /// At most this many items per section.
    public static let maxItems = 10

    public var sections: [Section]

    public struct Section: Codable, Equatable, Sendable {
        public var title: String
        public var items: [Item]

        public init(title: String, items: [Item]) {
            self.title = title
            self.items = items
        }
    }

    public struct Item: Codable, Equatable, Sendable {
        public var id: String
        public var title: String
        public var subtitle: String?
        /// A file name in the store's images folder.
        public var image: String
        /// 0…1, `nil` when not started.
        public var progress: Double?
        /// `flick://item?…`
        public var open: URL
        /// `flick://play?…`
        public var play: URL

        public init(id: String, title: String, subtitle: String? = nil, image: String, progress: Double? = nil, open: URL, play: URL) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.image = image
            self.progress = progress
            self.open = open
            self.play = play
        }
    }

    public init(sections: [Section]) {
        self.sections = sections
    }

    public static let empty = ShelfSnapshot(sections: [])

    /// Keeps at most `maxItems` per section and drops the empty ones.
    public static func make(sections: [Section]) -> ShelfSnapshot {
        ShelfSnapshot(sections: sections.compactMap { section in
            section.items.isEmpty ? nil : Section(title: section.title, items: Array(section.items.prefix(maxItems)))
        })
    }
}
