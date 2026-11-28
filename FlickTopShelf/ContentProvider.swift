import Foundation
import TVServices
import FlickShelf

/// The Top Shelf (§3.7): the snapshot the app last wrote in the App Group
/// (`TopShelfWriter`), as sections of 16:9 tiles. Select opens the title's
/// page, Play plays it (`flick://` links). No container (the App Group is not
/// on the account yet) or an empty snapshot: no content, the static image shows.
/// Links `FlickShelf` only, never `FlickUI`.
final class ContentProvider: TVTopShelfContentProvider {
    // Xcode's own template form of the override.
    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        Self.content()
    }

    private static func content() -> (any TVTopShelfContent)? {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ShelfStore.appGroup)
        else { return nil }
        let store = ShelfStore(container: container)
        let sections = store.read().sections.map { section in
            let collection = TVTopShelfItemCollection(items: section.items.map { tile($0, store: store) })
            collection.title = section.title
            return collection
        }
        return sections.isEmpty ? nil : TVTopShelfSectionedContent(sections: sections)
    }

    private static func tile(_ item: ShelfSnapshot.Item, store: ShelfStore) -> TVTopShelfSectionedItem {
        let tile = TVTopShelfSectionedItem(identifier: item.id)
        tile.title = [item.title, item.subtitle].compactMap { $0 }.joined(separator: " · ")
        tile.imageShape = .hdtv
        if let url = store.imageURL(item) {
            tile.setImageURL(url, for: .screenScale1x)
            tile.setImageURL(url, for: .screenScale2x)
        }
        if let progress = item.progress { tile.playbackProgress = progress }
        tile.displayAction = TVTopShelfAction(url: item.open)
        tile.playAction = TVTopShelfAction(url: item.play)
        return tile
    }
}
