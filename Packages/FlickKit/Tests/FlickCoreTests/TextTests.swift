import Testing
@testable import FlickCore

@Test func originalLanguageComesFromTheTitleScriptThenTheCountry() {
    #expect(Text.guessOriginalLanguage("鬼滅の刃", countries: ["Japan"]) == "ja")
    #expect(Text.guessOriginalLanguage("寄生虫", countries: ["South Korea"]) == "zh")
    #expect(Text.guessOriginalLanguage("기생충", countries: []) == "ko")
    #expect(Text.guessOriginalLanguage("Inception", countries: ["United States of America"]) == "en")
    #expect(Text.guessOriginalLanguage(nil, countries: ["France"]) == "fr")
    #expect(Text.guessOriginalLanguage("Inception", countries: ["Canada"]) == nil)
    #expect(Text.guessOriginalLanguage(nil, countries: []) == nil)
}

@Test func genresAreFoundByTheirNormalizedName() {
    let genres = ["Action", "Science Fiction", "Drame"]
    #expect(Text.findGenre(" science  fiction ", in: genres) == "Science Fiction")
    #expect(Text.findGenre("DRAME", in: genres) == "Drame")
    #expect(Text.findGenre("Horror", in: genres) == nil)
}

@Test func namesMatchAcrossCaseAccentsAndSpaces() {
    #expect(Text.normalizeName("  Antoine ") == "antoine")
    #expect(Text.normalizeName("Antoïne") == "antoine")
    #expect(Text.normalizeName("Élodie   Martin") == "elodie martin")
    #expect(Text.normalizeName("Léa") != Text.normalizeName("Leo"))
}
