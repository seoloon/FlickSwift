import Testing
import FlickCore
@testable import FlickPlayer

/// D22: a server stream is matched to an `AVMediaSelectionOption` by its rank
/// among the streams of the same type, then by language when in doubt.
/// `Track.engineID` is the option's index.
@Suite struct NativeTracksTests {
    private static func option(_ language: String?, title: String? = nil, forced: Bool = false, selected: Bool = false) -> NativeTracks.Option {
        NativeTracks.Option(language: language, title: title, forced: forced, selected: selected)
    }

    private static let source = MediaSource(
        id: "s",
        video: [VideoStream(index: 0, codec: .hevc, width: 1920, height: 1080, range: .sdr)],
        audio: [
            AudioStream(index: 1, codec: .eac3, channels: 6, language: "eng", title: "English 5.1", isDefault: true),
            AudioStream(index: 2, codec: .aac, channels: 2, language: "fre"),
            AudioStream(index: 3, codec: .aac, channels: 2, language: "eng", title: "Commentary", isCommentary: true),
        ],
        subtitles: [
            SubtitleStream(index: 4, format: .srt, language: "fre", external: true),
            SubtitleStream(index: 5, format: .webVTT, language: "eng"),
            SubtitleStream(index: 6, format: .webVTT, language: "fre", forced: true),
        ]
    )

    @Test func nativeTracksMatchByOrderThenLanguage() {
        // Same count, same order: by rank; the option index is the engine id.
        let inOrder = NativeTracks.match(streams: Self.source, options: [Self.option("en"), Self.option("fr", selected: true), Self.option("en-US")], kind: .audio)
        #expect(inOrder.map(\.streamIndex) == [1, 2, 3])
        #expect(inOrder.map(\.engineID) == [0, 1, 2])
        #expect(inOrder.map(\.kind) == [.audio, .audio, .audio])
        #expect(inOrder.map(\.selected) == [false, true, false])
        #expect(inOrder[0].title == "English 5.1")
        #expect(inOrder[0].codec == "eac3")
        #expect(inOrder[0].channels == 6)
        #expect(inOrder[0].default)

        // The rank's language disagrees: the first unused stream in the option's language.
        let reordered = NativeTracks.match(streams: Self.source, options: [Self.option("fr"), Self.option("en"), Self.option("en")], kind: .audio)
        #expect(reordered.map(\.streamIndex) == [2, 1, 3])

        // One stream has no option (AVPlayer cannot play it): the language finds the next one.
        let missing = NativeTracks.match(streams: Self.source, options: [Self.option("en"), Self.option("en")], kind: .audio)
        #expect(missing.map(\.streamIndex) == [1, 3])

        // An option without a language keeps its rank; one with no stream left stays unmatched.
        let unknown = NativeTracks.match(streams: Self.source, options: [Self.option(nil), Self.option("und"), Self.option("de")], kind: .audio)
        #expect(unknown.map(\.streamIndex) == [1, 2, nil])
        #expect(unknown[2].language == "de")

        // Subtitles: external files are never options of the asset.
        let subs = NativeTracks.match(streams: Self.source, options: [Self.option("en"), Self.option("fr", forced: true)], kind: .sub)
        #expect(subs.map(\.streamIndex) == [5, 6])
        #expect(subs[1].forced)
        #expect(subs.allSatisfy { $0.externalURL == nil })

        // No server streams (an unknown source): tracks without stream indexes.
        let bare = NativeTracks.match(streams: MediaSource(id: "x"), options: [Self.option("en", title: "Main")], kind: .audio)
        #expect(bare.map(\.streamIndex) == [nil])
        #expect(bare.first?.title == "Main")
    }
}
