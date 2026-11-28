import Testing
import FlickCore
@testable import FlickUI

private let ref = ItemRef(server: ServerID(), key: "42")
private let library = ItemRef(server: ServerID(), key: "lib")

@MainActor @Suite struct NavigationTests {
    @Test func startsHomeAtTopLevel() {
        let router = Router()
        #expect(router.current == .home)
        #expect(router.path.isEmpty)
        #expect(router.section == "home")
    }

    @Test func debugBelongsToSettings() {
        let router = Router()
        router.go(.settings(section: "advanced"))
        router.go(.debug)
        #expect(router.current == .debug && router.section == "settings")
        router.back()
        #expect(router.current == .settings(section: "advanced") && router.section == "settings")
    }

    @Test func backAtTopLevelDoesNothing() {
        let router = Router()
        router.go(.libraries(kind: .movies))
        router.back()
        #expect(router.current == .libraries(kind: .movies))
        #expect(router.path.isEmpty)
        #expect(router.section == "movies")
    }

    @Test func backClosesTheDialogFirst() {
        let router = Router()
        router.go(.item(ref, section: router.section))
        router.present(dialog: "add-server")
        router.back()
        #expect(router.dialog == nil)
        #expect(router.path == [.item(ref, section: "home")])
        router.back()
        #expect(router.path.isEmpty)
        #expect(router.current == .home)
    }

    /// D9: the player is an overlay of the router. Back closes the dialog,
    /// then the player, then goes down the stack.
    @Test func backClosesTheDialogThenThePlayerThenPops() {
        let router = Router()
        router.go(.item(ref, section: router.section))
        router.play(PlayIntent(item: ref, startMs: 1_000))
        #expect(router.player == PlayIntent(item: ref, startMs: 1_000))
        router.present(dialog: "confirm")
        router.back()
        #expect(router.dialog == nil)
        #expect(router.player != nil)
        router.back()
        #expect(router.player == nil)
        #expect(router.path == [.item(ref, section: "home")])
        router.back()
        #expect(router.path.isEmpty)
        #expect(router.current == .home)
        // Closing the player itself leaves the stack alone; opening a page closes it.
        router.go(.item(ref, section: "home"))
        router.play(PlayIntent(item: ref))
        router.closePlayer()
        #expect(router.player == nil)
        #expect(router.current == .item(ref, section: "home"))
        router.play(PlayIntent(item: ref))
        router.go(.search)
        #expect(router.player == nil)
        // At the top level, Back still closes the player.
        router.play(PlayIntent(item: ref))
        #expect(router.hasAppHistory == false)
        router.back()
        #expect(router.player == nil)
    }

    @Test func aDialogThatCannotBeDismissedStaysOnBack() {
        let router = Router()
        router.present(dialog: "signing-in", dismissible: false)
        router.back()
        #expect(router.dialog?.id == "signing-in")
        router.dismissDialog("signing-in")
        #expect(router.dialog == nil)
    }

    @Test func detailKeepsTheSectionItWasOpenedFrom() {
        let router = Router()
        router.go(.libraries(kind: .movies))
        router.go(.library(library))
        // A drill-down stays in the section it was opened from.
        #expect(router.section == "movies")
        router.go(.item(ref, section: router.section))
        #expect(router.section == "movies")
        router.back()
        #expect(router.section == "movies")
        #expect(router.current == .library(library))
    }

    /// `navSection`: `/search/genre` belongs to Search whatever it was opened from.
    @Test func genreOpenedFromAMovieDetailHighlightsSearch() {
        let router = Router()
        router.go(.libraries(kind: .movies))
        router.go(.item(ref, section: router.section))
        router.go(.genre(.movie, "Drama"))
        #expect(router.section == "search")
        router.back()
        #expect(router.section == "movies")
    }

    /// One router per window: navigating or presenting in one leaves the other alone.
    @Test func routersAreIndependent() {
        let a = Router(), b = Router()
        a.go(.search)
        a.go(.genre(.movie, "Drama"))
        b.present(dialog: "add-server")
        a.back()
        #expect(b.dialog?.id == "add-server")
        #expect(b.current == .home)
        #expect(a.current == .search)
    }

    @Test func topLevelDestinationsReplaceTheStack() {
        let router = Router()
        router.go(.item(ref, section: "home"))
        router.go(.search)
        #expect(router.path.isEmpty)
        #expect(router.current == .search)
        #expect(router.section == "search")
        router.go(.genre(.movie, "Drama"))
        #expect(router.section == "search")
        router.go(.settings(section: "servers"))
        #expect(router.root == .settings(section: "servers"))
        #expect(router.section == "settings")
    }

    /// Port of `history.test.ts`: "is true only past the first in-app entry".
    @Test func hasAppHistoryIsTrueOnlyPastTheFirstInAppEntry() {
        let router = Router()
        #expect(!router.hasAppHistory)
        router.go(.libraries(kind: nil))
        #expect(!router.hasAppHistory)
        router.go(.library(library))
        #expect(router.hasAppHistory)
        router.go(.item(ref, section: router.section))
        #expect(router.hasAppHistory)
        router.back()
        router.back()
        #expect(!router.hasAppHistory)
    }

    /// `goBack`: with no history of ours behind, Back goes Home instead of leaving.
    @Test func goBackFallsBackToHome() {
        let router = Router()
        router.go(.item(ref, section: "home"))
        router.goBack()
        #expect(router.current == .home)
        router.go(.search)
        router.goBack()
        #expect(router.current == .home)
        #expect(router.section == "home")
    }
}
