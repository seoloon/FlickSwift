import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// Port of `DESK/crates/providers/jellyfin/tests/libraries.rs`.
@Suite struct JellyfinLibrariesTests {
    /// A library's `ChildCount` is its top-level folders, not its titles: the
    /// count is the number of movies or series the library grid lists.
    @Test func libraryCountsAreTitlesNotFolders() async throws {
        let (p, session) = Stub.provider { request in
            switch request.route {
            case "/UserViews":
                return Stub.json(["Items": [
                    ["Id": "films", "Name": "Films", "Type": "CollectionFolder", "CollectionType": "movies", "ChildCount": 8],
                    ["Id": "series", "Name": "Séries", "Type": "CollectionFolder", "CollectionType": "tvshows", "ChildCount": 9],
                    ["Id": "pl", "Name": "Playlists", "Type": "UserView", "CollectionType": "playlists", "ChildCount": 3],
                ], "TotalRecordCount": 3])
            case "/Items" where request.param("Limit") == "0" && request.param("Recursive") == "true":
                switch (request.param("ParentId"), request.param("IncludeItemTypes")) {
                case ("films", "Movie"): return Stub.json(["Items": [], "TotalRecordCount": 214])
                case ("series", "Series"): return Stub.json(["Items": [], "TotalRecordCount": 8])
                default: return Stub.empty(404)
                }
            default:
                return Stub.empty(404)
            }
        }
        let libs = try await p.libraries()
        func count(_ kind: LibraryKind) -> Int? { libs.first { $0.kind == kind }?.itemCount }
        #expect(count(.movies) == 214)
        #expect(count(.shows) == 8)
        #expect(count(.other) == nil)
        #expect(session.requests(to: "/Items").count == 2)
    }

    @Test func aFailingCountIsNilNotAnError() async throws {
        let (p, _) = Stub.provider { request in
            request.route == "/UserViews"
                ? Stub.json(["Items": [["Id": "films", "Name": "Films", "Type": "CollectionFolder", "CollectionType": "movies"]]])
                : Stub.empty(500)
        }
        let libs = try await p.libraries()
        #expect(libs.count == 1)
        #expect(libs[0].itemCount == nil)
    }
}
