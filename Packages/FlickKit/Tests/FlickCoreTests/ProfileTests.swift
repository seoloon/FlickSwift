import Foundation
import Testing
@testable import FlickCore

@Suite struct ProfileTests {
    @Test func missingFileFieldsTakeSafeDefaults() throws {
        let c = try JSONDecoder().decode(ProfilesConfig.self, from: Data(#"{"enabled":true}"#.utf8))
        #expect(c.enabled)
        #expect(c.askOnStartup)
        #expect(c.mode == .serverUsers)
        #expect(!ProfilesConfig().enabled)
    }

    @Test func originRoundtripsAsTaggedJSON() throws {
        let o = ProfileOrigin.derived(key: "antoine")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = try encoder.encode(o)
        #expect(String(decoding: json, as: UTF8.self) == #"{"key":"antoine","kind":"derived"}"#)
        #expect(try JSONDecoder().decode(ProfileOrigin.self, from: Data(#"{"kind":"derived","key":"antoine"}"#.utf8)) == o)
        #expect(try JSONDecoder().decode(ProfileOrigin.self, from: json) == o)
        #expect(try JSONDecoder().decode(ProfileOrigin.self, from: Data(#"{"kind":"manual"}"#.utf8)) == .manual)
    }

    @Test func profileIDParsesFromItsDescription() {
        let id = ProfileID()
        #expect(ProfileID(id.description) == id)
        #expect(ProfileID("nope") == nil)
    }

    @Test func discoveredUserUsesDesktopKeys() throws {
        let json = #"{"server":"\#(ServerID())","kind":"plex","remoteUserId":"7","switchId":"abc","name":"A","hasPassword":false,"protected":true}"#
        let u = try JSONDecoder().decode(DiscoveredUser.self, from: Data(json.utf8))
        #expect(u.remoteUserID == "7" && u.switchID == "abc" && u.protected)
    }

    @Test func profileTakesDefaultsForMissingFields() throws {
        let p = try JSONDecoder().decode(Profile.self, from: Data(#"{"name":"Zoe"}"#.utf8))
        #expect(p.name == "Zoe" && p.color == "#a3a3a3" && p.avatar == .server && p.origin == .manual)
    }
}
