import Foundation
import Testing
import FlickStorage
@testable import FlickServer

// Port of `stored_invitation` / `clear_invitation` in DESK `app/src/flickserver.rs`.
@Suite struct ServerLinkTests {
    @Test func aSavedLinkRoundTrips() throws {
        let backend = MemoryBackend()
        let link = ServerLink(secrets: backend)
        #expect(link.stored()?.link == nil)
        // A legacy link is kept in its canonical form.
        try link.save(Invitation.parse(testLink.replacingOccurrences(of: "flickserver://", with: "flicksync://")))
        #expect(try backend.get(key: ServerLink.entry) == testLink)
        #expect(link.stored()?.link == testLink)
        try link.clear()
        #expect(link.stored()?.link == nil)
        #expect(try backend.get(key: ServerLink.entry) == nil)
    }

    @Test func aSavedLinkThatNoLongerParsesCountsAsNone() throws {
        let backend = MemoryBackend()
        try backend.set(testLink.replacingOccurrences(of: "v=1", with: "v=2"), key: ServerLink.entry)
        #expect(ServerLink(secrets: backend).stored()?.link == nil)
        try backend.set("flickserver://damaged", key: ServerLink.entry)
        #expect(ServerLink(secrets: backend).stored()?.link == nil)
    }
}
