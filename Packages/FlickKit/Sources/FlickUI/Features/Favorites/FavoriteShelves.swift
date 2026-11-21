import FlickCore

/// One shelf of the Favourites screen.
struct FavoriteShelf: Equatable {
    var title: String
    var shape: MediaCard.Shape
    var items: [MediaItem]
}

/// Port of `favoriteShelves` (`lib/favorites.ts`): favourites split by kind in
/// a fixed order; kinds without a shelf of their own go to "Other", and a
/// shelf without titles is left out.
func favoriteShelves(_ items: [MediaItem]) -> [FavoriteShelf] {
    let groups: [(kinds: [ItemKind], title: String, shape: MediaCard.Shape)] = [
        ([.movie], L("Movies"), .poster),
        ([.series], L("TV Shows"), .poster),
        ([.episode], L("Episodes"), .thumb),
        ([.collection], L("Collections"), .poster),
    ]
    let known = Set(groups.flatMap(\.kinds))
    var shelves = groups.map { g in FavoriteShelf(title: g.title, shape: g.shape, items: items.filter { g.kinds.contains($0.kind) }) }
    shelves.append(FavoriteShelf(title: L("Other"), shape: .poster, items: items.filter { !known.contains($0.kind) }))
    return shelves.filter { !$0.items.isEmpty }
}

/// The listed titles that are still favourites once the hearts toggled from
/// the app are applied (`AppModel.overridden`): one un-favourited from its
/// page is gone on return, as the desktop's refetch does.
func visibleFavorites(_ items: [MediaItem], overridden: (MediaItem) -> MediaItem) -> [MediaItem] {
    items.filter { overridden($0).user.favorite }
}
