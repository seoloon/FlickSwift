import Foundation
import Observation
import OSLog
import FlickCore
import FlickNet
import FlickProviders
import FlickStorage

/// Person pages: server data completed by TMDB (key in the keychain, TMDB
/// answers cached for a week), and a person's titles on every server.
/// Port of `DESK/app/src/commands/people.rs`. The palette of a TMDB photo
/// (`tmdb_palette`) lives with the image pipeline: `ImageLoader.tmdbPalette`.
@MainActor @Observable
public final class PeopleService {
    static let keychainKey = "tmdb-key"
    private static let week = 7 * 24 * 3600
    /// Someone TMDB does not know is asked again after a day, not a week.
    private static let day = 24 * 3600

    /// Whether a valid TMDB key is stored (`tmdb_status`).
    public private(set) var tmdbConnected: Bool

    @ObservationIgnored private var tmdb: TMDB?
    @ObservationIgnored private let catalog: Catalog
    @ObservationIgnored private let cache: MetadataCache
    @ObservationIgnored private var http: HTTPClient
    @ObservationIgnored private let secrets: any SecretsBackend
    @ObservationIgnored private let base: URL
    @ObservationIgnored private let log = Logger(subsystem: "com.seoloon.flick", category: "provider")
    @ObservationIgnored private var personLookups: [ItemRef: Task<PersonInfo?, Never>] = [:]

    public init(catalog: Catalog, cache: MetadataCache, http: HTTPClient, secrets: any SecretsBackend = KeychainBackend(), tmdbBase: URL = TMDB.api) {
        self.catalog = catalog
        self.cache = cache
        self.http = http
        self.secrets = secrets
        self.base = tmdbBase
        let client = Self.fromKeychain(http: http, secrets: secrets, base: tmdbBase)
        tmdb = client
        tmdbConnected = client != nil
    }

    /// The TMDB client from the keychain's key, if one is stored and valid.
    private static func fromKeychain(http: HTTPClient, secrets: any SecretsBackend, base: URL) -> TMDB? {
        guard let key = (try? Secrets.load(key: keychainKey, in: secrets)) ?? nil else { return nil }
        return try? TMDB(http: http, key: key, base: base)
    }

    /// New network settings: the client is rebuilt on the new policy, like the
    /// desktop recreates it after `settings_set`.
    public func apply(http: HTTPClient) {
        self.http = http
        tmdb = Self.fromKeychain(http: http, secrets: secrets, base: base)
        tmdbConnected = tmdb != nil
    }

    /// Checks the key with TMDB before it goes to the keychain (`tmdb_set_key`).
    public func setKey(_ key: String) async throws(FlickError) {
        try await TMDB(http: http, key: key, base: base).check()
        do {
            try Secrets.store(key.trimmingCharacters(in: .whitespacesAndNewlines), key: Self.keychainKey, in: secrets)
        } catch { throw Self.keychainError(error) }
        // Built again: new network settings may have come in during the check.
        tmdb = try TMDB(http: http, key: key, base: base)
        tmdbConnected = true
    }

    private static func keychainError(_ error: any Error) -> FlickError {
        (error as? FlickError) ?? .storage("The TMDB key could not be saved in the keychain.")
    }

    /// `tmdb_remove_key`.
    public func removeKey() throws(FlickError) {
        do {
            try Secrets.delete(key: Self.keychainKey, in: secrets)
        } catch { throw Self.keychainError(error) }
        tmdb = nil
        tmdbConnected = false
    }

    // MARK: Pages

    /// What the person's server knows, at once: the page shows it while TMDB
    /// answers (or does not).
    public func personServer(_ person: ItemRef, name: String) async -> PersonDetails {
        let server = await serverPerson(person)
        return mergeDetails(name: name, server: server, tmdb: nil, used: .unavailable)
    }

    /// The server's record of a person. A page asks for it twice at once
    /// (`personServer`, `personDetails`): one request serves both.
    private func serverPerson(_ person: ItemRef) async -> PersonInfo? {
        if let running = personLookups[person] { return await running.value }
        let lookup = Task { [catalog] in await catalog.person(person) }
        personLookups[person] = lookup
        let found = await lookup.value
        personLookups[person] = nil
        return found
    }

    /// `from` is the title the person was opened from: its cast tells
    /// namesakes apart. `language` is the app's (D8).
    public func personDetails(_ person: ItemRef, name: String, from: ItemRef?, language: String) async -> PersonDetails {
        // Independent lookups: side by side, not one after the other.
        async let serverInfo = serverPerson(person)
        async let originItem: MediaItem? = {
            guard let from else { return nil }
            return try? await catalog.item(from)
        }()
        let (server, origin) = await (serverInfo, originItem)
        var series: MediaItem?
        if let seriesID = origin?.episode?.series { series = try? await catalog.item(seriesID) }
        let title = origin.flatMap { Self.castSource($0, series: series) }

        var found: TMDBPerson?
        var used = TMDBUse.noKey
        if let client = tmdb {
            do {
                if let p = try await Self.tmdbPerson(cache: cache, tmdb: client, person: person, name: name, title: title, known: server?.externalIds.tmdb, language: language) {
                    found = p
                    used = .used
                } else {
                    used = .notFound
                }
            } catch {
                log.warning("TMDB unavailable for \(name, privacy: .private): \(Redact.tokens(String(describing: error)), privacy: .public)")
                used = .unavailable
            }
        }
        return mergeDetails(name: name, server: server, tmdb: found, used: used)
    }

    public func personItems(_ person: ItemRef, name: String) async -> Aggregated<[MediaItem]> {
        await catalog.personItems(name, hint: person)
    }

    // MARK: TMDB look-up

    /// The title whose TMDB cast tells namesakes apart: a movie or series
    /// itself; for an episode or season, its series (their own TMDB ids are
    /// episode and season ids, not series ids).
    static func castSource(_ from: MediaItem, series: MediaItem?) -> (kind: TitleKind, tmdbID: String)? {
        switch from.kind {
        case .movie: from.externalIds.tmdb.map { (.movie, $0) }
        case .series: from.externalIds.tmdb.map { (.tv, $0) }
        case .season, .episode: series?.externalIds.tmdb.map { (.tv, $0) }
        default: nil
        }
    }

    /// Where a match is remembered. Servers keep one record per name, so a
    /// match found through a title's cast belongs to that title only.
    static func matchKey(_ person: ItemRef, title: (kind: TitleKind, tmdbID: String)?) -> String {
        switch title {
        case let t? where t.kind == .movie: "tmdb:match:\(person):movie:\(t.tmdbID)"
        case let t?: "tmdb:match:\(person):tv:\(t.tmdbID)"
        case nil: "tmdb:match:\(person)"
        }
    }

    private static func cached<T: Codable & Sendable>(_ cache: MetadataCache, _ key: String) async -> Cached<T>? {
        (try? await cache.get(key)) ?? nil
    }

    private static func remember<T: Encodable & Sendable>(_ cache: MetadataCache, _ key: String, _ value: T, ttl: Int) async {
        try? await cache.put(server: "tmdb", key: key, value: value, ttlSecs: ttl)
    }

    /// The person on TMDB. Fresh answers come from the cache; when TMDB does
    /// not answer, an older answer is better than none. "Not on TMDB" is
    /// remembered too (for a day), so a missing person is not searched on
    /// every visit.
    static func tmdbPerson(
        cache: MetadataCache, tmdb: TMDB, person: ItemRef, name: String,
        title: (kind: TitleKind, tmdbID: String)?, known: String?, language: String
    ) async throws(FlickError) -> TMDBPerson? {
        let matchKey = matchKey(person, title: title)
        let id: Int?
        let match: Cached<Int?>? = await cached(cache, matchKey)
        if let match, match.fresh {
            id = match.value
        } else {
            do {
                id = try await tmdb.identify(name: name, from: title, known: known)
                await remember(cache, matchKey, id, ttl: id != nil ? week : day)
            } catch {
                guard let match else { throw error }
                id = match.value
            }
        }
        guard let id else { return nil }
        let personKey = "tmdb:person:\(id):\(language)"
        let stored: Cached<TMDBPerson>? = await cached(cache, personKey)
        if let stored, stored.fresh { return stored.value }
        do {
            let p = try await tmdb.person(id: id, language: language)
            await remember(cache, personKey, p, ttl: week)
            return p
        } catch {
            guard let stored else { throw error }
            return stored.value
        }
    }
}
