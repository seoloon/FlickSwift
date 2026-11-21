import Testing
import Foundation
import CoreGraphics
import MediaPlayer
@testable import FlickUI

// The real `MPNowPlayingInfoCenter` (`SystemNowPlaying`), not the fake of
// `NowPlayingTests`: MediaPlayer asks the artwork for its picture on its own
// queue (`_onQueue_pushNowPlayingInfoAndRetry:` → `jpegDataWithSize:`), never
// the main thread. A request handler isolated to the main actor traps there
// (Swift 6's runtime isolation check, TestFlight 1.0 (1): a crash on play).
// Each case runs in its own process (an exit test): the trap ends the process,
// not the suite.

@Suite struct SystemNowPlayingTests {
    /// A small opaque picture, as `NowPlaying.artwork` decodes one.
    static func picture() -> CGImage? {
        let context = CGContext(
            data: nil, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
        context?.setFillColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
        context?.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
        return context?.makeImage()
    }

    /// MediaPlayer's objects cross to its queue as MediaPlayer itself sends them.
    struct Unchecked<Value>: @unchecked Sendable { let value: Value }

    /// What MediaPlayer does on its queue: the picture of `artwork`, asked on
    /// a thread that is not the main one.
    static func served(_ artwork: Unchecked<MPMediaItemArtwork>) async -> Bool {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                precondition(!Thread.isMainThread)
                done.resume(returning: artwork.value.image(at: CGSize(width: 32, height: 18)) != nil)
            }
        }
    }

    @Test func artworkIsServedOffTheMainThread() async {
        await #expect(processExitsWith: .success) {
            let artwork: Unchecked<MPMediaItemArtwork>? = await MainActor.run {
                guard let image = SystemNowPlayingTests.picture() else { return nil }
                SystemNowPlaying().setInfo(NowPlayingInfo(title: "Title", subtitle: "2024", durationMs: 60_000, elapsedMs: 0, rate: 1, artwork: image))
                let shown = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] as? MPMediaItemArtwork
                return shown.map(Unchecked.init)
            }
            guard let artwork else { exit(EXIT_FAILURE) }
            let served = await SystemNowPlayingTests.served(artwork)
            // MediaPlayer's own push of the info, on its queue, as well.
            try? await Task.sleep(for: .seconds(1))
            exit(served ? EXIT_SUCCESS : EXIT_FAILURE)
        }
    }

    @Test func artworkFactoryServesItsPictureFromAnyThread() async {
        await #expect(processExitsWith: .success) {
            guard let image = SystemNowPlayingTests.picture() else { exit(EXIT_FAILURE) }
            // Built off the main actor, as MediaPlayer may hold it.
            let artwork = await Task.detached { Unchecked(value: SystemNowPlaying.artworkItem(image)) }.value
            let served = await SystemNowPlayingTests.served(artwork)
            exit(served && artwork.value.bounds.size == CGSize(width: 64, height: 36) ? EXIT_SUCCESS : EXIT_FAILURE)
        }
    }

    /// The commands a test handler was given, on the main actor.
    @MainActor enum Received {
        static var commands: [RemoteCommand] = []
    }

    // MediaPlayer is not documented to call command targets on the main
    // queue: one that comes from elsewhere still reaches the player, on the
    // main actor, instead of trapping.
    @Test func aRemoteCommandOffTheMainThreadReachesThePlayerOnMain() async {
        await #expect(processExitsWith: .success) {
            let status = await withCheckedContinuation { done in
                DispatchQueue.global().async {
                    precondition(!Thread.isMainThread)
                    done.resume(returning: SystemNowPlaying.answer(.togglePlayPause) { command in
                        Received.commands.append(command)
                        return .success
                    })
                }
            }
            for _ in 0..<100 where await MainActor.run(body: { Received.commands.isEmpty }) {
                try? await Task.sleep(for: .milliseconds(10))
            }
            let received = await MainActor.run { Received.commands }
            exit(status == .success && received == [.togglePlayPause] ? EXIT_SUCCESS : EXIT_FAILURE)
        }
    }

    @Test func aRemoteCommandOnTheMainThreadAnswersWithThePlayersStatus() async {
        await #expect(processExitsWith: .success) {
            let status = await MainActor.run {
                SystemNowPlaying.answer(.play) { command in
                    Received.commands.append(command)
                    return .noActionableNowPlayingItem
                }
            }
            let received = await MainActor.run { Received.commands }
            exit(status == .noActionableNowPlayingItem && received == [.play] ? EXIT_SUCCESS : EXIT_FAILURE)
        }
    }
}
