import Foundation
import Observation
import OSLog
import FlickCore
import FlickNet

/// The result of pasting an invitation link.
///
/// Contract for the interface: `saved == false` with `saveFailure == nil` means
/// the server is not reachable or not ready (the `report` says which step);
/// `saveFailure != nil` means every check that matters passed but the Keychain
/// refused the link: show `saveFailure.message` and its `code`, not "added".
public struct InvitationAdded: Sendable {
    public let info: InvitationInfo
    /// Kept only when the server answers and is ready and the Keychain took it;
    /// otherwise nothing was saved.
    public let saved: Bool
    public let report: DiagnosisReport
    /// Why a link the server accepted was not kept (the desktop's `store_secret(…)?` error).
    public let saveFailure: FlickError?
}

/// The Flick Server's invitation link, which watch together and downloads both
/// use: adding, testing, forgetting it, and the identity and tokens minted from
/// it. Port of DESK `app/src/commands/flickserver.rs` and of `identity`,
/// `check_invitation` and `diagnose` in `app/src/flicksync.rs`. The link lives
/// in the Keychain (`ServerLink`); the interface only ever gets `info`.
@MainActor @Observable
public final class FlickServerService {
    /// What the interface may know about the saved invitation: never the key.
    public private(set) var info: InvitationInfo?
    /// The saved invitation, for the services that sign in with it. Observed:
    /// a new key for the same address must still reach downloads.
    public private(set) var invitation: Invitation?
    /// Bumped at every save or removal, even of an equal-looking link: the
    /// desktop re-reads watch together's status after each one (`Connection.tsx`).
    public private(set) var revision = 0

    @ObservationIgnored private let serverLink: ServerLink
    @ObservationIgnored private let http: @MainActor () -> HTTPClient
    @ObservationIgnored private let who: @MainActor () -> Identity
    @ObservationIgnored private let enabled: @MainActor () -> Bool
    private static let log = Logger(subsystem: "com.seoloon.flick", category: "flickserver")
    /// Lifetime of a minted token, in seconds.
    nonisolated static let tokenTTL = 3600

    /// `enabled`: the watch together setting (the connection test needs it, tokens do not).
    public init(link: ServerLink, http: @escaping @MainActor () -> HTTPClient, identity: @escaping @MainActor () -> Identity, enabled: @escaping @MainActor () -> Bool) {
        serverLink = link
        self.http = http
        who = identity
        self.enabled = enabled
        remember(link.stored())
    }

    /// Checks a pasted link against its server, and keeps it (in the Keychain)
    /// when the server answers and is ready. A bad link throws, with a sentence for the user.
    public func add(link: String) async throws(InviteError) -> InvitationAdded {
        let invitation = try Invitation.parse(link)
        let report = await Diagnosis.run(http: http(), base: invitation.baseURL, token: Self.tokens(invitation.key, who()))
        var saved = report.reachableAndReady
        var saveFailure: FlickError?
        if saved {
            do throws(FlickError) {
                try serverLink.save(invitation)
                remember(invitation)
            } catch {
                Self.log.error("the invitation could not be saved: \(String(describing: error), privacy: .public)")
                saved = false
                saveFailure = error
            }
        }
        return InvitationAdded(info: InvitationInfo(invitation), saved: saved, report: report, saveFailure: saveFailure)
    }

    /// Forgets the server. A Keychain refusal is thrown: the person is told, the link stays.
    public func clear() throws(FlickError) {
        do throws(FlickError) {
            try serverLink.clear()
            remember(nil)
        } catch {
            Self.log.error("the invitation could not be removed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    /// "Test the connection": the settings as they are right now, step by step.
    public func diagnose() async -> DiagnosisReport {
        guard enabled(), let invitation else { return .configFailed(UserMessage.notConfigured.text) }
        return await Diagnosis.run(http: http(), base: invitation.baseURL, token: Self.tokens(invitation.key, who()))
    }

    /// A fresh one-hour JWT for the saved invitation, or `nil` without one.
    public func token() -> String? {
        guard let invitation else { return nil }
        return Token.mint(key: invitation.key, who: who(), ttl: Self.tokenTTL, now: Int(Date().timeIntervalSince1970))
    }

    /// Who this device is in a room (D-C5-12): the chosen name, else the active
    /// profile's, else the first enabled server account's, else "Flick", 64 characters at most.
    public nonisolated static func identity(displayName: String?, profileName: String?, accountName: String?, deviceID: String) -> Identity {
        let name = [displayName, profileName, accountName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? "Flick"
        // 64 characters as the desktop counts them (Unicode scalars).
        return Identity(userID: Token.sanitizeUserID(deviceID), displayName: String(String.UnicodeScalarView(name.unicodeScalars.prefix(64))))
    }

    private nonisolated static func tokens(_ key: SigningKey, _ who: Identity) -> @Sendable () async throws(SyncError) -> String {
        { Token.mint(key: key, who: who, ttl: tokenTTL, now: Int(Date().timeIntervalSince1970)) }
    }

    private func remember(_ invitation: Invitation?) {
        self.invitation = invitation
        info = invitation.map { InvitationInfo($0) }
        revision &+= 1
    }
}
