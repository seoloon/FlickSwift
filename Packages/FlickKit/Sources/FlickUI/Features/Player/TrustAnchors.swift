import Foundation

/// Mozilla's root certificates (curl's `cacert.pem`, extracted from NSS's
/// `certdata.txt`, MPL-2.0), shipped in `Resources/Certificates`. mpv's
/// GnuTLS has no system trust store on iOS and tvOS, so it verifies HTTPS
/// servers against these there (`MPVOptions.trustAnchors(bundled:)`, R-F-1).
/// Listed on the Licences screen. Refresh from https://curl.se/ca/cacert.pem
/// (check `cacert.pem.sha256`).
enum TrustAnchors {
    static var bundled: URL? {
        Bundle.module.url(forResource: "cacert", withExtension: "pem", subdirectory: "Certificates")
    }
}
