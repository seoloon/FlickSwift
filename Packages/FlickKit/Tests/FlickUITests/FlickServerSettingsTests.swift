import Testing
import Foundation
import FlickCore
import FlickNet
import FlickStorage
import FlickServer
import FlickTestSupport
@testable import FlickUI

// Settings › Flick Server: the section and its tabs, `Connection.tsx`
// (`flickserver_add_invitation` and its first-link rule), `WatchSettings.tsx`
// (the Status row), `Storage` in `Downloads.tsx` (two presses), and D-C5-9
// (a `flickserver://` link fills the field without saving).

private let link = "flickserver://sync.example.com/?v=1&tls=1#k=bWFpbjpkZWZhdWx0OjAxMjM0NTY3ODlhYmNkZWYwMTIzNDU2Nzg5YWJjZGVmMDEyMzQ1Njc4OWFiY2RlZg"

/// A Flick Server that answers `/health` and, when `ready`, `/ready`; nothing else.
@MainActor private func server(ready: Bool) -> FlickServerService {
    let http = HTTPClient.stubbed { request in
        let json = ["Content-Type": "application/json"]
        switch request.url?.path ?? "" {
        case "/health": return (200, json, Data(#"{"status":"ok"}"#.utf8))
        case "/ready": return (ready ? 200 : 503, json, Data("{}".utf8))
        default: throw StubNoAnswer()
        }
    }
    return FlickServerService(link: ServerLink(secrets: MemoryBackend()), http: { http },
                              identity: { FlickServer.Identity(userID: "device-1", displayName: "Ana") }, enabled: { true })
}

@MainActor private final class Calls {
    var watchOn: Bool
    var turnedOn = 0
    var toasts: [String] = []
    init(watchOn: Bool) { self.watchOn = watchOn }

    func model(_ server: FlickServerService) -> ConnectionModel {
        ConnectionModel(server: server, watchOn: { self.watchOn }, turnWatchOn: { self.turnedOn += 1; self.watchOn = true },
                        toast: { self.toasts.append($0) })
    }
}

@MainActor @Suite struct FlickServerSettingsTests {
    /// The old `watch` and `downloads` links land on the merged section.
    @Test func theWatchAndDownloadsParamsLandOnFlickServer() {
        for param in ["flickserver", "watch", "downloads"] {
            #expect(SettingsSection(param: param) == .flickserver)
        }
        #expect(SettingsSection.flickserver.title == "Flick Server")
        let ids = SettingsSection.allCases.map(\.rawValue)
        let at = ids.firstIndex(of: "flickserver")
        #expect(at == ids.firstIndex(of: "metadata").map { $0 + 1 } && ids[(at ?? 0) + 1] == "profiles")
        #expect(!SettingsSection.shown(personal: true).contains(.flickserver))
    }

    @Test func aFirstSavedLinkTurnsWatchTogetherOn() async {
        let first = Calls(watchOn: false)
        let model = first.model(server(ready: true))
        model.link = link
        await model.connect()
        #expect(model.server.info?.address == "sync.example.com")
        #expect(first.turnedOn == 1 && first.watchOn)
        #expect(model.link.isEmpty && model.error == nil)
        #expect(first.toasts == ["Connected to sync.example.com"])

        // Already on (or turned off by hand once a link exists): left as it is.
        let again = Calls(watchOn: true)
        let other = again.model(server(ready: true))
        other.link = link
        await other.connect()
        #expect(other.server.info != nil && again.turnedOn == 0)

        // A server that is not ready keeps nothing and turns nothing on.
        let down = Calls(watchOn: false)
        let refused = down.model(server(ready: false))
        refused.link = link
        await refused.connect()
        #expect(refused.server.info == nil && down.turnedOn == 0 && down.toasts.isEmpty)
        #expect(refused.link == link)
        #expect(refused.error == "Nothing was saved: the server didn't answer or isn't ready yet. Check the link, then try again. (FLK-LINK-006)")
        #expect(refused.report?.reachableAndReady == false)

        // A link that does not parse says so, with its code.
        refused.link = "https://example.com"
        await refused.connect()
        #expect(refused.error == "This isn't a Flick Server invitation link. (FLK-LINK-001)")
    }

    @Test func anOpenedLinkFillsTheFieldWithoutSaving() {
        let router = Router()
        let url = URL(string: link)!
        #expect(router.openInvitation(url))
        #expect(router.current == .settings(section: "flickserver", tab: "connection"))
        #expect(router.invitationDraft == link)
        // Opening a link saves nothing: it is the Connect button that does.
        let service = server(ready: true)
        #expect(service.info == nil && service.invitation == nil)
        // The field takes it once.
        #expect(router.takeInvitationDraft() == link)
        #expect(router.invitationDraft == nil && router.takeInvitationDraft() == nil)

        // Anything else is not ours.
        #expect(!router.openInvitation(URL(string: "https://example.com/?x=1")!))
        #expect(router.invitationDraft == nil)
    }

    @Test func tvOSHasNoDownloadsTab() {
        #expect(FlickServerTab.available.contains(.connection) && FlickServerTab.available.contains(.watch))
        #if os(tvOS)
        #expect(!FlickServerTab.available.contains(.downloads))
        #expect(FlickServerTab(param: "downloads") == .connection)
        #else
        #expect(FlickServerTab.available == [.connection, .watch, .downloads])
        #expect(FlickServerTab(param: "downloads") == .downloads)
        #endif
        #expect(FlickServerTab(param: "watch") == .watch)
        #expect(FlickServerTab(param: nil) == .connection && FlickServerTab(param: "bogus") == .connection)
        #expect(FlickServerTab.allCases.map(\.title) == ["Connection", "Watch Together", "Downloads"])
    }

    @Test func statusTextFollowsTheSwitchAndTheServer() {
        func text(_ enabled: Bool, _ status: WatchStatus) -> String { WatchSettingsRows.statusText(enabled: enabled, status: status) }
        #expect(text(false, WatchStatus(available: true, configured: true)) == "Off")
        #expect(text(true, WatchStatus(available: true, configured: true)) == "Available")
        #expect(text(true, WatchStatus(configured: true)) == "Unreachable")
        #expect(text(true, WatchStatus(configured: true, message: .unavailable)) == UserMessage.unavailable.text)
        #expect(text(true, WatchStatus()) == "Not set up")
        #expect(WatchSettingsRows.blank("   ") == nil)
        #expect(WatchSettingsRows.blank(" Ana ") == "Ana")
    }

    #if !os(tvOS)
    @Test func cleanNeedsTwoPresses() {
        var clean = ClearArming()
        #expect(!clean.armed)
        var deleted = clean.press()
        #expect(!deleted && clean.armed, "the first press only arms it")
        clean.disarm()
        #expect(!clean.armed, "it gives up by itself")
        deleted = clean.press()
        #expect(!deleted)
        deleted = clean.press()
        #expect(deleted && !clean.armed, "the second press deletes, and arms nothing")
        deleted = clean.press()
        #expect(!deleted, "and the next one starts over")
        #expect(ClearArming.window == .seconds(4))
    }
    #endif
}
