import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// Behaviour of `provider.rs` the desktop's integration tests did not pin down.
@Suite struct JellyfinProviderTests {
    @Test func requestsCarryTheAuthorizationHeaderAndUserID() async throws {
        let (p, session) = Stub.provider(baseURL: "https://h/jellyfin/") { _ in Stub.json(["Id": "m1", "Name": "Dune", "Type": "Movie"]) }
        let item = try await p.item(ItemRef(server: p.descriptor.id, key: "m1"))
        #expect(item.title == "Dune")
        let request = try #require(session.requests.first)
        #expect(request.url?.path == "/jellyfin/Items/m1")
        #expect(request.param("userId") == "u1")
        #expect(request.value(forHTTPHeaderField: "Authorization") == Stub.identity.header(token: "tok"))
        #expect(p.authHeaders() == ["Authorization": Stub.identity.header(token: "tok")])
    }

    @Test func anItemOfAnotherServerIsRefusedWithoutAskingTheServer() async throws {
        let (p, session) = Stub.provider { _ in Stub.empty(500) }
        do {
            _ = try await p.item(ItemRef(server: ServerID(), key: "m1"))
            Issue.record("expected an error")
        } catch let error as FlickError {
            guard case .invalid(let text) = error else { Issue.record("wrong error \(error)"); return }
            #expect(text.contains(FlickCode.srvForeignItem.id))
            #expect(text.contains("This title does not belong to jf. Reopen it from its own library."))
        }
        #expect(session.requests.isEmpty)
    }

    @Test func itemsQueryIsTranslatedToTheServersParameters() async throws {
        let (p, session) = Stub.provider { _ in Stub.json(["Items": [["Id": "m1", "Name": "A", "Type": "Movie"]], "TotalRecordCount": 40, "StartIndex": 20]) }
        let parent = ItemRef(server: p.descriptor.id, key: "lib")
        let query = ItemQuery(
            parent: parent, kinds: [.movie, .other, .series],
            filter: ItemFilter(genres: ["Action", "Drama"], years: [1999, 2000], person: ItemRef(server: p.descriptor.id, key: "p1"), unplayedOnly: true, favoritesOnly: true),
            sort: .dateAdded, order: .descending, start: 20, limit: 20
        )
        let page = try await p.items(query)
        #expect(page.total == 40 && page.start == 20 && page.items.count == 1)
        let r = try #require(session.requests.first)
        #expect(r.param("ParentId") == "lib")
        #expect(r.param("IncludeItemTypes") == "Movie,Series")
        #expect(r.param("Genres") == "Action|Drama")
        #expect(r.param("Years") == "1999,2000")
        #expect(r.param("PersonIds") == "p1")
        #expect(r.param("IsPlayed") == "false")
        #expect(r.param("IsFavorite") == "true")
        #expect(r.param("SortBy") == "DateCreated,SortName")
        #expect(r.param("SortOrder") == "Descending")
        #expect((r.param("StartIndex"), r.param("Limit")) == ("20", "20"))
        #expect(r.param("EnableTotalRecordCount") == "true")
    }

    @Test func imageURLKeepsTheTypeOfTheTagAndTheSize() throws {
        let (p, _) = Stub.provider(baseURL: "https://h/jf/") { _ in Stub.empty() }
        let ref = ImageRef(item: ItemRef(server: p.descriptor.id, key: "ep1"), kind: .thumb, tag: "Primary/ptag")
        let url = try p.imageURL(ref, size: .card)
        #expect(url.path == "/jf/Items/ep1/Images/Primary")
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(q.map(\.name) == ["tag", "quality", "maxWidth"])
        #expect(q.map(\.value) == ["ptag", "90", "360"])
        let plain = try p.imageURL(ImageRef(item: ref.item, kind: .backdrop, tag: "bt"), size: .original)
        #expect(plain.path == "/jf/Items/ep1/Images/Backdrop")
        #expect(plain.query?.contains("maxWidth") == false)
    }

    @Test func statusReportsOnlineUnauthorizedAndUnreachable() async {
        let (ok, _) = Stub.provider { _ in Stub.json(["Version": "10"]) }
        if case .online(_, let url) = await ok.status() { #expect(url.absoluteString == "http://jf.test/") } else { Issue.record("expected online") }
        let (denied, _) = Stub.provider { _ in Stub.empty(401) }
        #expect(await denied.status() == .unauthorized)
        let (down, _) = Stub.provider { _ in throw URLError(.cannotConnectToHost) }
        if case .unreachable = await down.status() {} else { Issue.record("expected unreachable") }
    }

    @Test func setPlayedAndFavoriteUsePostAndDelete() async throws {
        let (p, session) = Stub.provider { _ in Stub.empty() }
        let id = ItemRef(server: p.descriptor.id, key: "m1")
        try await p.setPlayed(id, true)
        try await p.setPlayed(id, false)
        try await p.setFavorite(id, true)
        try await p.setFavorite(id, false)
        #expect(session.requests.map { "\($0.httpMethod ?? "") \($0.route)" } == [
            "POST /UserPlayedItems/m1", "DELETE /UserPlayedItems/m1", "POST /UserFavoriteItems/m1", "DELETE /UserFavoriteItems/m1",
        ])
        #expect(session.requests.allSatisfy { $0.param("userId") == "u1" })
    }

    @Test func markersAndPrerollsTreatMissingEndpointsAsEmpty() async throws {
        let (p, _) = Stub.provider { _ in Stub.empty(404) }
        let id = ItemRef(server: p.descriptor.id, key: "m1")
        #expect(try await p.markers(id).isEmpty)
        #expect(try await p.prerolls(id).isEmpty)
        let (q, _) = Stub.provider { request in
            request.route.hasPrefix("/MediaSegments")
                ? Stub.json(["Items": [["Type": "Intro", "StartTicks": 10_000_000, "EndTicks": 900_000_000], ["Type": "Bogus", "StartTicks": 0, "EndTicks": 1]]])
                : Stub.json(["Items": [["Id": "m1", "Type": "Video"], ["Id": "pre1", "Type": "Video"]]])
        }
        let qid = ItemRef(server: q.descriptor.id, key: "m1")
        #expect(try await q.markers(qid).map(\.kind) == [.intro])
        #expect(try await q.prerolls(qid).map(\.key) == ["pre1"])
    }

    @Test func homeBuildsOnlyRowsBackedByData() async throws {
        let (p, _) = Stub.provider { request in
            switch request.route {
            case "/UserItems/Resume": return Stub.json(["Items": [["Id": "r1", "Name": "R", "Type": "Movie"]]])
            case "/Shows/NextUp": return Stub.json(["Items": []])
            case "/UserViews": return Stub.json(["Items": [["Id": "films", "Name": "Films", "Type": "CollectionFolder", "CollectionType": "movies"]]])
            case "/Items/Latest": return Stub.json([["Id": "n1", "Name": "N", "Type": "Movie"]])
            case "/Movies/Recommendations": return Stub.json([["Items": [], "BaselineItemName": "Empty"], ["Items": [["Id": "c1", "Name": "C", "Type": "Movie"]], "BaselineItemName": "Dune"]])
            case "/Items": return Stub.json(["Items": [["Id": "b1", "Name": "B", "Type": "BoxSet"]]])
            default: return Stub.empty(404)
            }
        }
        let rows = try await p.home()
        #expect(rows.map(\.title) == ["Continue Watching", "Recently Added in Films", "Because you watched Dune", "Collections"])
        #expect(rows[1].kind == .recentlyAdded(library: rows[1].kind.libraryForTest))
    }
}

private extension HomeRowKind {
    var libraryForTest: ItemRef? { if case .recentlyAdded(let l) = self { l } else { nil } }
}
