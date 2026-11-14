import Foundation
import Testing
@testable import FlickCore

@Test func itemRefRoundtripKeepsColonsInKey() throws {
    let r = ItemRef(server: ServerID(), key: "abc:def")
    let parsed = try #require(ItemRef(r.description))
    #expect(parsed == r)
    let json = try JSONEncoder().encode(r)
    #expect(try JSONDecoder().decode(ItemRef.self, from: json) == r)
}

@Test func itemRefRejectsGarbage() {
    #expect(ItemRef("nope") == nil)
    #expect(ItemRef("not-a-uuid:1") == nil)
}

@Test func itemRefIsEncodedAsALowercaseUUIDThenTheKey() throws {
    let uuid = try #require(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
    let r = ItemRef(server: ServerID(uuid: uuid), key: "42")
    #expect(r.description == "6f9619ff-8b86-d011-b42d-00c04fc964ff:42")
    let json = try #require(String(data: JSONEncoder().encode(r), encoding: .utf8))
    #expect(json == #""6f9619ff-8b86-d011-b42d-00c04fc964ff:42""#)
    #expect(ItemRef("6f9619ff-8b86-d011-b42d-00c04fc964ff:") == nil, "an empty key is rejected")
}
