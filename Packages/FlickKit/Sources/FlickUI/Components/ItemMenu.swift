import SwiftUI
import FlickCore

/// The context menu of a media item: only what a viewer needs (open, go to
/// the series or season, watched, favourite). Library admin actions live in
/// the server's own UI. The system menu (right-click, long press, Siri
/// Remote hold) replaces the desktop's custom one: it is glass already and
/// handles placement, keyboard and Back.
///
/// Play / Resume / Start over arrive with the player (chantier 2).
struct ItemMenu: View {
    var item: MediaItem
    @Environment(AppModel.self) private var app: AppModel?
    @Environment(Router.self) private var router: Router?

    static func entries(for item: MediaItem) -> [Entry] {
        var entries: [Entry] = [Entry(id: "open", label: item.kind.isPlayable ? L("Details") : L("Open"), icon: "info.circle")]
        if item.episode?.series != nil { entries.append(Entry(id: "series", label: L("Go to series"), icon: "tv")) }
        if item.episode?.season != nil { entries.append(Entry(id: "season", label: L("Go to season"), icon: "square.stack")) }
        entries.append(Entry(id: "played", label: item.user.played ? L("Mark as unwatched") : L("Mark as watched"), icon: "checkmark",
                             separated: true))
        entries.append(Entry(id: "favorite", label: item.user.favorite ? L("Remove from favourites") : L("Add to favourites"),
                             icon: item.user.favorite ? "heart.fill" : "heart"))
        return entries
    }

    struct Entry: Hashable {
        var id: String
        var label: String
        var icon: String
        var separated = false
    }

    var body: some View {
        ForEach(Self.entries(for: item), id: \.id) { entry in
            if entry.separated { Divider() }
            Button(entry.label, systemImage: entry.icon) { run(entry.id) }
        }
    }

    private func run(_ id: String) {
        let section = router?.section ?? ""
        switch id {
        case "open": router?.go(.item(item.id, section: section))
        case "series": if let series = item.episode?.series { router?.go(.item(series, section: section)) }
        case "season": if let season = item.episode?.season { router?.go(.item(season, section: section)) }
        case "played": Task { await app?.toggle(.played, of: item) }
        case "favorite": Task { await app?.toggle(.favorite, of: item) }
        default: break
        }
    }
}
