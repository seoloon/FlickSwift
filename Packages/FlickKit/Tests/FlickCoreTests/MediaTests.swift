import Foundation
import Testing
@testable import FlickCore

@Test func progressIsClampedAndOptional() {
    let u = UserState(positionMs: 30_000)
    #expect(u.progress(runtimeMs: 60_000) == 0.5)
    #expect(u.progress(runtimeMs: nil) == nil)
    #expect(UserState().progress(runtimeMs: 1) == nil)
}

@Test func externalIdsMatchCaseInsensitively() {
    let a = ExternalIds(imdb: "tt0133093")
    let b = ExternalIds(imdb: "TT0133093", tmdb: "603")
    #expect(a.matches(b))
    #expect(!a.matches(ExternalIds()))
}

@Test func imageSizesHaveTheirMaxWidth() {
    #expect(ImageSize.tiny.maxWidth == 160)
    #expect(ImageSize.card.maxWidth == 360)
    #expect(ImageSize.large.maxWidth == 720)
    #expect(ImageSize.hero.maxWidth == 1920)
    #expect(ImageSize.original.maxWidth == nil)
}

@Test func mediaItemDecodesWithoutOriginalLanguageNorAlternates() throws {
    let server = ServerID()
    let item = MediaItem(id: ItemRef(server: server, key: "1"), kind: .movie, title: "Heat", premiereDate: CalendarDate(year: 1995, month: 12, day: 15))
    let data = try JSONEncoder().encode(item)
    var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(object["premiereDate"] as? String == "1995-12-15")
    object["originalLanguage"] = nil
    object["alternates"] = nil
    let back = try JSONDecoder().decode(MediaItem.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(back == item)
}

@Test func calendarDatesParseTheDesktopFormat() {
    #expect(CalendarDate("2010-07-16") == CalendarDate(year: 2010, month: 7, day: 16))
    #expect(CalendarDate("2010-7-16") == nil)
    #expect(CalendarDate("2010-13-01") == nil)
    #expect(CalendarDate(year: 2010, month: 7, day: 16).description == "2010-07-16")
}
