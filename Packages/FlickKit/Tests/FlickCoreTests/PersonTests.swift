import Foundation
import Testing
@testable import FlickCore

@Test func personInfoRoundTripsWithItsDates() throws {
    let id = ItemRef(server: ServerID(), key: "p1")
    let info = PersonInfo(
        id: id,
        name: "Agnès Varda",
        overview: nil,
        birth: CalendarDate(year: 1928, month: 5, day: 30),
        death: CalendarDate(year: 2019, month: 3, day: 29),
        birthplace: "Ixelles",
        image: nil,
        externalIds: ExternalIds(tmdb: "6817")
    )
    let data = try JSONEncoder().encode(info)
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(object["birth"] as? String == "1928-05-30")
    #expect(try JSONDecoder().decode(PersonInfo.self, from: data) == info)
}

@Test func personPhotoIsTaggedByKind() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let text = String(decoding: try encoder.encode(PersonPhoto.tmdb(path: "/abc.jpg")), as: UTF8.self)
    #expect(text == #"{"kind":"tmdb","path":"\/abc.jpg"}"#)
}
