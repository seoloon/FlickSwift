import Foundation
import FlickCore

/// One shelf of a person's page: their titles on the servers, by kind.
struct PersonShelf: Equatable {
    var title: String
    var items: [MediaItem]
}

/// Port of `lib/person.ts`: dates and how the page splits what the servers
/// have from what TMDB knows (pure helpers, tested). `personPath` is
/// `Route.person`.
enum PersonText {
    /// Today as the desktop reads it (the UTC date).
    static func today(_ now: Date = .now) -> CalendarDate {
        let c = utc.dateComponents([.year, .month, .day], from: now)
        return CalendarDate(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1)
    }

    /// Whole years from `birth` to `until`.
    static func age(birth: CalendarDate, until: CalendarDate) -> Int {
        let years = until.year - birth.year
        let before = until.month < birth.month || (until.month == birth.month && until.day < birth.day)
        return before ? years - 1 : years
    }

    /// "Born 9 July 1956 (age 70) · Concord", "1932 – 2016 (aged 84)", or `nil`.
    /// The date is written like the desktop's `en-GB` unless `locale` says otherwise.
    static func lifeLine(_ d: PersonDetails, today: CalendarDate, locale: Locale = Locale(identifier: "en_GB")) -> String? {
        var parts: [String] = []
        if let birth = d.birth, let death = d.death {
            parts.append(L("\(String(birth.year)) – \(String(death.year)) (aged \(age(birth: birth, until: death)))"))
        } else if let birth = d.birth {
            parts.append(L("Born \(longDate(birth, locale)) (age \(age(birth: birth, until: today)))"))
        } else if let death = d.death {
            parts.append(L("Died \(longDate(death, locale))"))
        }
        if let place = d.birthplace, !place.isEmpty { parts.append(place) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// TMDB titles the servers do not have (same kind and TMDB id, or same
    /// title and year), most voted first. Empty until the servers' titles are
    /// known (`nil`), so cards never vanish under the person as they load.
    static func alsoKnownFor(_ credits: [KnownFor], onServers: [MediaItem]?, limit: Int = 20) -> [KnownFor] {
        guard let onServers else { return [] }
        // TMDB numbers movies and series separately: the kind is part of the id.
        struct TMDBKey: Hashable { var kind: ItemKind; var id: String }
        struct TitleKey: Hashable { var title: String; var year: Int? }
        let ids = Set(onServers.compactMap { i in i.externalIds.tmdb.map { TMDBKey(kind: i.kind, id: $0) } })
        let titles = Set(onServers.map { TitleKey(title: TextRules.normalizeName($0.title), year: $0.year) })
        return credits
            .filter { !ids.contains(TMDBKey(kind: $0.kind, id: $0.tmdbID)) && !titles.contains(TitleKey(title: TextRules.normalizeName($0.title), year: $0.year)) }
            .sorted { $0.voteCount > $1.voteCount }
            .prefix(limit)
            .map { $0 }
    }

    static func personShelves(_ items: [MediaItem]) -> [PersonShelf] {
        [PersonShelf(title: L("Movies"), items: items.filter { $0.kind == .movie }),
         PersonShelf(title: L("TV Shows"), items: items.filter { $0.kind == .series })]
            .filter { !$0.items.isEmpty }
    }

    /// The language TMDB answers in (D8): the app's setting, else the system's, else `en-US`.
    static func uiLanguage(_ setting: String?, system: String?) -> String {
        if let setting, !setting.isEmpty { return setting }
        if let system, !system.isEmpty { return system }
        return "en-US"
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private static func longDate(_ date: CalendarDate, _ locale: Locale) -> String {
        let components = DateComponents(calendar: utc, timeZone: utc.timeZone, year: date.year, month: date.month, day: date.day)
        guard let day = utc.date(from: components) else { return date.description }
        return day.formatted(Date.FormatStyle(locale: locale, calendar: utc, timeZone: utc.timeZone).day().month(.wide).year())
    }
}
