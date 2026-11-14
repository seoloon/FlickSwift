import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// Port of `DESK/crates/providers/plex/tests/home.rs` (Plex Home members and switching).
@Suite struct PlexHomeTests {
    @Test func listsHomeMembers() async throws {
        let (auth, session) = PlexStub.auth { request in
            guard request.route == "/api/v2/home/users", request.value(forHTTPHeaderField: "X-Plex-Token") == "acct" else { return Stub.empty(404) }
            return Stub.json([
                "id": 1, "name": "Home",
                "users": [
                    ["id": 11, "uuid": "u-admin", "title": "Antoine", "username": "antoine", "thumb": "https://plex.tv/users/u-admin/avatar", "admin": true, "restricted": false, "protected": false],
                    ["id": 12, "uuid": "u-kid", "title": "Léa", "username": NSNull(), "thumb": NSNull(), "admin": false, "restricted": true, "protected": true],
                ],
            ])
        }
        let members = try await auth.homeUsers(accountToken: "acct")
        #expect(members.count == 2)
        #expect(members[0].id == "11")
        #expect(members[0].avatar?.absoluteString == "https://plex.tv/users/u-admin/avatar")
        #expect(members[1].name == "Léa")
        #expect(members[1].protected)
        #expect(session.requests.count == 1)
    }

    @Test func switchSendsThePINAndReturnsTheMemberToken() async throws {
        let (auth, session) = PlexStub.auth { request in
            guard request.httpMethod == "POST", request.route == "/api/v2/home/users/u-kid/switch", request.param("pin") == "1234" else { return Stub.empty(404) }
            return Stub.json(["id": 12, "uuid": "u-kid", "authToken": "kid-token"])
        }
        #expect(try await auth.switchUser(accountToken: "acct", uuid: "u-kid", pin: "1234") == "kid-token")
        #expect(session.requests[0].value(forHTTPHeaderField: "X-Plex-Token") == "acct")
    }

    @Test func aWrongSwitchPINIsUnauthorized() async {
        let (auth, _) = PlexStub.auth { _ in Stub.empty(401) }
        let error = await thrownError { try await auth.switchUser(accountToken: "acct", uuid: "u-kid", pin: "0000") }
        #expect(error == .unauthorized)
    }
}
