import Testing
import Foundation
import FlickCore
@testable import FlickUI

private let server = ServerID()

private func date(_ text: String) -> CalendarDate { CalendarDate(text)! }

private func credit(_ tmdb: String, _ title: String, _ year: Int, _ votes: Int, kind: ItemKind = .movie) -> KnownFor {
    KnownFor(kind: kind, title: title, year: year, tmdbID: tmdb, voteCount: votes)
}

private func item(_ id: String, _ kind: ItemKind, tmdb: String? = nil, title: String? = nil, year: Int? = nil) -> MediaItem {
    MediaItem(id: ItemRef(server: server, key: id), kind: kind, title: title ?? id, year: year, externalIds: ExternalIds(tmdb: tmdb))
}

private func details(birth: String? = nil, death: String? = nil, birthplace: String? = nil) -> PersonDetails {
    PersonDetails(name: "", birth: birth.map(date), death: death.map(date), birthplace: birthplace, tmdb: .used)
}

/// Port of `lib/person.test.ts` (`personPath` is `Route.person`).
@Suite struct PersonTests {
    @Test func theRouteKeepsTheNameAndTheTitleItWasOpenedFrom() {
        let person = ItemRef(server: server, key: "p1")
        let from = ItemRef(server: server, key: "m1")
        let route = Route.person(person, name: "Tom Hanks", from: from)
        guard case .person(let id, let name, let origin) = route else { Issue.record("not a person route"); return }
        #expect(id == person && name == "Tom Hanks" && origin == from)
        #expect(Route.person(person, name: "Tom Hanks", from: nil) != route)
        #expect(!route.isTopLevel)
    }

    @MainActor @Test func aPersonPageStaysInTheSectionItWasOpenedFrom() {
        let router = Router()
        router.go(.libraries(kind: .movies))
        router.go(.person(ItemRef(server: server, key: "p1"), name: "Tom Hanks", from: nil))
        #expect(router.section == "movies")
        router.back()
        #expect(router.section == "movies")
    }

    @Test func computesAges() {
        #expect(PersonText.age(birth: date("1956-07-09"), until: date("2026-07-08")) == 69)
        #expect(PersonText.age(birth: date("1956-07-09"), until: date("2026-07-09")) == 70)
    }

    @Test func writesTheLifeLine() {
        let today = date("2026-09-28")
        #expect(PersonText.lifeLine(details(birth: "1956-07-09", birthplace: "Concord"), today: today) == "Born 9 July 1956 (age 70) · Concord")
        #expect(PersonText.lifeLine(details(birth: "1932-04-10", death: "2016-12-28"), today: today) == "1932 – 2016 (aged 84)")
        #expect(PersonText.lifeLine(details(death: "2016-12-28"), today: today) == "Died 28 December 2016")
        #expect(PersonText.lifeLine(details(), today: today) == nil)
    }

    @Test func keepsKnownForTitlesNotOnTheServersMostVotedFirstTwentyAtMost() {
        let credits = [credit("13", "Forrest Gump", 1994, 900), credit("862", "Toy Story", 1995, 800), credit("7", "Big", 1988, 100)]
        let onServers = [item("a", .movie, tmdb: "13"), item("b", .movie, title: "Big", year: 1988)]
        #expect(PersonText.alsoKnownFor(credits, onServers: onServers).map(\.title) == ["Toy Story"])
        let many = (0..<30).map { credit(String($0), "T\($0)", 2000, 30 - $0) }
        #expect(PersonText.alsoKnownFor(many, onServers: []).count == 20)
        #expect(PersonText.alsoKnownFor(many, onServers: []).first?.title == "T0")
    }

    @Test func doesNotConfuseAMovieAndASeriesSharingATMDBID() {
        let show = credit("1399", "Game of Thrones", 2011, 900, kind: .series)
        #expect(PersonText.alsoKnownFor([show], onServers: [item("m", .movie, tmdb: "1399", title: "Some Movie", year: 1999)]).map(\.title) == ["Game of Thrones"])
    }

    @Test func waitsForTheServersTitlesBeforeSayingWhatTheyLack() {
        #expect(PersonText.alsoKnownFor([credit("13", "Forrest Gump", 1994, 900)], onServers: nil).isEmpty)
    }

    @Test func matchesTitlesWithoutCaseOrAccents() {
        let credits = [credit("1", "AMÉLIE", 2001, 5)]
        #expect(PersonText.alsoKnownFor(credits, onServers: [item("a", .movie, title: "Amelie", year: 2001)]).isEmpty)
    }

    @Test func splitsTheServersTitlesIntoShelves() {
        let shelves = PersonText.personShelves([item("s", .series), item("m", .movie)])
        #expect(shelves.map { [$0.title] + $0.items.map(\.id.key) } == [["Movies", "m"], ["TV Shows", "s"]])
        #expect(PersonText.personShelves([item("s", .series)]).map(\.title) == ["TV Shows"])
    }

    @Test func picksTheTMDBLanguage() {
        #expect(PersonText.uiLanguage("fr", system: "en-US") == "fr")
        #expect(PersonText.uiLanguage(nil, system: "fr-FR") == "fr-FR")
        #expect(PersonText.uiLanguage("", system: "fr-FR") == "fr-FR")
        #expect(PersonText.uiLanguage(nil, system: nil) == "en-US")
    }
}
