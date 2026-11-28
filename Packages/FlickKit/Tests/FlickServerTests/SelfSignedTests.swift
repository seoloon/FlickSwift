import Foundation
import Testing
import FlickNet
import FlickTestSupport
@testable import FlickServer

/// Self-hosted servers on a local network often have their own certificate:
/// with "Accept self-signed certificates" on, the watch rooms' WebSocket and
/// the downloads take it, as `HTTPClient` does; off, the system checks it.
@Suite(.serialized) struct SelfSignedTests {
    @Test func theRoomSocketFollowsTheSetting() async {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.webSocketTask(with: URL(string: "wss://flick-test.local/ws")!)
        let trust = TrustPolicy()
        let watcher = SocketWatcher(trust: trust)
        #expect(await watcher.urlSession(session, task: task, didReceive: ServerTrustChallenge.make()).0 == .performDefaultHandling)
        trust.trustAnyServer = true
        #expect(await watcher.urlSession(session, task: task, didReceive: ServerTrustChallenge.make()).0 == .useCredential)
    }

    @Test func downloadsFollowTheSettingLive() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let transport = URLSessionTransport(directory: dir, configuration: .ephemeral)
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        defer { URLSessionTransport.trust.trustAnyServer = false }
        URLSessionTransport.trust.trustAnyServer = false
        #expect(await transport.urlSession(session, didReceive: ServerTrustChallenge.make()).0 == .performDefaultHandling)
        URLSessionTransport.trust.trustAnyServer = true
        #expect(await transport.urlSession(session, didReceive: ServerTrustChallenge.make()).0 == .useCredential)
        let task: URLSessionTask = session.downloadTask(with: URL(string: "https://flick-test.local/x")!)
        #expect(await transport.urlSession(session, task: task, didReceive: ServerTrustChallenge.make()).0 == .useCredential)
    }
}
