import Foundation
import Observation
import OSLog
import FlickCore
import FlickPlayer

/// System Picture in Picture for the player (task 17): the engine's own
/// source when it has one; else the title is relaunched on the system
/// player at the same position (`PlayerSession.switchPurpose`, D4), then
/// PiP starts on its layer; else it is unavailable for this file (D15).
///
/// While an engine with a source plays, a system controller stays bound to
/// it, so iOS can start Picture in Picture by itself when the app goes to
/// the background (`canStartPictureInPictureAutomaticallyFromInline`). A new
/// engine (the next episode, a fallback) is followed.
///
/// Only the player that owns the session follows it (D8): a player another
/// window displaced is `close`d (no controller on the other title's layer,
/// nothing possible), and `follow`s again when it plays once more.
@MainActor @Observable
final class PiPController {
    /// The system's Picture in Picture is showing the picture.
    private(set) var isActive = false
    /// A `start` is under way (a relaunch, the wait for the system): another
    /// one is ignored, and the button waits.
    private(set) var isStarting = false
    /// This player follows the session (see `close` / `follow`).
    private(set) var following = false
    /// The PiP window asked to go back to the app.
    @ObservationIgnored var onRestore: @MainActor () -> Void = {}
    /// `isActive` changed.
    @ObservationIgnored var onActiveChange: @MainActor (Bool) -> Void = { _ in }
    /// The system gave up after `start` returned (AVKit's `failed`).
    @ObservationIgnored var onFailure: @MainActor (FlickError) -> Void = { _ in }

    @ObservationIgnored let session: PlayerSession
    /// The device does Picture in Picture at all (the iPhone simulator
    /// says no): without it the player shows no Picture in Picture button.
    @ObservationIgnored let supported: Bool
    @ObservationIgnored private let makeSystem: @MainActor (PictureInPictureSource) -> (any SystemPictureInPicture)?
    @ObservationIgnored private var system: (any SystemPictureInPicture)?
    @ObservationIgnored private var bound: AnyObject?
    @ObservationIgnored private var watch: Task<Void, Never>?
    /// `start` waits for the system to say it is possible.
    @ObservationIgnored private var waiting: [CheckedContinuation<Readiness, Never>] = []
    @ObservationIgnored private let log = Logger(subsystem: "com.seoloon.flick", category: "pip")

    /// How long `start` waits for a relaunched title's layer to be ready.
    static let readyWithin = Duration.seconds(10)

    /// `supported`: the device does Picture in Picture at all.
    /// `makeSystem`: the system controller over a content source (a fake in
    /// tests); `nil` when the system gives none.
    init(
        session: PlayerSession,
        supported: Bool = SystemPictureInPictureController.isSupported,
        makeSystem: @escaping @MainActor (PictureInPictureSource) -> (any SystemPictureInPicture)? = { SystemPictureInPictureController($0) }
    ) {
        self.session = session
        self.supported = supported
        self.makeSystem = makeSystem
        follow()
    }

    /// How PiP would happen now (`PlayerSession.pictureInPictureRoute`);
    /// `.unavailable` for a player that does not follow the session.
    var route: PictureInPictureRoute {
        supported && following ? session.pictureInPictureRoute : .unavailable
    }

    /// The Picture in Picture button can start it.
    var isPossible: Bool { route != .unavailable }

    /// The button's label: its name, or why it is disabled (D15).
    var buttonLabel: String {
        isPossible ? L("Picture in Picture") : L("Picture in Picture is not available for this file")
    }

    /// Starts system Picture in Picture by the route of `route`. One at a
    /// time: a call while one is under way returns at once. Throws
    /// FLK-PLR-008 with why: not for this file, not on this device, the
    /// title left the system player (a relaunch that stayed on mpv, a
    /// fallback during the wait), or the system never allowed it in
    /// `readyWithin`.
    func start() async throws(FlickError) {
        guard !isStarting else { return }
        guard supported else { throw Self.noDevice }
        isStarting = true
        defer { isStarting = false }
        switch route {
        case .unavailable:
            throw Self.unavailable
        case .engine:
            break
        case .nativeRelaunch:
            log.info("relaunching on the system player for Picture in Picture")
            try await session.switchPurpose(.pictureInPicture)
        }
        guard let source = session.engine?.pictureInPicture else {
            log.error("the title is not on the system player")
            throw Self.leftSystemPlayer
        }
        guard let system = bind(source) else {
            log.error("no system Picture in Picture controller")
            throw Self.noDevice
        }
        switch await possible(system) {
        case .ready:
            system.start()
        case .lost:
            log.error("the engine changed while waiting for Picture in Picture")
            throw Self.leftSystemPlayer
        case .timedOut:
            log.error("Picture in Picture never became possible")
            throw Self.notReady
        }
    }

    /// Stops system Picture in Picture; the picture comes back to the player.
    func stop() {
        guard isActive else { return }
        system?.stop()
    }

    /// The player is gone, or another window took the session (D8):
    /// Picture in Picture stops and nothing is followed.
    func close() {
        following = false
        watch?.cancel()
        watch = nil
        system?.stop()
        unbind()
    }

    static var unavailable: FlickError {
        .unsupported(FlickCode.plrPiPUnavailable.tag(L("Picture in Picture is not available for this file.")))
    }

    static var noDevice: FlickError {
        .unsupported(FlickCode.plrPiPUnavailable.tag(L("Picture in Picture is not available on this device.")))
    }

    static var leftSystemPlayer: FlickError {
        .unsupported(FlickCode.plrPiPUnavailable.tag(L("The title is no longer on the system player, so Picture in Picture cannot start.")))
    }

    static var notReady: FlickError {
        .unsupported(FlickCode.plrPiPUnavailable.tag(L("Picture in Picture did not become possible in time. Try again.")))
    }

    static func failed(_ reason: String) -> FlickError {
        .unsupported(FlickCode.plrPiPUnavailable.tag(L("Picture in Picture could not start (\(reason)).")))
    }

    // MARK: Following the engine

    /// Binds a system controller to each engine that has a source, as it
    /// comes. Once until `close`; again after it.
    func follow() {
        guard supported, watch == nil else { return }
        following = true
        let session = self.session
        watch = Task { [weak self] in
            for await _ in Observations({ @MainActor in session.engine.map(ObjectIdentifier.init) }) {
                guard let self else { return }
                if let source = session.engine?.pictureInPicture { self.bind(source) } else { self.unbind() }
            }
        }
    }

    @discardableResult
    private func bind(_ source: PictureInPictureSource) -> (any SystemPictureInPicture)? {
        if let system, bound === source.contentSource { return system }
        unbind()
        guard let made = makeSystem(source) else { return nil }
        made.onEvent = { [weak self, weak made] event in
            guard let self, let made, made === self.system else { return }
            self.handle(event)
        }
        system = made
        bound = source.contentSource
        return made
    }

    private func unbind() {
        system?.onEvent = nil
        system = nil
        bound = nil
        setActive(false)
        resume(.lost)
    }

    private func handle(_ event: PictureInPictureEvent) {
        switch event {
        case .possible(let on):
            if on { resume(.ready) }
        case .started:
            setActive(true)
        case .stopped:
            setActive(false)
        case .failed(let message):
            log.error("Picture in Picture did not start: \(message, privacy: .public)")
            setActive(false)
            onFailure(Self.failed(message))
        case .restore:
            onRestore()
        }
    }

    private func setActive(_ on: Bool) {
        guard isActive != on else { return }
        isActive = on
        onActiveChange(on)
    }

    // MARK: Waiting until it is possible

    private enum Readiness { case ready, lost, timedOut }

    /// The system allows it now, or within `readyWithin` (a relaunched
    /// title's layer must be ready and on screen first); `.lost` when the
    /// controller went (the engine changed) meanwhile.
    private func possible(_ system: any SystemPictureInPicture) async -> Readiness {
        if system.isPossible { return .ready }
        let timeout = Task { [weak self] in
            // Cancelled once the wait is over: then it does nothing.
            guard (try? await Task.sleep(for: Self.readyWithin)) != nil else { return }
            self?.resume(.timedOut)
        }
        defer { timeout.cancel() }
        let outcome = await withCheckedContinuation { waiting.append($0) }
        return outcome == .ready && system !== self.system ? .lost : outcome
    }

    private func resume(_ outcome: Readiness) {
        let all = waiting
        waiting = []
        for continuation in all { continuation.resume(returning: outcome) }
    }
}
