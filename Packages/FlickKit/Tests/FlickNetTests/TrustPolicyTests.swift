import Foundation
import Testing
import FlickTestSupport
@testable import FlickNet

/// "Accept self-signed certificates": one policy every connection to a
/// server honours, switched while the connections live.
@Suite struct TrustPolicyTests {
    @Test func aSelfSignedServerIsTrustedOnlyWithTheOptIn() {
        let challenge = ServerTrustChallenge.make()
        let policy = TrustPolicy()
        #expect(policy.answer(challenge) == nil, "off: the system checks the certificate")
        policy.trustAnyServer = true
        let answer = policy.answer(challenge)
        #expect(answer?.0 == .useCredential && answer?.1 != nil)
        policy.trustAnyServer = false
        #expect(policy.answer(challenge) == nil, "switched off again at once")
    }

    @Test func otherChallengesAreNeverAnswered() {
        let policy = TrustPolicy(trustAnyServer: true)
        let space = URLProtectionSpace(host: "jf.example", port: 443, protocol: NSURLProtectionSpaceHTTPS,
                                       realm: nil, authenticationMethod: NSURLAuthenticationMethodHTTPBasic)
        let basic = URLAuthenticationChallenge(protectionSpace: space, proposedCredential: nil, previousFailureCount: 0,
                                               failureResponse: nil, error: nil, sender: ServerTrustChallengeSender())
        #expect(policy.answer(basic) == nil)
    }

    @Test func theHTTPClientDelegateFollowsTheSetting() async {
        let challenge = ServerTrustChallenge.make()
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let off = await PolicyDelegate(trustAnyServer: false, proxyCredential: nil).urlSession(session, didReceive: challenge)
        #expect(off.0 == .performDefaultHandling)
        let on = await PolicyDelegate(trustAnyServer: true, proxyCredential: nil).urlSession(session, didReceive: challenge)
        #expect(on.0 == .useCredential)
    }
}

private final class ServerTrustChallengeSender: NSObject, URLAuthenticationChallengeSender {
    func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
    func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
    func cancel(_ challenge: URLAuthenticationChallenge) {}
}
