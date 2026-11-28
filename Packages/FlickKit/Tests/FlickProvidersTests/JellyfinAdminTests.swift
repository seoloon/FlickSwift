import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickProviders

/// Port of `DESK/crates/providers/jellyfin/src/admin.rs`, against stubbed answers.
@Suite struct JellyfinAdminTests {
    @Test func jellyfinAdminReadsInfoSessionsTasksUsersAndLogs() async throws {
        let (p, session) = Stub.provider(isAdmin: true) { request in
            switch request.route {
            case "/System/Info":
                return Stub.json(["ServerName": "Home", "Version": "10.9.1", "OperatingSystemDisplayName": "Linux", "HasUpdateAvailable": true,
                                  "HasPendingRestart": false, "LocalAddress": "http://10.0.0.2:8096", "EncoderLocation": "/usr/bin/ffmpeg"])
            case "/Sessions":
                return Stub.json([
                    ["Id": "s1", "UserName": "Léa", "Client": "Flick", "DeviceName": "iPhone", "NowPlayingItem": ["Name": "Dune"],
                     "PlayState": ["IsPaused": true], "TranscodingInfo": ["Bitrate": 1]],
                    ["Id": "s2", "PlayState": ["IsPaused": false, "PlayMethod": "DirectPlay"]],
                    ["Id": "s3"],
                ])
            case "/Users":
                return Stub.json([["Id": "u1", "Name": "Antoine", "Policy": ["IsAdministrator": true, "IsDisabled": false], "LastActivityDate": "2026-01-01"],
                                  ["Id": "u2", "Name": "Kid", "Policy": ["IsDisabled": true]], ["Id": "u3", "Name": "NoPolicy"]])
            case "/ScheduledTasks":
                return Stub.json([["Id": "t1", "Name": "Scan media library", "Category": "Library", "State": "Running",
                                   "CurrentProgressPercentage": 42.5, "LastExecutionResult": ["Status": "Completed"]]])
            case "/System/Logs":
                return Stub.json([["Name": "log_1.log"], ["Name": "log_2.log"]])
            default: return Stub.empty(404)
            }
        }
        let info = try await p.serverInfo()
        #expect(info.name == "Home" && info.version == "10.9.1" && info.os == "Linux" && info.updateAvailable == true)
        #expect(info.extra == [AdminFact("Local address", "http://10.0.0.2:8096"), AdminFact("Restart pending", "false"), AdminFact("FFmpeg", "/usr/bin/ffmpeg")])

        let sessions = try await p.sessions()
        #expect(session.requests(to: "/Sessions")[0].param("activeWithinSeconds") == "960")
        #expect(sessions[0] == AdminSession(id: "s1", user: "Léa", client: "Flick", device: "iPhone", title: "Dune", state: "Paused", transcoding: true))
        #expect(sessions[1].state == "DirectPlay" && sessions[1].transcoding == false)
        #expect(sessions[2].state == nil && sessions[2].user == "")

        let users = try await p.users()
        #expect(users.map(\.isAdmin) == [true, false, false] && users.map(\.isDisabled) == [false, true, false])
        #expect(users[0].lastActivity == "2026-01-01")

        let tasks = try await p.tasks()
        #expect(session.requests(to: "/ScheduledTasks")[0].param("isHidden") == "false")
        #expect(tasks == [AdminTask(id: "t1", name: "Scan media library", category: "Library", state: "Running", progress: 42.5, lastResult: "Completed")])
        #expect(try await p.logs() == ["log_1.log", "log_2.log"])
    }

    @Test func jellyfinScanAndRunPostTheRightPaths() async throws {
        let (p, session) = Stub.provider(isAdmin: true) { _ in Stub.empty() }
        try await p.runTask("t1")
        try await p.scanLibrary(ItemRef(server: p.descriptor.id, key: "lib9"))
        let run = session.requests(to: "/ScheduledTasks/Running/t1")
        #expect(run.count == 1 && run[0].httpMethod == "POST")
        let scan = session.requests(to: "/Items/lib9/Refresh")
        #expect(scan.count == 1 && scan[0].httpMethod == "POST")
        #expect(scan[0].param("Recursive") == "true" && scan[0].param("MetadataRefreshMode") == "Default")
    }

    @Test func aRefusalIsForbiddenWhetherItIs401Or403() async {
        for status in [401, 403] {
            let (p, _) = Stub.provider { _ in Stub.json([:], status: status) }
            let error = await thrownError { try await p.users() }
            guard case .forbidden = error else { Issue.record("status \(status) gave \(String(describing: error))"); continue }
        }
    }
}
