import Foundation
import FlickCore
import FlickNet
import FlickTestSupport
@testable import FlickProviders

/// JSON helpers and a provider wired to a stub, shared by the Jellyfin tests.
enum Stub {
    static func json(_ object: Any, status: Int = 200) -> (Int, [String: String], Data) {
        // swiftlint:disable:next force_try
        (status, ["Content-Type": "application/json"], try! JSONSerialization.data(withJSONObject: object))
    }

    static func empty(_ status: Int = 204) -> (Int, [String: String], Data) {
        (status, [:], Data())
    }

    static let identity = JellyfinIdentity(device: "test", deviceId: "dev", version: "0")

    static func descriptor(id: ServerID = ServerID(), baseURL: String = "http://jf.test/", isAdmin: Bool = false) -> ServerDescriptor {
        ServerDescriptor(
            id: id, kind: .jellyfin, name: "jf", remoteID: "jf", baseURL: URL(string: baseURL)!,
            user: UserProfile(id: "u1", name: "Antoine", avatar: nil, isAdmin: isAdmin)
        )
    }

    /// A provider whose server answers with `handler`; the session records what it received.
    static func provider(
        baseURL: String = "http://jf.test/",
        isAdmin: Bool = false,
        _ handler: @escaping StubHandler
    ) -> (provider: JellyfinProvider, session: StubSession) {
        let (client, session) = HTTPClient.recordingStub(handler)
        let provider = JellyfinProvider(descriptor: descriptor(baseURL: baseURL, isAdmin: isAdmin), http: client, identity: identity, token: "tok")
        return (provider, session)
    }

    static func auth(_ handler: @escaping StubHandler) -> (auth: JellyfinAuth, session: StubSession) {
        let (client, session) = HTTPClient.recordingStub(handler)
        return (JellyfinAuth(http: client, identity: identity), session)
    }
}

extension URLRequest {
    /// The decoded value of a query parameter.
    func param(_ name: String) -> String? {
        guard let url, let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        return items.first { $0.name == name }?.value
    }

    var route: String { url?.path ?? "" }
}

extension StubSession {
    func requests(to path: String) -> [URLRequest] { requests.filter { $0.route == path } }
}
