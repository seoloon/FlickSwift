import Foundation
import Observation
import FlickCore
import FlickCatalog

/// Where a person's page reads from: the people service, or fixed content in
/// the debug demo.
struct PersonSource: Sendable {
    var server: @MainActor @Sendable (_ person: ItemRef, _ name: String) async -> PersonDetails
    var details: @MainActor @Sendable (_ person: ItemRef, _ name: String, _ from: ItemRef?, _ language: String) async -> PersonDetails
    var items: @MainActor @Sendable (_ person: ItemRef, _ name: String) async -> Aggregated<[MediaItem]>

    @MainActor static func live(_ people: PeopleService) -> PersonSource {
        PersonSource(server: { await people.personServer($0, name: $1) },
                     details: { await people.personDetails($0, name: $1, from: $2, language: $3) },
                     items: { await people.personItems($0, name: $1) })
    }
}

/// What a person's page shows: the server's own data first (fast), then
/// TMDB's, and the titles on every server, each part as soon as it is
/// ready. Port of the data side of `PersonPage.tsx`.
@MainActor @Observable
final class PersonModel {
    let person: ItemRef
    let name: String
    let from: ItemRef?

    private(set) var basics: PersonDetails?
    private(set) var tmdb: PersonDetails?
    /// The person's titles on the servers; `nil` until they answered.
    private(set) var items: [MediaItem]?
    private(set) var issues: [ServerIssue] = []

    @ObservationIgnored private let source: PersonSource

    init(person: ItemRef, name: String, from: ItemRef?, source: PersonSource) {
        self.person = person
        self.name = name
        self.from = from
        self.source = source
    }

    /// TMDB's details when they came, else the server's.
    var shown: PersonDetails? { tmdb ?? basics }
    var shownName: String { shown?.name ?? name }
    /// Nothing to draw yet: the page waits for its first answer (`Screen ready`).
    var ready: Bool { shown != nil || items != nil }

    /// TMDB's photo, else the server's; one that fails to load gives way to the next.
    var photos: [PersonPhoto] { [tmdb?.photo, basics?.photo].compactMap { $0 } }

    /// TMDB titles the servers lack, once the servers' own titles are known.
    var known: [KnownFor] {
        guard let tmdb else { return [] }
        return PersonText.alsoKnownFor(tmdb.knownFor, onServers: items)
    }

    var shelves: [PersonShelf] { PersonText.personShelves(items ?? []) }

    /// TMDB did not contribute for lack of a key (the page offers Settings).
    var needsKey: Bool { tmdb?.tmdb == .noKey }
    var tmdbUsed: Bool { tmdb?.tmdb == .used }

    func load(language: String) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.loadBasics() }
            group.addTask { await self.loadTMDB(language: language) }
            group.addTask { await self.loadItems() }
        }
    }

    private func loadBasics() async {
        let found = await source.server(person, name)
        if !Task.isCancelled { basics = found }
    }

    private func loadTMDB(language: String) async {
        let found = await source.details(person, name, from, language)
        if !Task.isCancelled { tmdb = found }
    }

    private func loadItems() async {
        let found = await source.items(person, name)
        guard !Task.isCancelled else { return }
        items = found.data
        issues = found.issues
    }
}
