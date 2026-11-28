import SwiftUI
import FlickCore

/// The context menu of a media item: only what a viewer needs (play, resume,
/// start over, open, go to the series or season, watched, favourite). Port
/// of `components/tv/ItemMenu.tsx`. Library admin actions live in
/// the server's own UI. The system menu (right-click, long press, Siri
/// Remote hold) replaces the desktop's custom one: it is glass already and
/// handles placement, keyboard and Back.
///
/// Resume and Start over are always offered for a started title, whatever
/// the *Resume* setting: it only decides the page's buttons (D11).
struct ItemMenu: View {
    var item: MediaItem
    @Environment(AppModel.self) private var app: AppModel?
    @Environment(Router.self) private var router: Router?

    static func entries(for item: MediaItem) -> [Entry] {
        var entries: [Entry] = []
        if item.kind.isPlayable {
            let resuming = item.user.positionMs > 0
            entries.append(Entry(id: "play", label: resuming ? DetailView.resumeLabel(item) : L("Play"), icon: "play.fill"))
            if resuming { entries.append(Entry(id: "restart", label: L("Start over"), icon: "arrow.counterclockwise")) }
        }
        entries.append(Entry(id: "open", label: item.kind.isPlayable ? L("Details") : L("Open"), icon: "info.circle"))
        if item.episode?.series != nil { entries.append(Entry(id: "series", label: L("Go to series"), icon: "tv")) }
        if item.episode?.season != nil { entries.append(Entry(id: "season", label: L("Go to season"), icon: "square.stack")) }
        entries.append(Entry(id: "played", label: item.user.played ? L("Mark as unwatched") : L("Mark as watched"), icon: "checkmark",
                             separated: true))
        entries.append(Entry(id: "favorite", label: item.user.favorite ? L("Remove from favourites") : L("Add to favourites"),
                             icon: item.user.favorite ? "heart.fill" : "heart"))
        return entries
    }

    /// The playback an entry opens (`playPath`): Play / Resume from the
    /// resume point, Start over from 0; `nil` for the others.
    static func intent(for id: String, of item: MediaItem) -> PlayIntent? {
        switch id {
        case "play": PlayIntent(item: item.id, startMs: item.user.positionMs, lookForPrerolls: true)
        case "restart": PlayIntent(item: item.id, startMs: 0, lookForPrerolls: true)
        default: nil
        }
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
        if let intent = Self.intent(for: id, of: item) {
            router?.play(intent)
            return
        }
        let section = router?.section ?? ""
        switch id {
        case "open": router?.go(.item(item.id, section: section))
        case "series": if let series = item.episode?.series { router?.go(.item(series, section: section)) }
        case "season": if let season = item.episode?.season { router?.go(.item(season, section: section)) }
        case "played":
            Task { if await app?.toggle(.played, of: item) == true { Haptic.success() } }
        case "favorite":
            Task { if await app?.toggle(.favorite, of: item) == true { Haptic.success() } }
        default: break
        }
    }
}
