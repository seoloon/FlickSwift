import Testing
@testable import FlickCore

@Test func idsAreUniqueWellFormedAndInAKnownArea() {
    var seen = Set<String>()
    for c in FlickCode.all {
        #expect(seen.insert(c.id).inserted, "\(c.id) appears twice")
        let parts = c.id.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        #expect(parts.count == 3, "\(c.id)")
        guard parts.count == 3 else { continue }
        #expect(parts[0] == "FLK" && parts[1] == c.area, "\(c.id)")
        #expect(parts[2].count == 3 && parts[2].allSatisfy { $0.isASCII && $0.isNumber }, "\(c.id)")
        #expect(FlickCode.areas.contains { $0.area == c.area }, "\(c.id) is in an area with no title")
        #expect(!c.meaning.isEmpty)
    }
}

@Test func aTagRoundTrips() {
    let tagged = FlickCode.netTimeout.tag("It took too long.")
    #expect(FlickCode.splitTag(tagged) == ("FLK-NET-002", "It took too long."))
    #expect(FlickCode.splitTag("plain text") == (nil, "plain text"))
    #expect(FlickCode.splitTag("[FLK-broken") == (nil, "[FLK-broken"))
}

@Test func everyKindHasAFallbackCode() {
    for kind in ["network", "unauthorized", "forbidden", "notFound", "unsupported", "protocol", "invalid", "storage", "playback", "wrongPin", "pinLocked", "other"] {
        #expect(FlickCode.all.contains(FlickCode.fallback(kind)), "\(kind)")
    }
}

/// Replaces the desktop's `error_document_is_up_to_date`: `ERROR_IDENTIFIER.md`
/// is not generated here, but every code must stay unique and explained.
@Test func everyCodeIsUniqueAndDocumented() {
    #expect(Set(FlickCode.all.map(\.id)).count == FlickCode.all.count)
    #expect(FlickCode.all.count == 140)
    for c in FlickCode.all {
        #expect(!c.meaning.isEmpty, "\(c.id) has no meaning")
    }
}

@Test func suffixPutsTheCodeAfterTheText() {
    #expect(FlickCode.dlDisk.suffix("Paused  ") == "Paused (FLK-DL-004)")
}

@Test func nativePlayerCodesExist() {
    #expect(FlickCode.plrNative.id == "FLK-PLR-007")
    #expect(FlickCode.plrNative.meaning == "The system player could not open the stream.")
    #expect(FlickCode.plrPiPUnavailable.id == "FLK-PLR-008")
    #expect(FlickCode.all.contains(FlickCode.plrPiPUnavailable))
}
