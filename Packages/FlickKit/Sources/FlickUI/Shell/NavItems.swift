import FlickCore
import FlickCatalog

/// A navigation entry (sidebar, phone tab bar, tvOS tabs).
struct NavItem: Hashable, Identifiable, Sendable {
    var id: String
    var route: Route
    var label: String
    /// SF Symbol standing in for the desktop's Lucide icon.
    var icon: String
}

/// Port of `shell/navItems.ts`: navigation adapts to what the servers offer.
enum NavItems {
    /// The entries to show. Movies and TV Shows only appear when a library of
    /// that kind exists.
    ///
    /// Favourites shows with a connected server that is not turned off (Jellyfin
    /// favourites, or the Plex user's Watchlist). Watch Together and Admin
    /// (chantier 5) have no screen yet and stay hidden; `servers` will drive
    /// Admin (`user.isAdmin`).
    static func items(libraries: [ServerLibraries], servers: [ServerEntry]) -> [NavItem] {
        func has(_ kind: LibraryKind) -> Bool { libraries.contains { $0.libraries.contains { $0.kind == kind } } }
        var items = [NavItem(id: "home", route: .home, label: L("Home"), icon: "house")]
        if has(.movies) { items.append(NavItem(id: "movies", route: .libraries(kind: .movies), label: L("Movies"), icon: "movieclapper")) }
        if has(.shows) { items.append(NavItem(id: "shows", route: .libraries(kind: .shows), label: L("TV Shows"), icon: "tv")) }
        items.append(NavItem(id: "libraries", route: .libraries(kind: nil), label: L("Libraries"), icon: "square.grid.2x2"))
        if servers.contains(where: { $0.connected && !$0.server.disabled }) {
            items.append(NavItem(id: "favorites", route: .favorites, label: L("Favourites"), icon: "heart"))
        }
        items.append(NavItem(id: "search", route: .search, label: L("Search"), icon: "magnifyingglass"))
        items.append(NavItem(id: "settings", route: .settings(section: nil), label: L("Settings"), icon: "gearshape"))
        return items
    }

    /// Port of `navSection`: which entry a page belongs to. A detail page has
    /// no section of its own: it stays in the one it was opened from, and
    /// belongs to Home when opened directly.
    static func section(for route: Route) -> String {
        switch route {
        case .home: "home"
        case .item(_, let from): from.isEmpty ? "home" : from
        case .libraries(let kind): kind == .movies ? "movies" : kind == .shows ? "shows" : "libraries"
        // The desktop carries the library's kind in the URL; Swift keeps the
        // section a library was opened from instead (see `Router.go`).
        case .library: "libraries"
        // Kept from where it was opened (`Router.go`); Home when it is shown directly.
        case .person: "home"
        case .favorites: "favorites"
        case .search, .genre: "search"
        case .settings: "settings"
        }
    }
}
