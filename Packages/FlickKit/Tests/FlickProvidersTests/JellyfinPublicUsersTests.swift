import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// Port of `DESK/crates/providers/jellyfin/tests/public_users.rs`.
@Suite struct JellyfinPublicUsersTests {
    @Test func listsTheSignInScreenUsers() async throws {
        let (auth, _) = Stub.auth { request in
            guard request.route == "/Users/Public" else { return Stub.empty(404) }
            return Stub.json([
                ["Id": "a1", "Name": "Antoine", "PrimaryImageTag": "t1", "HasPassword": true],
                ["Id": "k2", "Name": "Kid", "HasPassword": false],
            ])
        }
        let users = try await auth.publicUsers(base: URL(string: "http://jf.test")!)
        #expect(users.count == 2)
        #expect(users[0].name == "Antoine")
        #expect(users[0].hasPassword)
        let avatar = try #require(users[0].avatar)
        #expect(avatar.path == "/Users/a1/Images/Primary")
        #expect(avatar.query?.contains("tag=t1") == true)
        #expect(!users[1].hasPassword)
        #expect(users[1].avatar == nil)
    }
}
