import Testing
@testable import FlickCore

@Test func originalLanguageComesFromTheTitleScriptThenTheCountry() {
    #expect(TextRules.guessOriginalLanguage("鬼滅の刃", countries: ["Japan"]) == "ja")
    #expect(TextRules.guessOriginalLanguage("寄生虫", countries: ["South Korea"]) == "zh")
    #expect(TextRules.guessOriginalLanguage("기생충", countries: []) == "ko")
    #expect(TextRules.guessOriginalLanguage("Inception", countries: ["United States of America"]) == "en")
    #expect(TextRules.guessOriginalLanguage(nil, countries: ["France"]) == "fr")
    #expect(TextRules.guessOriginalLanguage("Inception", countries: ["Canada"]) == nil)
    #expect(TextRules.guessOriginalLanguage(nil, countries: []) == nil)
}

@Test func genresAreFoundByTheirNormalizedName() {
    let genres = ["Action", "Science Fiction", "Drame"]
    #expect(TextRules.findGenre(" science  fiction ", in: genres) == "Science Fiction")
    #expect(TextRules.findGenre("DRAME", in: genres) == "Drame")
    #expect(TextRules.findGenre("Horror", in: genres) == nil)
}

@Test func namesMatchAcrossCaseAccentsAndSpaces() {
    #expect(TextRules.normalizeName("  Antoine ") == "antoine")
    #expect(TextRules.normalizeName("Antoïne") == "antoine")
    #expect(TextRules.normalizeName("Élodie   Martin") == "elodie martin")
    #expect(TextRules.normalizeName("Léa") != TextRules.normalizeName("Leo"))
}
