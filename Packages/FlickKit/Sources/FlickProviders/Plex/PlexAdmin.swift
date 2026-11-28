import Foundation
import FlickCore

/// Admin surface for servers owned by the signed-in account: only what the
/// server itself exposes; the rest is `unsupported`.
/// Port of `DESK/crates/providers/plex/src/admin.rs`.
extension PlexProvider: AdminProvider {
    public func serverInfo() async throws -> AdminServerInfo {
        let r: PlexEnvelope<RootDto> = try await adminCall { () async throws(FlickError) in try await get("") }
        let c = r.container
        var extra = [AdminFact("Plex Pass", String(c.myPlexSubscription))]
        if let n = c.transcoderActiveVideoSessions { extra.append(AdminFact("Active video transcodes", String(n))) }
        return AdminServerInfo(name: c.friendlyName ?? "", version: c.version ?? "",
                               os: c.platform.map { "\($0) \(c.platformVersion ?? "")" }, extra: extra)
    }

    public func sessions() async throws -> [AdminSession] {
        let s: PlexEnvelope<SessionsDto> = try await adminCall { () async throws(FlickError) in try await get("status/sessions") }
        return s.container.metadata.map { m in
            AdminSession(id: m.session?.id ?? "", user: m.user?.tag ?? "", client: m.player?.product ?? "", device: m.player?.title ?? "",
                         title: m.grandparentTitle.map { "\($0) — \(m.title ?? "")" } ?? m.title ?? "",
                         state: m.player?.state, transcoding: m.transcodeSession != nil)
        }
    }

    public func users() async throws -> [AdminUser] {
        let a: PlexEnvelope<AccountsDto> = try await adminCall { () async throws(FlickError) in try await get("accounts") }
        return a.container.accounts.filter { $0.id > 0 }.map {
            // PMS does not expose roles in its local account list; the owner is id 1.
            AdminUser(id: String($0.id), name: $0.name ?? "", isAdmin: $0.id == 1, isDisabled: false)
        }
    }

    public func tasks() async throws -> [AdminTask] {
        let b: PlexEnvelope<ButlerDto> = try await adminCall { () async throws(FlickError) in try await get("butler") }
        return b.container.butlerTasks?.entries.map {
            AdminTask(id: $0.name, name: $0.title ?? $0.name, category: "Butler", state: $0.enabled == true ? "Scheduled" : "Disabled")
        } ?? []
    }

    public func runTask(_ id: String) async throws {
        try await adminCall { () async throws(FlickError) in try await sendEmpty("POST", "butler/\(id)") }
    }

    public func scanLibrary(_ library: ItemRef) async throws {
        try checkServer(library)
        guard library.key.hasPrefix("section:") else {
            throw FlickError.invalid(FlickCode.srvBadSection.tag("This is not a Plex library section."))
        }
        let section = library.key.dropFirst("section:".count)
        try await adminCall { () async throws(FlickError) in try await sendEmpty("GET", "library/sections/\(section)/refresh") }
    }

    public func logs() async throws -> [String] {
        throw FlickError.unsupported(FlickCode.srvUnsupported.tag("Plex only offers its logs as a zipped download, so they cannot be browsed here."))
    }
}

private struct RootDto: Decodable, Sendable {
    var friendlyName: String?
    var version: String?
    var platform: String?
    var platformVersion: String?
    var transcoderActiveVideoSessions: Int?
    var myPlexSubscription: Bool

    enum CodingKeys: String, CodingKey {
        case friendlyName, version, platform, platformVersion, transcoderActiveVideoSessions, myPlexSubscription
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        friendlyName = try c.decodeIfPresent(String.self, forKey: .friendlyName)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        platform = try c.decodeIfPresent(String.self, forKey: .platform)
        platformVersion = try c.decodeIfPresent(String.self, forKey: .platformVersion)
        transcoderActiveVideoSessions = try c.decodeIfPresent(Int.self, forKey: .transcoderActiveVideoSessions)
        myPlexSubscription = try c.decodeIfPresent(Bool.self, forKey: .myPlexSubscription) ?? false
    }
}

private struct SessionsDto: Decodable, Sendable {
    @PlexList var metadata: [Entry]
    enum CodingKeys: String, CodingKey { case metadata = "Metadata" }

    struct Entry: Decodable, Sendable {
        var title: String?
        var grandparentTitle: String?
        var user: UserTag?
        var player: Player?
        var session: SessionID?
        var transcodeSession: Present?

        enum CodingKeys: String, CodingKey {
            case title, grandparentTitle
            case user = "User", player = "Player", session = "Session", transcodeSession = "TranscodeSession"
        }
    }

    struct UserTag: Decodable, Sendable { var tag: String? }
    struct Player: Decodable, Sendable {
        var product: String?
        var title: String?
        var state: String?
    }
    struct SessionID: Decodable, Sendable { var id: String? }
    struct Present: Decodable, Sendable { init(from decoder: any Decoder) throws {} }
}

private struct AccountsDto: Decodable, Sendable {
    @PlexList var accounts: [Account]
    enum CodingKeys: String, CodingKey { case accounts = "Account" }

    struct Account: Decodable, Sendable {
        var id: Int
        var name: String?
    }
}

private struct ButlerDto: Decodable, Sendable {
    var butlerTasks: Tasks?
    enum CodingKeys: String, CodingKey { case butlerTasks = "ButlerTasks" }

    struct Tasks: Decodable, Sendable {
        @PlexList var entries: [Entry]
        enum CodingKeys: String, CodingKey { case entries = "ButlerTask" }
    }

    struct Entry: Decodable, Sendable {
        var name: String
        var title: String?
        var enabled: Bool?
    }
}
