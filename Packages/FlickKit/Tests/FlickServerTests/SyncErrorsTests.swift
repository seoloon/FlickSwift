import Testing
import FlickCore
@testable import FlickServer

// Port of DESK `crates/flicksync/src/errors.rs` tests and the `CODES` table of
// DESK `ui/src/features/watch/store.ts`.
@Suite struct SyncErrorsTests {
    @Test func serverCodesMapToFriendlyMessages() {
        #expect(UserMessage.forServerCode("NOT_HOST") == .onlyHostCanChooseMedia)
        #expect(UserMessage.forServerCode("ROOM_FULL") == .roomFull)
        #expect(UserMessage.forServerCode("SOMETHING_NEW") == .generic)
        #expect(!UserMessage.generic.text.contains("INTERNAL"))
        #expect(SyncError.server(code: "NOT_MEMBER").userMessage == .roomNotFound)
        #expect(SyncError.network("down").userMessage == .unavailable)
    }

    @Test func everyMessageHasItsDocumentedCode() {
        let codes: [String: String] = [
            "only_host_can_choose_media": "FLK-SYNC-001",
            "control_denied": "FLK-SYNC-002",
            "room_not_found": "FLK-SYNC-003",
            "room_full": "FLK-SYNC-004",
            "room_closed": "FLK-SYNC-005",
            "invalid_media": "FLK-SYNC-006",
            "session_expired": "FLK-SYNC-007",
            "slow_down": "FLK-SYNC-008",
            "chat_disabled": "FLK-SYNC-009",
            "incompatible_version": "FLK-SYNC-010",
            "unavailable": "FLK-SYNC-011",
            "media_unavailable": "FLK-SYNC-012",
            "not_configured": "FLK-SYNC-013",
            "generic": "FLK-SYNC-000",
        ]
        #expect(UserMessage.allCases.count == codes.count)
        for m in UserMessage.allCases {
            #expect(m.code.id == codes[m.rawValue], "\(m.rawValue)")
        }
    }
}
