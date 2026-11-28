import FlickCore
import FlickStorage
import Foundation
import OSLog

/// The one saved invitation link (address and key) that watch together and
/// downloads both use. It is a secret, so it lives in the Keychain. Port of
/// `DESK/app/src/flickserver.rs`, without the move from `flicksync-invite`:
/// Flick Swift never wrote that entry.
public struct ServerLink: Sendable {
    /// Keychain entry of the Flick Server invitation link.
    public static let entry = "flickserver-invite"
    private static let log = Logger(subsystem: "com.seoloon.flick", category: "flickserver")
    private let secrets: any SecretsBackend

    public init(secrets: any SecretsBackend) {
        self.secrets = secrets
    }

    /// The saved invitation, if any. A link that no longer parses (the format
    /// moved on, the entry was damaged) counts as none: it is logged without its content.
    public func stored() -> Invitation? {
        let link: String?
        do {
            link = try Secrets.load(key: Self.entry, in: secrets)
        } catch {
            Self.log.error("the saved invitation cannot be read: \(String(describing: error), privacy: .public)")
            return nil
        }
        guard let link else { return nil }
        do throws(InviteError) {
            return try Invitation.parse(link)
        } catch {
            Self.log.warning("the saved invitation is unusable: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    public func save(_ invitation: Invitation) throws(FlickError) {
        do {
            try Secrets.store(invitation.link, key: Self.entry, in: secrets)
        } catch {
            throw (error as? FlickError) ?? .storage(FlickCode.stoSecretSave.tag("Flick could not save the Flick Server link in the system store."))
        }
    }

    /// Forgets the server.
    public func clear() throws(FlickError) {
        do {
            try Secrets.delete(key: Self.entry, in: secrets)
        } catch {
            throw (error as? FlickError) ?? .storage(FlickCode.stoCredentialStore.tag("Flick could not remove the Flick Server link from the system store."))
        }
    }
}
