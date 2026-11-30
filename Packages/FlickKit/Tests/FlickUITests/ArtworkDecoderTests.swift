import Testing
import Foundation
@testable import FlickUI

/// A size bucket caps the width: a 2:3 poster in `.card` (360) comes out 360 × 540, not 240 × 360.
@Test func aPortraitPosterIsDecodedAtItsBucketsWidth() throws {
    let poster = try #require(ArtworkDecoder.decode(solidPNG(red: 1, green: 1, blue: 1, width: 400, height: 600), maxWidth: 360))
    #expect(poster.width == 360 && poster.height == 540)
    let wide = try #require(ArtworkDecoder.decode(solidPNG(red: 1, green: 1, blue: 1, width: 400, height: 200), maxWidth: 360))
    #expect(wide.width == 360 && wide.height == 180, "a landscape picture as before")
    #expect(ArtworkDecoder.longestSide(width: 3, height: 7, maxWidth: 2) == 5, "rounded up")
}
