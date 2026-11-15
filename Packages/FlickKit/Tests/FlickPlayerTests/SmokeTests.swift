import Libmpv
import Testing
@testable import FlickPlayer

@Suite struct SmokeTests {
    /// MPVKit (LGPL) links on the host and exposes the libmpv client API.
    @Test func moduleLinks() {
        let version = mpv_client_api_version()
        #expect(version >> 16 >= 2, "client API \(version >> 16).\(version & 0xFFFF)")
    }
}
