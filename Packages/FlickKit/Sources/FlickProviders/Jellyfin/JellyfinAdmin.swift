import Foundation
import FlickCore

/// Administration surface, for an administrator account; the server still
/// authorises every call. Port of `DESK/crates/providers/jellyfin/src/admin.rs`.
extension JellyfinProvider: AdminProvider {
    public func serverInfo() async throws -> AdminServerInfo {
        let i: SystemInfoDto = try await adminCall { () async throws(FlickError) in try await get("System/Info") }
        var extra: [AdminFact] = []
        if let a = i.localAddress { extra.append(AdminFact("Local address", a)) }
        if let r = i.hasPendingRestart { extra.append(AdminFact("Restart pending", String(r))) }
        if let e = i.encoderLocation { extra.append(AdminFact("FFmpeg", e)) }
        return AdminServerInfo(name: i.serverName ?? "", version: i.version ?? "", os: i.operatingSystemDisplayName,
                               updateAvailable: i.hasUpdateAvailable, extra: extra)
    }

    public func sessions() async throws -> [AdminSession] {
        let s: [SessionInfoDto] = try await adminCall { () async throws(FlickError) in
            try await get("Sessions", [("activeWithinSeconds", "960")])
        }
        return s.map {
            AdminSession(id: $0.id, user: $0.userName ?? "", client: $0.client ?? "", device: $0.deviceName ?? "",
                         title: $0.nowPlayingItem?.name,
                         state: $0.playState.map { $0.isPaused ? "Paused" : ($0.playMethod ?? "Idle") },
                         transcoding: $0.transcodingInfo != nil)
        }
    }

    public func users() async throws -> [AdminUser] {
        let u: [UserDto] = try await adminCall { () async throws(FlickError) in try await get("Users") }
        return u.map {
            AdminUser(id: $0.id, name: $0.name, isAdmin: $0.policy?.isAdministrator ?? false,
                      isDisabled: $0.policy?.isDisabled ?? false, lastActivity: $0.lastActivityDate)
        }
    }

    public func tasks() async throws -> [AdminTask] {
        let t: [TaskInfoDto] = try await adminCall { () async throws(FlickError) in
            try await get("ScheduledTasks", [("isHidden", "false")])
        }
        return t.map {
            AdminTask(id: $0.id, name: $0.name, category: $0.category, state: $0.state,
                      progress: $0.currentProgressPercentage, lastResult: $0.lastExecutionResult?.status)
        }
    }

    public func runTask(_ id: String) async throws {
        try await adminCall { () async throws(FlickError) in try await sendEmpty("POST", "ScheduledTasks/Running/\(id)") }
    }

    public func scanLibrary(_ library: ItemRef) async throws {
        try checkServer(library)
        try await adminCall { () async throws(FlickError) in
            try await sendEmpty("POST", "Items/\(library.key)/Refresh", [("Recursive", "true"), ("MetadataRefreshMode", "Default")])
        }
    }

    public func logs() async throws -> [String] {
        let files: [LogFileDto] = try await adminCall { () async throws(FlickError) in try await get("System/Logs") }
        return files.map(\.name)
    }
}

private struct SystemInfoDto: Decodable, Sendable {
    var serverName: String?
    var version: String?
    var operatingSystemDisplayName: String?
    var hasUpdateAvailable: Bool?
    var hasPendingRestart: Bool?
    var localAddress: String?
    var encoderLocation: String?

    enum CodingKeys: String, CodingKey {
        case serverName = "ServerName", version = "Version", operatingSystemDisplayName = "OperatingSystemDisplayName"
        case hasUpdateAvailable = "HasUpdateAvailable", hasPendingRestart = "HasPendingRestart"
        case localAddress = "LocalAddress", encoderLocation = "EncoderLocation"
    }
}

private struct SessionInfoDto: Decodable, Sendable {
    var id: String
    var userName: String?
    var client: String?
    var deviceName: String?
    var nowPlayingItem: Named?
    var playState: PlayStateDto?
    /// Present while the server transcodes: only its presence matters.
    var transcodingInfo: Present?

    struct Named: Decodable, Sendable {
        var name: String?
        enum CodingKeys: String, CodingKey { case name = "Name" }
    }

    struct PlayStateDto: Decodable, Sendable {
        var isPaused: Bool
        var playMethod: String?
        enum CodingKeys: String, CodingKey { case isPaused = "IsPaused", playMethod = "PlayMethod" }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            isPaused = try c.decodeIfPresent(Bool.self, forKey: .isPaused) ?? false
            playMethod = try c.decodeIfPresent(String.self, forKey: .playMethod)
        }
    }

    struct Present: Decodable, Sendable {
        init(from decoder: any Decoder) throws {}
    }

    enum CodingKeys: String, CodingKey {
        case id = "Id", userName = "UserName", client = "Client", deviceName = "DeviceName"
        case nowPlayingItem = "NowPlayingItem", playState = "PlayState", transcodingInfo = "TranscodingInfo"
    }
}

private struct TaskInfoDto: Decodable, Sendable {
    var id: String
    var name: String
    var category: String?
    var state: String
    var currentProgressPercentage: Double?
    var lastExecutionResult: LastResult?

    struct LastResult: Decodable, Sendable {
        var status: String?
        enum CodingKeys: String, CodingKey { case status = "Status" }
    }

    enum CodingKeys: String, CodingKey {
        case id = "Id", name = "Name", category = "Category", state = "State"
        case currentProgressPercentage = "CurrentProgressPercentage", lastExecutionResult = "LastExecutionResult"
    }
}

private struct LogFileDto: Decodable, Sendable {
    var name: String
    enum CodingKeys: String, CodingKey { case name = "Name" }
}
