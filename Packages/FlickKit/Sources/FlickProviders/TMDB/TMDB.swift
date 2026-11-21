import Foundation
import FlickCore
import FlickNet

/// TMDB client for person pages: biographies, photos, filmographies, and the
/// cast of a title (to tell namesakes apart). Pure: no cache, no key storage;
/// the catalog owns both. Port of `DESK/crates/providers/tmdb/src/lib.rs`.
public enum TitleKind: Sendable, Equatable {
    case movie, tv
}

public struct PersonRef: Hashable, Codable, Sendable {
    public var id: Int
    public var name: String
    public var popularity: Double

    public init(id: Int, name: String, popularity: Double) {
        self.id = id
        self.name = name
        self.popularity = popularity
    }
}

public struct TMDBPerson: Hashable, Codable, Sendable {
    public var id: Int
    public var name: String
    public var biography: String?
    public var birthday: CalendarDate?
    public var deathday: CalendarDate?
    public var placeOfBirth: String?
    public var department: String?
    public var profilePath: String?
    public var knownFor: [KnownFor]

    public init(
        id: Int, name: String, biography: String? = nil, birthday: CalendarDate? = nil, deathday: CalendarDate? = nil,
        placeOfBirth: String? = nil, department: String? = nil, profilePath: String? = nil, knownFor: [KnownFor] = []
    ) {
        self.id = id
        self.name = name
        self.biography = biography
        self.birthday = birthday
        self.deathday = deathday
        self.placeOfBirth = placeOfBirth
        self.department = department
        self.profilePath = profilePath
        self.knownFor = knownFor
    }
}

public struct TMDB: Sendable {
    public static let api = URL(string: "https://api.themoviedb.org/3/")!
    static let images = "https://image.tmdb.org/t/p/"
    static let imageSizes: Set<String> = ["w185", "h632", "w342"]
    static let fallbackLanguage = "en-US"
    /// Talk shows and documentaries list people as themselves.
    static let selfRoles: Set<String> = ["self", "himself", "herself", "themselves"]

    private enum Key: Sendable {
        /// v3: `api_key` query parameter (masked by `Redact`).
        case v3(String)
        /// v4 read access token: `Authorization: Bearer`.
        case v4(String)
    }

    private let http: HTTPClient
    private let key: Key
    private let base: URL

    /// A v3 key (32 hex characters) or a v4 read access token (a JWT); anything else is refused.
    public init(http: HTTPClient, key: String, base: URL = TMDB.api) throws(FlickError) {
        self.http = http
        self.key = try Self.parseKey(key)
        self.base = base
    }

    private static func parseKey(_ raw: String) throws(FlickError) -> Key {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.utf8.count == 32, key.utf8.allSatisfy({ Self.isASCIIAlphanumeric($0) && ($0 <= 57 || ($0 | 0x20) <= UInt8(ascii: "f")) }) {
            return .v3(key)
        }
        if key.split(separator: ".", omittingEmptySubsequences: false).count == 3, key.utf8.count > 40,
           !key.contains(where: \.isWhitespace) {
            return .v4(key)
        }
        throw .invalid(FlickCode.srvTMDBKey.tag("This is not a TMDB key. Use the v3 API key or the v4 read access token from your TMDB account."))
    }

    private func request(_ path: String, _ query: [(String, String)] = []) -> URLRequest {
        var pairs = query
        if case .v3(let k) = key { pairs.append(("api_key", k)) }
        var request = URLRequest(url: base.joining(path).appendingQuery(pairs))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if case .v4(let token) = key { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }

    /// Validates the key (Settings > Metadata > Test).
    public func check() async throws(FlickError) {
        _ = try await http.data(for: request("authentication"))
    }

    public func person(id: Int, language: String) async throws(FlickError) -> TMDBPerson {
        let dto: TMDBDTO.Person = try await http.json(for: request("person/\(id)", [("language", language), ("append_to_response", "combined_credits")]))
        var person = Self.mapPerson(dto)
        if person.biography == nil, language != Self.fallbackLanguage {
            // Best-effort: the first answer stands on its own.
            if let english: TMDBDTO.Person = try? await http.json(for: request("person/\(id)", [("language", Self.fallbackLanguage)])) {
                person.biography = Self.nonEmpty(english.biography)
            }
        }
        return person
    }

    public func castOf(_ kind: TitleKind, tmdbID: String) async throws(FlickError) -> [PersonRef] {
        let path = switch kind {
        case .movie: "movie/\(tmdbID)/credits"
        case .tv: "tv/\(tmdbID)/aggregate_credits"
        }
        let cast: TMDBDTO.Cast = try await http.json(for: request(path))
        return (cast.cast + cast.crew).map(Self.hit)
    }

    public func searchPerson(_ name: String) async throws(FlickError) -> [PersonRef] {
        let search: TMDBDTO.Search = try await http.json(for: request("search/person", [("query", name)]))
        return search.results.map(Self.hit)
    }

    /// The TMDB id of the person named `name`: found in the cast of the title
    /// the person was opened from (tells namesakes apart, even when the server
    /// keeps one record per name); else a TMDB id the server knows; else the
    /// most popular namesake. A cast that cannot be read falls through.
    public func identify(name: String, from: (kind: TitleKind, tmdbID: String)?, known: String?) async throws(FlickError) -> Int? {
        if let from, let cast = try? await castOf(from.kind, tmdbID: from.tmdbID), let found = Self.pickByName(cast, name: name) {
            return found
        }
        if let known, let id = Int(known) { return id }
        return Self.pickByName(try await searchPerson(name), name: name)
    }

    /// The most popular person whose normalised name equals `name`.
    public static func pickByName(_ people: [PersonRef], name: String) -> Int? {
        let key = TextRules.normalizeName(name)
        var best: PersonRef?
        for p in people where TextRules.normalizeName(p.name) == key {
            if best == nil || p.popularity >= best!.popularity { best = p }
        }
        return best?.id
    }

    /// `https://image.tmdb.org/t/p/<size>/<file>` for `"<size>/<file>"`, only for
    /// the sizes Flick uses and a plain TMDB file name.
    public static func imageURL(_ rest: String) -> URL? {
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        let size = String(rest[..<slash])
        let file = String(rest[rest.index(after: slash)...])
        guard let dot = file.lastIndex(of: ".") else { return nil }
        let stem = file[..<dot]
        let ext = file[file.index(after: dot)...]
        guard imageSizes.contains(size), ext == "jpg" || ext == "png", !stem.isEmpty,
              stem.utf8.allSatisfy({ Self.isASCIIAlphanumeric($0) || $0 == UInt8(ascii: "_") || $0 == UInt8(ascii: "-") })
        else { return nil }
        return URL(string: "\(images)\(size)/\(file)")
    }

    // MARK: Mapping

    private static func isASCIIAlphanumeric(_ b: UInt8) -> Bool {
        (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b)
    }

    private static func hit(_ h: TMDBDTO.PersonHit) -> PersonRef {
        PersonRef(id: h.id, name: h.name, popularity: h.popularity)
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    /// "Self", "Self - Host", "Himself (archive footage)"... but not "Selma".
    static func playsOneself(_ role: String) -> Bool {
        let first = role.split(omittingEmptySubsequences: false, whereSeparator: { !$0.isLetter }).first ?? ""
        return selfRoles.contains(first.lowercased())
    }

    static func mapPerson(_ p: TMDBDTO.Person) -> TMDBPerson {
        let credits = p.combinedCredits ?? TMDBDTO.Credits.empty
        var known: [KnownFor] = []
        for (credit, crew) in credits.cast.map({ ($0, false) }) + credits.crew.map({ ($0, true) }) {
            let kind: ItemKind
            switch credit.mediaType {
            case "movie": kind = .movie
            case "tv": kind = .series
            default: continue
            }
            let role = nonEmpty(crew ? credit.job : credit.character)
            if !crew, let role, playsOneself(role) { continue }
            let tmdbID = String(credit.id)
            if known.contains(where: { $0.kind == kind && $0.tmdbID == tmdbID }) { continue }
            let released = kind == .movie ? credit.releaseDate : credit.firstAirDate
            known.append(KnownFor(
                kind: kind, title: credit.title ?? credit.name ?? "", year: released.flatMap(CalendarDate.init)?.year,
                role: role, poster: credit.posterPath, tmdbID: tmdbID, voteCount: credit.voteCount
            ))
        }
        // Stable: equal votes keep the cast-then-crew order.
        let sorted = known.enumerated().sorted { ($0.element.voteCount, $1.offset) > ($1.element.voteCount, $0.offset) }.map(\.element)
        return TMDBPerson(
            id: p.id, name: p.name, biography: nonEmpty(p.biography),
            birthday: p.birthday.flatMap(CalendarDate.init), deathday: p.deathday.flatMap(CalendarDate.init),
            placeOfBirth: nonEmpty(p.placeOfBirth), department: nonEmpty(p.knownForDepartment),
            profilePath: p.profilePath, knownFor: sorted
        )
    }
}

extension TMDBDTO.Credits {
    static let empty = TMDBDTO.Credits(cast: [], crew: [])

    init(cast: [TMDBDTO.Credit], crew: [TMDBDTO.Credit]) {
        self.cast = cast
        self.crew = crew
    }
}

/// Never prints the key: one `print(tmdb)` in a log line must not leak it.
extension TMDB: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String {
        let kind = switch key {
        case .v3: "V3(***)"
        case .v4: "V4(***)"
        }
        return "TMDB(key: \(kind), base: \(base.absoluteString))"
    }

    public var debugDescription: String { description }
}

/// The person page: TMDB first, the server's own data where TMDB has none.
public func mergeDetails(name: String, server: PersonInfo?, tmdb: TMDBPerson?, used: TMDBUse) -> PersonDetails {
    PersonDetails(
        name: tmdb?.name ?? server?.name ?? name,
        department: tmdb?.department,
        biography: tmdb?.biography ?? server?.overview,
        birth: tmdb?.birthday ?? server?.birth,
        death: tmdb?.deathday ?? server?.death,
        birthplace: tmdb?.placeOfBirth ?? server?.birthplace,
        photo: tmdb?.profilePath.map { PersonPhoto.tmdb(path: $0) } ?? server?.image.map { PersonPhoto.server(image: $0) },
        knownFor: tmdb?.knownFor ?? [],
        tmdb: used
    )
}
