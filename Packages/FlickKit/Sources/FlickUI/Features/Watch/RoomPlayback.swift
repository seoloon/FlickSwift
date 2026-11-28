import Foundation
import OSLog
import FlickCore
import FlickCatalog
import FlickPlayer
import FlickServer

/// The room client's `PlaybackController` on the app's one `PlayerSession`
/// (D8): there is no second player. Port of `AppController` in
/// `DESK/app/src/flicksync.rs`.
///
/// What the room asks goes straight to the session, never through
/// `PlayerModel` (whose controls `WatchHub.intercept` turns into room
/// commands): a remote change is applied, never sent back.
@MainActor
final class RoomPlayback: PlaybackController {
    /// The title the room watches, once resolved on the person's servers.
    private(set) var current: ItemRef?
    /// The host started this title itself (and announced it to the room).
    var hostStarted: ItemRef?
    /// Asks a window to open the player on a title (`nil`: the ask is over).
    var onOpenRequest: @MainActor (ItemRef?) -> Void = { _ in }

    /// How long a joining player waits for a window to open the player.
    static let openTimeout: Duration = .seconds(20)

    /// The app owns the hub, which owns this; a room task may outlive it (tests).
    private weak var app: AppModel?
    private let clock: any Clock<Duration>
    /// A player screen the room is waiting for: its `play` call answers the load.
    private var gate: (id: Int, item: ItemRef, done: CheckedContinuation<LoadResult, Never>)?
    private var gates = 0
    /// The gate whose player is starting: the outcome of its play answers it (`playDone`).
    private var starting: (item: ItemRef, done: CheckedContinuation<LoadResult, Never>)?
    private static let log = Logger(subsystem: "com.seoloon.flick", category: "flicksync")

    init(app: AppModel, clock: any Clock<Duration>) {
        self.app = app
        self.clock = clock
    }

    private var session: PlayerSession? { app?.player }

    /// The room is left: nothing is waited for any more.
    func reset() {
        current = nil
        hostStarted = nil
        open(nil, answer: .failed("left the room"))
        playDone(starting?.item, failure: "left the room")
    }

    /// The play call of the title the room is waiting for: its outcome
    /// answers the load (`playDone`).
    func takeGate(_ item: ItemRef) -> Bool {
        guard let taken = gate, taken.item == item else { return false }
        playDone(starting?.item, failure: "cancelled")
        gate = nil
        starting = (taken.item, taken.done)
        onOpenRequest(nil)
        return true
    }

    /// The play of a taken gate's title is over: loaded, or why not.
    func playDone(_ item: ItemRef?, failure: String?) {
        guard let item, let taken = starting, taken.item == item else { return }
        starting = nil
        taken.done.resume(returning: failure.map { LoadResult.failed($0) } ?? .loaded)
    }

    // MARK: PlaybackController

    /// Ready only on the room's title, playing, paused or buffering.
    func local() -> LocalPlayback {
        guard let session, let current, session.nowPlaying.item == current, [.playing, .paused, .buffering].contains(session.nowPlaying.phase),
              let t = session.liveTiming() else {
            return LocalPlayback(ready: false, position: 0, paused: true, buffering: false, rate: 1)
        }
        var position = t.positionSecs
        // The engine's last observed position, aged while it advances (`LiveTiming.capturedAt`).
        if let at = t.capturedAt, !t.paused, !t.buffering {
            let now = DispatchTime.now().uptimeNanoseconds
            if now > at { position += Double(now - at) / 1e9 * t.speed }
        }
        return LocalPlayback(ready: true, position: position, paused: t.paused, buffering: t.buffering || session.nowPlaying.phase == .buffering, rate: t.speed)
    }

    func play() { command(.setPause(false)) }
    func pause() { command(.setPause(true)) }
    func seek(_ secs: Double) { command(.seekAbsolute(ms: Int((max(secs, 0) * 1000).rounded()))) }
    func setRate(_ rate: Double) { command(.setSpeed(rate)) }

    /// Resolves the title; done at once when it already plays or the host
    /// started it, else a window is asked to open the player and its `play`
    /// call answers (`openTimeout`).
    func load(_ media: MediaRef) async -> LoadResult {
        // Nothing of the app is held across the lookup: it is read again after.
        guard let catalog = app?.catalog, let servers = app?.servers else { return .failed("app gone") }
        guard let item = await MediaResolver.resolve(media, servers: servers, item: { (try? await catalog.item($0)) != nil }) else {
            return .unavailable
        }
        guard let session else { return .failed("app gone") }
        let (playing, phase) = session.nowPlaying
        current = item
        if (playing == item && ![.idle, .ended, .error].contains(phase)) || hostStarted == item { return .loaded }
        gates += 1
        let id = gates
        let timeout = Task { [weak self, clock] in
            do { try await clock.sleep(for: Self.openTimeout) } catch { return }
            guard let self, self.gate?.id == id else { return }
            self.open(nil, answer: .failed("the player did not open"))
        }
        defer { timeout.cancel() }
        return await withCheckedContinuation { done in
            open((id: id, item: item, done: done), answer: .failed("cancelled"))
        }
    }

    /// Stops only the room's title.
    func unload() {
        let was = current
        current = nil
        if let was, let session, session.nowPlaying.item == was { session.stop() }
    }

    // MARK: -

    /// Answers the gate waiting (if any) and puts `next` in its place.
    private func open(_ next: (id: Int, item: ItemRef, done: CheckedContinuation<LoadResult, Never>)?, answer: LoadResult) {
        let previous = gate
        gate = next
        previous?.done.resume(returning: answer)
        onOpenRequest(next?.item)
    }

    private func command(_ c: PlayerCommand) {
        do throws(FlickError) {
            try session?.command(c)
        } catch {
            Self.log.debug("the player refused a sync action: \(error.message, privacy: .public)")
        }
    }
}
