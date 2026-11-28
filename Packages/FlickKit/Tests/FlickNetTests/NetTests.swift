import Foundation
import Testing
import FlickCore
import FlickTestSupport
@testable import FlickNet

@Suite struct NetTests {
    @Test func joiningAColonLeadingPathStaysUnderTheBase() {
        let base = URL(string: "https://host/plex/")!
        #expect(base.joining(":/scrobble").absoluteString == "https://host/plex/:/scrobble")
        #expect(base.joining("/:/resources/x.png").absoluteString == "https://host/plex/:/resources/x.png")
        #expect(base.joining("photo/:/transcode").absoluteString == "https://host/plex/photo/:/transcode")
        #expect(URL(string: "https://host")!.joining(":/scrobble").absoluteString == "https://host/:/scrobble")
    }

    @Test func sameOriginComparesSchemeHostAndPort() {
        let base = URL(string: "https://Jf.Example/jellyfin/")!
        #expect(URL(string: "https://jf.example:443/Items/1/Images")!.sameOrigin(as: base))
        #expect(!URL(string: "http://jf.example/Items")!.sameOrigin(as: base), "plain HTTP is another origin")
        #expect(!URL(string: "https://jf.example:8920/Items")!.sameOrigin(as: base))
        #expect(!URL(string: "https://elsewhere.example/Items")!.sameOrigin(as: base))
        #expect(URL(string: "http://h:80/a")!.sameOrigin(as: URL(string: "http://h/")!))
    }

    @Test func userInfoIsDroppedFromAnAddress() {
        #expect(URL(string: "https://kid:hunter2@h:8920/jf/")!.withoutUserInfo.absoluteString == "https://h:8920/jf/")
        #expect(URL(string: "https://kid@h/")!.withoutUserInfo.absoluteString == "https://h/")
        #expect(URL(string: "https://h/a?x=1")!.withoutUserInfo.absoluteString == "https://h/a?x=1")
    }

    @Test func redactsTokens() {
        #expect(Redact.tokens("http://h/a?api_key=SECRET&x=1") == "http://h/a?api_key=***&x=1")
        #expect(Redact.tokens("u?X-Plex-Token=abc") == "u?X-Plex-Token=***")
    }

    /// Token keys match in any casing (Jellyfin's `ApiKey` / `api_key`,
    /// both accepted by the server), with the same masking.
    @Test func redactsTokenKeysInAnyCase() {
        #expect(Redact.tokens("m.m3u8?MediaSourceId=1&APIKEY=SECRET&x=1") == "m.m3u8?MediaSourceId=1&APIKEY=***&x=1")
        #expect(Redact.tokens("u?apikey=abc") == "u?apikey=***")
        #expect(Redact.tokens("u?API_KEY=abc def") == "u?API_KEY=*** def")
        #expect(Redact.tokens("u?x-plex-token=abc&y=2") == "u?x-plex-token=***&y=2")
        #expect(Redact.tokens("u?PIN=1234") == "u?PIN=***")
    }

    @Test func redactsPins() {
        #expect(Redact.pins("https://plex.tv/api/v2/home/users/u/switch?pin=1234") == "https://plex.tv/api/v2/home/users/u/switch?pin=***")
        #expect(Redact.pins("x?a=1&pin=0000&b=2") == "x?a=1&pin=***&b=2")
        #expect(Redact.tokens("x?a=1&pin=0000&b=2") == "x?a=1&pin=***&b=2")
    }

    @Test func joinKeepsReverseProxyPrefix() {
        let base = URL(string: "https://host/jellyfin")!
        #expect(base.joining("/Items").absoluteString == "https://host/jellyfin/Items")
        #expect(URL(string: "https://host/jellyfin/")!.joining("Items?x=1").absoluteString == "https://host/jellyfin/Items?x=1")
        #expect(URL(string: "https://host")!.joining("/a").absoluteString == "https://host/a")
    }

    @Test func aStreamingClientIsNotCutByTheTotalTimeoutButTheNormalOneIs() throws {
        var settings = NetworkSettings()
        settings.timeoutSecs = 1
        let normal = try HTTPClient(settings: settings).configuration
        let streaming = try HTTPClient(settings: settings, streaming: true).configuration
        #expect(normal.timeoutIntervalForRequest == 1)
        #expect(streaming.timeoutIntervalForRequest == 1)
        #expect(normal.timeoutIntervalForResource == 1)
        #expect(streaming.timeoutIntervalForResource > 3600)
    }

    @Test func settingsReachTheConfiguration() throws {
        var settings = NetworkSettings()
        settings.concurrentRequests = 3
        settings.proxy = "http://127.0.0.1:8888"
        let config = try HTTPClient(settings: settings).configuration
        #expect(config.httpMaximumConnectionsPerHost == 3)
        #expect(config.connectionProxyDictionary?["HTTPProxy"] as? String == "127.0.0.1")
        #expect(config.connectionProxyDictionary?["HTTPPort"] as? Int == 8888)
        #expect(config.httpAdditionalHeaders?["User-Agent"] as? String == HTTPClient.userAgent)
    }

    @Test func anInvalidProxyIsRefused() {
        var settings = NetworkSettings()
        settings.proxy = "ftp://"
        #expect {
            _ = try HTTPClient(settings: settings)
        } throws: { ($0 as? FlickError)?.code == "FLK-NET-006" }
    }

    @Test func httpErrorsBecomeFlickErrorsWithoutTokens() async {
        let client = HTTPClient.stubbed { _ in (401, [:], Data("nope".utf8)) }
        var request = URLRequest(url: URL(string: "https://h/Items?api_key=secret")!)
        request.httpMethod = "GET"
        do {
            _ = try await client.data(for: request)
            Issue.record("expected an error")
        } catch {
            #expect(error == .unauthorized)
            #expect(!error.message.contains("secret"))
        }
    }

    @Test func statusCodesMapLikeTheDesktop() async {
        for (status, code) in [(403, "FLK-AUTH-"), (404, "FLK-SRV-"), (504, "FLK-NET-002"), (500, "FLK-NET-004"), (418, "FLK-NET-005")] {
            let client = HTTPClient.stubbed { _ in (status, [:], Data()) }
            do {
                _ = try await client.data(from: URL(string: "https://h/x")!)
                Issue.record("expected an error for \(status)")
            } catch {
                #expect(error.code.hasPrefix(code), "\(status) -> \(error.code)")
            }
        }
    }

    @Test func stubsRouteToTheirOwnClientAndRecordRequests() async throws {
        let (a, sessionA) = HTTPClient.recordingStub { _ in (200, ["Content-Type": "text/plain"], Data("a".utf8)) }
        let b = HTTPClient.stubbed { _ in (200, [:], Data("b".utf8)) }
        let url = URL(string: "https://h/Items?x=1")!
        var post = URLRequest(url: url)
        post.httpMethod = "POST"
        post.httpBody = Data("body".utf8)
        let (da, response) = try await a.data(for: post)
        let (db, _) = try await b.data(from: url)
        #expect(String(decoding: da, as: UTF8.self) == "a")
        #expect(String(decoding: db, as: UTF8.self) == "b")
        #expect(response.value(forHTTPHeaderField: "Content-Type") == "text/plain")
        #expect(sessionA.requests.count == 1)
        #expect(sessionA.paths == ["/Items?x=1"])
        #expect(sessionA.requests[0].httpBody == Data("body".utf8))
        #expect(sessionA.requests[0].value(forHTTPHeaderField: "X-Stub-Session") == nil)
    }

    @Test func transportFailuresAreMapped() async {
        let client = HTTPClient.stubbed { _ in throw URLError(.timedOut) }
        do {
            _ = try await client.data(from: URL(string: "https://h/x")!)
            Issue.record("expected an error")
        } catch {
            #expect(error.code == "FLK-NET-002")
        }
    }

    /// FlickSync and FlickDD read the server's `error.code` and `Retry-After`; the connection test needs the `URLError` kind.
    @Test func exchangeReturnsErrorStatusesWithTheirBody() async throws {
        let origin = URL(string: "https://sync.example/api/v1/rooms")!
        let (client, session) = HTTPClient.recordingStub { request in
            request.url == origin
                ? (302, ["Location": "https://elsewhere.example/x"], Data())
                : (429, ["Retry-After": "7"], Data(#"{"error":{"code":"TOO_MANY"}}"#.utf8))
        }
        var request = URLRequest(url: origin)
        request.setValue("Bearer jwt", forHTTPHeaderField: "Authorization")
        let (data, response) = try await client.exchange(request)
        #expect(response.statusCode == 429)
        #expect(response.value(forHTTPHeaderField: "Retry-After") == "7")
        #expect(String(decoding: data, as: UTF8.self) == #"{"error":{"code":"TOO_MANY"}}"#)
        #expect(session.requests.last?.value(forHTTPHeaderField: "Authorization") == nil, "same redirect policy as data(for:)")

        let down = HTTPClient.stubbed { _ in throw URLError(.cannotFindHost) }
        do throws(URLError) {
            _ = try await down.exchange(URLRequest(url: origin))
            Issue.record("expected an error")
        } catch {
            #expect(error.code == .cannotFindHost)
        }
    }

    @Test func aRefusedPlainHTTPConnectionIsNotBlamedOnTheCertificate() {
        let error = HTTPClient.map(URLError(.appTransportSecurityRequiresSecureConnection))
        #expect(error.code == FlickCode.netInsecure.id)
        #expect(!error.message.localizedCaseInsensitiveContains("certificate"))
        #expect(HTTPClient.map(URLError(.serverCertificateUntrusted)).code == FlickCode.netTLS.id)
    }

    // MARK: Redirects and challenges

    private static func signed(_ url: String) -> URLRequest {
        var request = URLRequest(url: URL(string: url)!)
        request.setValue("MediaBrowser Token=\"abc\"", forHTTPHeaderField: "Authorization")
        request.setValue("abc", forHTTPHeaderField: "X-Emby-Token")
        request.setValue("abc", forHTTPHeaderField: "X-Plex-Token")
        request.setValue("keep", forHTTPHeaderField: "Accept-Language")
        return request
    }

    /// The request a stub saw after `first` redirected to `location`.
    private static func followed(_ first: String, to location: String) async throws -> URLRequest {
        let origin = URL(string: first)!
        let (client, session) = HTTPClient.recordingStub { request in
            request.url == origin ? (302, ["Location": location], Data()) : (200, [:], Data("ok".utf8))
        }
        _ = try await client.data(for: signed(first))
        #expect(session.requests.count == 2)
        return try #require(session.requests.last)
    }

    @Test func credentialsNeverFollowARedirectToAnotherOrigin() async throws {
        let next = try await Self.followed("https://jf.example/Items/1", to: "https://cdn.example/a.jpg?X-Plex-Token=abc&w=300")
        for name in ["Authorization", "X-Emby-Token", "X-Plex-Token"] {
            #expect(next.value(forHTTPHeaderField: name) == nil, "\(name)")
        }
        #expect(next.url?.query == "w=300", "the token in the query goes too")
        #expect(next.value(forHTTPHeaderField: "Accept-Language") == "keep")
    }

    @Test func theTMDBKeyNeverFollowsARedirectToAnotherOrigin() async throws {
        let next = try await Self.followed(
            "https://api.themoviedb.org/3/person/1?api_key=k", to: "https://elsewhere.example/3/person/1?api_key=k&language=en")
        #expect(next.url?.query == "language=en")
    }

    /// FlickDD puts the download token in `?token=` for background sessions (guide §7).
    @Test func downloadTokenNeverFollowsARedirect() async throws {
        let next = try await Self.followed(
            "https://flick.example/api/v1/downloads/d1/file?token=t1", to: "https://cdn.example/d1?token=t1&part=2")
        #expect(next.url?.query == "part=2")
        #expect(next.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func credentialsNeverFollowARedirectToPlainHTTP() async throws {
        let next = try await Self.followed("https://jf.example/Items/1", to: "http://jf.example/Items/1")
        #expect(next.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(next.value(forHTTPHeaderField: "X-Plex-Token") == nil)
    }

    @Test func credentialsFollowARedirectOnTheSameOrigin() async throws {
        let next = try await Self.followed("https://jf.example/Items/1", to: "/jellyfin/Items/1")
        #expect(next.value(forHTTPHeaderField: "Authorization") == "MediaBrowser Token=\"abc\"")
        #expect(next.value(forHTTPHeaderField: "X-Plex-Token") == "abc")
    }

    /// The size-capped download (artwork) keeps the session's redirect policy.
    @Test func aCappedDownloadKeepsTheRedirectPolicy() async throws {
        let origin = URL(string: "https://jf.example/Items/1/Images/Primary")!
        let (client, session) = HTTPClient.recordingStub { request in
            request.url == origin ? (302, ["Location": "https://cdn.example/a.jpg"], Data()) : (200, [:], Data([1, 2]))
        }
        let (data, _) = try await client.data(for: Self.signed(origin.absoluteString), limit: 1 << 20)
        #expect(data == Data([1, 2]))
        #expect(session.requests.last?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func aCappedDownloadRefusesAnOversizedBody() async throws {
        let client = HTTPClient.stubbed { _ in (200, [:], Data(count: 2048)) }
        await #expect(throws: FlickError.self) { _ = try await client.data(for: URLRequest(url: URL(string: "https://h/x")!), limit: 1024) }
        let fits = HTTPClient.stubbed { _ in (200, [:], Data(count: 1024)) }
        #expect(try await fits.data(for: URLRequest(url: URL(string: "https://h/x")!), limit: 1024).0.count == 1024)
        let missing = HTTPClient.stubbed { _ in (404, [:], Data()) }
        do {
            _ = try await missing.data(for: URLRequest(url: URL(string: "https://h/x")!), limit: 1024)
            Issue.record("expected an error")
        } catch {
            #expect(error.code == FlickCode.srvNotFound.id)
        }
    }

    private final class Sender: NSObject, URLAuthenticationChallengeSender {
        func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
        func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
        func cancel(_ challenge: URLAuthenticationChallenge) {}
    }

    /// Proxy authentication is a task-level challenge: the task delegate answers it.
    @Test func theProxyCredentialAnswersATaskLevelChallengeOnce() async throws {
        let credential = URLCredential(user: "kid", password: "hunter2", persistence: .forSession)
        let delegate = PolicyDelegate(trustAnyServer: false, proxyCredential: credential)
        let space = URLProtectionSpace(proxyHost: "proxy.local", port: 3128, type: NSURLProtectionSpaceHTTPProxy,
                                       realm: nil, authenticationMethod: NSURLAuthenticationMethodHTTPBasic)
        func challenge(failures: Int) -> URLAuthenticationChallenge {
            URLAuthenticationChallenge(protectionSpace: space, proposedCredential: nil, previousFailureCount: failures,
                                       failureResponse: nil, error: nil, sender: Sender())
        }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: URL(string: "https://jf.example/")!)
        let first = await delegate.urlSession(session, task: task, didReceive: challenge(failures: 0))
        #expect(first.0 == .useCredential && first.1 === credential)
        let retry = await delegate.urlSession(session, task: task, didReceive: challenge(failures: 1))
        #expect(retry.0 == .performDefaultHandling, "a refused credential is not offered again")
    }

    @Test func proxyErrorNeverContainsCredentials() {
        var settings = NetworkSettings()
        settings.proxy = "ftp://user:hunter2@proxy.local:1080"
        do throws(FlickError) {
            _ = try HTTPClient(settings: settings)
            Issue.record("expected an error")
        } catch {
            #expect(error.code == "FLK-NET-006")
            #expect(!error.message.contains("hunter2"))
            #expect(!error.message.contains("user:"))
        }
    }

    @Test func proxyCredentialsReachTheDictionary() throws {
        var settings = NetworkSettings()
        settings.proxy = "socks5://alice:s3cret@10.0.0.1:1081"
        let dictionary = try HTTPClient(settings: settings).configuration.connectionProxyDictionary
        #expect(dictionary?["SOCKSProxy"] as? String == "10.0.0.1")
        #expect(dictionary?["SOCKSPort"] as? Int == 1081)
        #expect(dictionary?["kCFProxyUsernameKey"] as? String == "alice")
        #expect(dictionary?["kCFProxyPasswordKey"] as? String == "s3cret")
    }
}
