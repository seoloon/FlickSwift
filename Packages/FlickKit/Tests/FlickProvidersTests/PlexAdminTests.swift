import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// Port of `DESK/crates/providers/plex/src/admin.rs`, against stubbed answers.
@Suite struct PlexAdminTests {
    @Test func plexAdminMapsButlerAccountsAndSessions() async throws {
        let (p, _) = PlexStub.provider { request in
            switch request.route {
            case "/":
                return Stub.json(["MediaContainer": ["friendlyName": "Den", "version": "1.40", "platform": "Linux", "platformVersion": "6.1",
                                                      "transcoderActiveVideoSessions": 2, "myPlexSubscription": true]])
            case "/status/sessions":
                return Stub.json(["MediaContainer": ["Metadata": [
                    ["title": "Pilot", "grandparentTitle": "Show", "User": ["tag": "Léa"], "Player": ["product": "Plex Web", "title": "Chrome", "state": "playing"],
                     "Session": ["id": "abc"], "TranscodeSession": ["key": "x"]],
                    ["title": "Heat", "User": ["tag": "Max"], "Player": ["product": "Plex", "title": "TV", "state": "paused"]],
                ]]])
            case "/accounts":
                return Stub.json(["MediaContainer": ["Account": [["id": 0, "name": ""], ["id": 1, "name": "Owner"], ["id": 5, "name": "Guest"]]]])
            case "/butler":
                return Stub.json(["MediaContainer": ["ButlerTasks": ["ButlerTask": [
                    ["name": "BackupDatabase", "title": "Backup Database", "enabled": true],
                    ["name": "CleanOldBundles", "enabled": false],
                ]]]])
            default: return Stub.empty(404)
            }
        }
        let info = try await p.serverInfo()
        #expect(info.name == "Den" && info.version == "1.40" && info.os == "Linux 6.1" && info.updateAvailable == nil)
        #expect(info.extra == [AdminFact("Plex Pass", "true"), AdminFact("Active video transcodes", "2")])

        let sessions = try await p.sessions()
        #expect(sessions[0] == AdminSession(id: "abc", user: "Léa", client: "Plex Web", device: "Chrome", title: "Show — Pilot", state: "playing", transcoding: true))
        #expect(sessions[1].title == "Heat" && sessions[1].transcoding == false)

        let users = try await p.users()
        #expect(users.map(\.id) == ["1", "5"] && users.map(\.isAdmin) == [true, false])

        let tasks = try await p.tasks()
        #expect(tasks == [AdminTask(id: "BackupDatabase", name: "Backup Database", category: "Butler", state: "Scheduled"),
                          AdminTask(id: "CleanOldBundles", name: "CleanOldBundles", category: "Butler", state: "Disabled")])
    }

    @Test func plexRunAndScanUseTheRightVerbsAndPaths() async throws {
        let (p, session) = PlexStub.provider { _ in Stub.empty() }
        try await p.runTask("BackupDatabase")
        try await p.scanLibrary(ItemRef(server: p.descriptor.id, key: "section:3"))
        #expect(session.requests(to: "/butler/BackupDatabase")[0].httpMethod == "POST")
        #expect(session.requests(to: "/library/sections/3/refresh")[0].httpMethod == "GET")
    }

    @Test func plexScanNeedsASectionKey() async {
        let (p, session) = PlexStub.provider { _ in Stub.empty() }
        let error = await thrownError { try await p.scanLibrary(ItemRef(server: p.descriptor.id, key: "12345")) }
        guard case .invalid(let message) = error else { Issue.record("expected invalid, got \(String(describing: error))"); return }
        #expect(message.contains("This is not a Plex library section."))
        #expect(session.requests.isEmpty)
    }

    @Test func plexLogsAreUnsupported() async {
        let (p, _) = PlexStub.provider { _ in Stub.empty() }
        let error = await thrownError { try await p.logs() }
        guard case .unsupported(let message) = error else { Issue.record("expected unsupported, got \(String(describing: error))"); return }
        #expect(message.contains("Plex only offers its logs as a zipped download, so they cannot be browsed here."))
    }
}
