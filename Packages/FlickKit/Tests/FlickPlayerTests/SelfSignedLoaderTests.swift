import AVFoundation
import Testing
import FlickNet
import FlickTestSupport
@testable import FlickPlayer

/// The system player and a server with its own certificate: answered only
/// with "Accept self-signed certificates" on.
@Suite struct SelfSignedLoaderTests {
    @Test func theCertificateIsAcceptedOnlyWithTheOptIn() {
        let asset = AVURLAsset(url: URL(string: "https://flick-test.local/v.m3u8")!)
        let on = SelfSignedLoader(trust: TrustPolicy(trustAnyServer: true))
        let accepted = ServerTrustChallenge.Recorder()
        #expect(on.resourceLoader(asset.resourceLoader, shouldWaitForResponseTo: ServerTrustChallenge.make(recording: accepted)))
        #expect(accepted.used != nil)

        let off = SelfSignedLoader(trust: TrustPolicy())
        let refused = ServerTrustChallenge.Recorder()
        #expect(!off.resourceLoader(asset.resourceLoader, shouldWaitForResponseTo: ServerTrustChallenge.make(recording: refused)))
        #expect(refused.used == nil, "off: AVFoundation checks the certificate itself")
    }
}
