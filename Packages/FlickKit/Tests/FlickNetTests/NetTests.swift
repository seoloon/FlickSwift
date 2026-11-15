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

    @Test func aRefusedPlainHTTPConnectionIsNotBlamedOnTheCertificate() {
        let error = HTTPClient.map(URLError(.appTransportSecurityRequiresSecureConnection))
        #expect(error.code == FlickCode.netInsecure.id)
        #expect(!error.message.localizedCaseInsensitiveContains("certificate"))
        #expect(HTTPClient.map(URLError(.serverCertificateUntrusted)).code == FlickCode.netTLS.id)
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
