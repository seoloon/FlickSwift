import Foundation
import Testing
import FlickCore
import FlickStorage
import FlickTestSupport
@testable import FlickCatalog

private func makeCatalog(ttl: Int = 3600, timeout: Duration = .seconds(8)) throws -> (Catalog, MetadataCache) {
    let cache = try MetadataCache(path: nil)
    return (Catalog(cache: cache, ttlSecs: ttl, serverTimeout: timeout), cache)
}

private func movie(_ server: ServerID, _ key: String, _ title: String) -> MediaItem {
    MediaItem(id: ItemRef(server: server, key: key), kind: .movie, title: title)
}

@Test func cachedItemsAreServedForLiveConnectionsOnly() async throws {
    let (catalog, cache) = try makeCatalog()
    let d = FakeProvider.makeDescriptor(name: "jf")
    let id = ItemRef(server: d.id, key: "42")
    let item = movie(d.id, "42", "Cached")
    try await cache.put(server: d.id.description, key: "\(d.id):item:\(id.key)", value: item, ttlSecs: 3600)

    await #expect(throws: FlickError.self) { try await catalog.item(id) }
    #expect(await catalog.cachedItem(id) == nil)

    let provider = FakeProvider(descriptor: d)
    await catalog.add(provider)
    #expect(try await catalog.item(id).title == "Cached")
    #expect(await catalog.cachedItem(id)?.title == "Cached")
    #expect(provider.callCount("item") == 0, "a fresh cache hit never reaches the server")
}

@Test func favouritesMergeServersAndSkipThoseWithout() async throws {
    let (catalog, _) = try makeCatalog()
    let jf = FakeProvider.makeDescriptor(name: "jf")
    let px = FakeProvider.makeDescriptor(name: "px", kind: .plex)
    await catalog.add(FakeProvider(descriptor: jf, favorites: [movie(jf.id, "1", "Fav")]))
    await catalog.add(FakeProvider(descriptor: px))

    let r = await catalog.favorites(limit: 100)
    #expect(r.data.map(\.title) == ["Fav"])
    #expect(r.issues.isEmpty, "a server without favourites is not an error")
}

@Test func personItemsMergeServersAndSkipThoseWithout() async throws {
    let (catalog, _) = try makeCatalog()
    let jf = FakeProvider.makeDescriptor(name: "jf")
    let px = FakeProvider.makeDescriptor(name: "px")
    await catalog.add(FakeProvider(descriptor: jf, personItems: [movie(jf.id, "1", "Forrest Gump")]))
    await catalog.add(FakeProvider(descriptor: px))
    let r = await catalog.personItems("Tom Hanks", hint: nil)
    #expect(r.data.count == 1)
    #expect(r.issues.isEmpty, "a server that cannot search people is not an error")
}

@Test func oneUnreachableServerDoesNotBlockTheOthers() async throws {
    let (catalog, _) = try makeCatalog()
    let a = FakeProvider.makeDescriptor(name: "A")
    let b = FakeProvider.makeDescriptor(name: "B")
    let row = HomeRow(kind: .recentlyAdded(library: nil), title: "Recently Added", items: [movie(a.id, "1", "One")])
    await catalog.add(FakeProvider(descriptor: a, homeRows: [row]))
    await catalog.add(FakeProvider(descriptor: b, error: .network("down")))

    let r = await catalog.home()
    #expect(r.data.map(\.title) == ["Recently Added"])
    #expect(r.data[0].items.map(\.title) == ["One"])
    #expect(r.issues.count == 1)
    #expect(r.issues[0].server == b.id)
    #expect(r.issues[0].name == "B")
    #expect(r.issues[0].error == FlickError.network("down").message)
}

@Test func aSlowServerTimesOutWithoutBlockingTheOthers() async throws {
    let (catalog, _) = try makeCatalog(timeout: .milliseconds(100))
    let a = FakeProvider.makeDescriptor(name: "A")
    let b = FakeProvider.makeDescriptor(name: "B")
    await catalog.add(FakeProvider(descriptor: a, search: [movie(a.id, "1", "Hit")]))
    await catalog.add(FakeProvider(descriptor: b, delay: .seconds(30), search: [movie(b.id, "2", "Late")]))
    let r = await catalog.search("x", limit: 10)
    #expect(r.data.map(\.title) == ["Hit"])
    #expect(r.issues.map(\.error) == ["timed out"])
}

@Test func aliasedGenresAreMergedAndUnsupportedServersSkipped() async throws {
    let (catalog, _) = try makeCatalog()
    await catalog.add(FakeProvider(descriptor: FakeProvider.makeDescriptor(name: "A"), genres: ["Action", "Drame"]))
    await catalog.add(FakeProvider(descriptor: FakeProvider.makeDescriptor(name: "B"), genres: ["action"]))
    await catalog.add(FakeProvider(descriptor: FakeProvider.makeDescriptor(name: "C")))
    let r = await catalog.genres(.movie)
    #expect(r.data == ["Action", "Drame"])
    #expect(r.issues.isEmpty)
}

@Test func recommendationsBuildRowsFromWhatWasWatched() async throws {
    let (catalog, _) = try makeCatalog()
    let d = FakeProvider.makeDescriptor(name: "A")
    var watched = movie(d.id, "w", "Seed")
    watched.user.lastPlayed = Date(timeIntervalSince1970: 10)
    let similar = (1...3).map { movie(d.id, "s\($0)", "Sim \($0)") }
    await catalog.add(FakeProvider(descriptor: d, similar: similar, itemsByKind: [.movie: [watched], .episode: []]))
    let r = await catalog.recommendations()
    #expect(r.data.map(\.title) == ["Because you watched Seed"])
    #expect(r.data[0].items.count == 3)
}

@Test func mutationsInvalidateTheCachedItem() async throws {
    let (catalog, _) = try makeCatalog()
    let d = FakeProvider.makeDescriptor(name: "A")
    let item = movie(d.id, "1", "Thing")
    let provider = FakeProvider(descriptor: d, item: item)
    await catalog.add(provider)
    _ = try await catalog.item(item.id)
    _ = try await catalog.item(item.id)
    #expect(provider.callCount("item") == 1)
    try await catalog.setPlayed(item.id, true)
    _ = try await catalog.item(item.id)
    #expect(provider.callCount("item") == 2)
}

@Test func removingAServerForgetsItsCache() async throws {
    let (catalog, _) = try makeCatalog()
    let d = FakeProvider.makeDescriptor(name: "A")
    let item = movie(d.id, "1", "Thing")
    await catalog.add(FakeProvider(descriptor: d, item: item))
    _ = try await catalog.item(item.id)
    await catalog.remove(d.id)
    #expect(await catalog.providers.isEmpty)
    await catalog.add(FakeProvider(descriptor: d))
    await #expect(throws: FlickError.self) { try await catalog.item(item.id) }
}

@Test func itemsNeedAParentLibrary() async throws {
    let (catalog, _) = try makeCatalog()
    await #expect(throws: FlickError.invalid(FlickCode.srvNoParent.tag("Choose a library to browse."))) {
        try await catalog.items(ItemQuery(kinds: [.movie], limit: 10))
    }
}

/// The player's way to the server (`state.catalog.provider` in `app/src/commands/playback.rs`).
@Test func playbackProviderIsTheConnectedServer() async throws {
    let (catalog, _) = try makeCatalog()
    let d = FakeProvider.makeDescriptor(name: "jf")
    await #expect(throws: FlickError.notFound(FlickCode.srvNotConnected.tag("This server is not connected right now. Reconnect it in Settings › Servers."))) {
        try await catalog.playbackProvider(d.id)
    }
    await catalog.add(FakeProvider(descriptor: d))
    #expect(try await catalog.playbackProvider(d.id).descriptor.id == d.id)
}

/// Offline mode (`set_local`, `set_offline` in DESK `crates/catalog/src/lib.rs`): the
/// downloads alone are browsed, the servers stay registered.
@Test func offlineModeBrowsesOnlyTheDownloads() async throws {
    let (catalog, _) = try makeCatalog()
    let server = FakeProvider.makeDescriptor(name: "jf")
    let local = FakeProvider.makeDescriptor(name: "Local")
    let online = HomeRow(kind: .recentlyAdded(library: nil), title: "Recently Added", items: [movie(server.id, "1", "On the server")])
    let offline = HomeRow(kind: .custom(key: "downloads-movies"), title: "Downloaded movies", items: [movie(local.id, "d1", "Downloaded")])
    await catalog.add(FakeProvider(descriptor: server, homeRows: [online], search: [movie(server.id, "1", "On the server")]))
    await catalog.setLocal(FakeProvider(descriptor: local, homeRows: [offline], search: [movie(local.id, "d1", "Downloaded")]))

    #expect(await catalog.home().data.map(\.title) == ["Recently Added"], "online, the downloads are not browsed")
    await catalog.setOffline(true)
    #expect(await catalog.isOffline)
    #expect(await catalog.home().data.map(\.title) == ["Downloaded movies"])
    #expect(await catalog.search("d", limit: 10).data.map(\.title) == ["Downloaded"])
    #expect(await catalog.providers.map(\.descriptor.id) == [local.id])
    #expect(await catalog.servers.map(\.descriptor.id) == [server.id], "the servers stay connected")
    await catalog.setOffline(false)
    #expect(await catalog.home().data.map(\.title) == ["Recently Added"])
}

@Test func theLocalProviderIsFoundOnlineToo() async throws {
    let (catalog, _) = try makeCatalog()
    let local = FakeProvider.makeDescriptor(name: "Local")
    let downloaded = movie(local.id, "d1", "Downloaded")
    await catalog.add(FakeProvider(descriptor: FakeProvider.makeDescriptor(name: "jf")))
    await catalog.setLocal(FakeProvider(descriptor: local, item: downloaded))
    #expect(!(await catalog.isOffline))
    #expect(try await catalog.provider(local.id).descriptor.id == local.id)
    #expect(try await catalog.item(downloaded.id).title == "Downloaded")
    #expect(try await catalog.playbackProvider(local.id).descriptor.id == local.id)
    #expect(await catalog.local?.descriptor.id == local.id)
}
