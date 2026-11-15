import Testing
@testable import FlickPlayer

// Port of `DESK/crates/player/src/tracks.rs` tests.

private func track(_ kind: String, _ id: Int64, ff: Int64?, ext: String?) -> MPVNode {
    var m: [String: MPVNode] = ["type": .string(kind), "id": .int64(id), "external": .flag(ext != nil)]
    if let ff { m["ff-index"] = .int64(ff) }
    if let ext { m["external-filename"] = .string(ext) }
    return .map(m)
}

@Suite struct MPVTracksTests {
    @Test func mapsContainerIndexesAndExternalURLs() {
        let list = MPVNode.array([
            track("video", 1, ff: 0, ext: nil),
            track("audio", 1, ff: 1, ext: nil),
            track("audio", 2, ff: 2, ext: nil),
            track("sub", 1, ff: 4, ext: nil),
            track("sub", 2, ff: nil, ext: "http://srv/sub.srt"),
        ])
        let tracks = MPVTracks.parse(list)
        #expect(MPVTracks.engineID(in: tracks, kind: .audio, streamIndex: 2, externalURL: nil) == 2)
        #expect(MPVTracks.engineID(in: tracks, kind: .sub, streamIndex: 4, externalURL: nil) == 1)
        #expect(MPVTracks.engineID(in: tracks, kind: .sub, streamIndex: nil, externalURL: "http://srv/sub.srt") == 2)
        #expect(MPVTracks.engineID(in: tracks, kind: .audio, streamIndex: 9, externalURL: nil) == nil)
    }
}
