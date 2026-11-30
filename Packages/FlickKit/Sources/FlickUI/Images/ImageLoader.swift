import Foundation
import FlickCore
import FlickNet
import FlickStorage
import FlickCatalog
import FlickProviders

/// Fetches artwork through the provider that owns it, caching bytes on disk.
/// Port of `load` in `DESK/app/src/images.rs` (the `oneshot-img` protocol is
/// replaced by direct calls). Downloaded titles' artwork (`LocalLibrary`) is
/// a `file://` URL, read from disk (`local_image`).
public actor ImageLoader {
    /// The largest picture accepted from a server (a 4K PNG backdrop fits).
    static let maxBytes = 32 << 20

    private let cache: ImageCache
    private let catalog: Catalog
    private var http: HTTPClient
    /// A download in flight and who still waits for it.
    private struct Flight {
        var task: Task<Data, any Error>
        var waiters: Set<Int>
    }
    private var inflight: [String: Flight] = [:]
    private var nextWaiter = 0
    private var palettes: [ImageRef: Palette] = [:]

    public init(cache: ImageCache, catalog: Catalog, http: HTTPClient) {
        self.cache = cache
        self.catalog = catalog
        self.http = http
    }

    /// New network policy for the downloads that start from now on.
    public func setHTTP(_ client: HTTPClient) { http = client }

    /// The cached bytes, else the server's, stored for next time. One fetch
    /// per key at a time: the same picture asked twice at once is downloaded once.
    public func data(_ image: ImageRef, size: ImageSize) async throws -> Data {
        let key = cacheKey(image, size: size)
        if let hit = cache.get(key) { return hit }
        return try await join(key) { [cache, catalog, http] () async throws -> Data in
            if let hit = cache.get(key) { return hit }
            let provider = try await catalog.provider(image.item.server)
            let url = try provider.imageURL(image, size: size)
            // A download's own picture (only the downloads' provider lives at `file:///`):
            // already on disk, not cached twice.
            if url.isFileURL, provider.descriptor.baseURL.isFileURL { return try Data(contentsOf: url) }
            var request = URLRequest(url: url)
            // Defence in depth: credentials only go to the server's own origin
            // (scheme, host and port: never in clear over plain HTTP).
            if url.sameOrigin(as: provider.descriptor.baseURL) {
                for (name, value) in provider.authHeaders() { request.setValue(value, forHTTPHeaderField: name) }
            }
            let (bytes, _) = try await http.data(for: request, limit: ImageLoader.maxBytes)
            // A failed cache write must not lose the picture.
            try? await cache.put(key, data: bytes)
            return bytes
        }
    }

    /// Waits for the download of `key`, started by `start` unless one is
    /// already on its way. The last waiter to give up (a card scrolled away)
    /// cancels it.
    private func join(_ key: String, start: @escaping @Sendable () async throws -> Data) async throws -> Data {
        nextWaiter += 1
        let waiter = nextWaiter
        let task: Task<Data, any Error>
        if let running = inflight[key] {
            task = running.task
            inflight[key]?.waiters.insert(waiter)
        } else {
            task = Task { try await start() }
            inflight[key] = Flight(task: task, waiters: [waiter])
        }
        defer { leave(key, waiter) }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            Task { await self.leave(key, waiter) }
        }
    }

    /// `waiter` stops waiting (done or cancelled; a second call is a no-op).
    /// Nobody left: the download is cancelled (a no-op once it ended) and forgotten.
    private func leave(_ key: String, _ waiter: Int) {
        guard inflight[key]?.waiters.remove(waiter) != nil, let flight = inflight[key], flight.waiters.isEmpty else { return }
        flight.task.cancel()
        inflight[key] = nil
    }

    /// A profile's picture from its public URL (no credentials sent), cached
    /// on disk under `avatarCacheKey`.
    public func avatar(_ url: URL) async throws -> Data {
        try await fetchPublic(key: avatarCacheKey(url), url: url)
    }

    /// A TMDB picture (`"w185/abc.jpg"`) from its public host (no credentials
    /// sent), cached on disk under `tmdbCacheKey`. `load_tmdb` in `images.rs`.
    public func tmdb(_ rest: String) async throws -> Data {
        guard let url = TMDB.imageURL(rest) else {
            throw FlickError.invalid(FlickCode.imgTMDBPath.tag("This TMDB picture address is not valid."))
        }
        return try await fetchPublic(key: tmdbCacheKey(url), url: url)
    }

    /// Palette of a TMDB photo (`/abc.jpg`): a person page lights the
    /// background with it, like artwork does (`tmdb_palette`).
    public func tmdbPalette(path: String) async throws -> Palette {
        try PaletteExtractor.palette(from: try await tmdb("w185\(path)"))
    }

    /// A picture from a public URL: no credentials, cached under `key`, one
    /// download per key at a time.
    private func fetchPublic(key: String, url: URL) async throws -> Data {
        if let hit = cache.get(key) { return hit }
        return try await join(key) { [cache, http] () async throws -> Data in
            let (bytes, _) = try await http.data(for: URLRequest(url: url), limit: ImageLoader.maxBytes)
            try? await cache.put(key, data: bytes)
            return bytes
        }
    }

    /// The palette of an image's smallest rendition, memoised.
    public func palette(_ image: ImageRef) async throws -> Palette {
        if let known = palettes[image] { return known }
        let bytes = try await data(image, size: .tiny)
        let value = try PaletteExtractor.palette(from: bytes)
        palettes[image] = value
        return value
    }
}
