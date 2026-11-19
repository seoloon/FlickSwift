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
@MainActor @Observable
final class PiPController {
    /// The system's Picture in Picture is showing the picture.
    private(set) var isActive = false
    /// The PiP window asked to go back to the app.
    @ObservationIgnored var onRestore: @MainActor () -> Void = {}
    /// `isActive` changed.
    @ObservationIgnored var onActiveChange: @MainActor (Bool) -> Void = { _ in }

    @ObservationIgnored let session: PlayerSession
    /// The device does Picture in Picture at all (the iPhone simulator
    /// says no): without it the player shows no Picture in Picture button.
    @ObservationIgnored let supported: Bool
    @ObservationIgnored private let makeSystem: @MainActor (PictureInPictureSource) -> (any SystemPictureInPicture)?
    @ObservationIgnored private var system: (any SystemPictureInPicture)?
    @ObservationIgnored private var bound: AnyObject?
    @ObservationIgnored private var watch: Task<Void, Never>?
    /// `start` waits for the system to say it is possible.
    @ObservationIgnored private var waiting: [CheckedContinuation<Bool, Never>] = []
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

    /// How PiP would happen now (`PlayerSession.pictureInPictureRoute`).
    var route: PictureInPictureRoute {
        supported ? session.pictureInPictureRoute : .unavailable
    }

    /// The Picture in Picture button can start it.
    var isPossible: Bool { route != .unavailable }

    /// The button's label: its name, or why it is disabled (D15).
    var buttonLabel: String {
        isPossible ? L("Picture in Picture") : L("Picture in Picture is not available for this file")
    }

    /// Starts system Picture in Picture by the route of `route`. Throws
    /// FLK-PLR-008 when it is unavailable for the file, or when the system
    /// gave no controller or never allowed it (`readyWithin`).
    func start() async throws(FlickError) {
        guard supported else { throw Self.notStarted }
        switch route {
        case .unavailable:
            throw Self.unavailable
        case .engine:
            break
        case .nativeRelaunch:
            log.info("relaunching on the system player for Picture in Picture")
            try await session.switchPurpose(.pictureInPicture)
        }
        guard let source = session.engine?.pictureInPicture, let system = bind(source) else {
            log.error("no system Picture in Picture for this engine")
            throw Self.notStarted
        }
        guard await possible(system) else {
            log.error("Picture in Picture never became possible")
            throw Self.notStarted
        }
        system.start()
    }

    /// Stops system Picture in Picture; the picture comes back to the player.
    func stop() {
        guard isActive else { return }
        system?.stop()
    }

    /// The player is gone: Picture in Picture stops and nothing is followed.
    func close() {
        watch?.cancel()
        watch = nil
        system?.stop()
        unbind()
    }

    static var unavailable: FlickError {
        .unsupported(FlickCode.plrPiPUnavailable.tag("Picture in Picture is not available for this file."))
    }

    /// The file could go there, but the system did not take it.
    static var notStarted: FlickError {
        .unsupported(FlickCode.plrPiPUnavailable.tag("Picture in Picture could not start on this device."))
    }

    // MARK: Following the engine

    /// Binds a system controller to each engine that has a source, as it comes.
    private func follow() {
        guard supported else { return }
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
        resume(false)
    }

    private func handle(_ event: PictureInPictureEvent) {
        switch event {
        case .possible(let on):
            if on { resume(true) }
        case .started:
            setActive(true)
        case .stopped:
            setActive(false)
        case .failed(let message):
            log.error("Picture in Picture did not start: \(message, privacy: .public)")
            setActive(false)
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

    /// The system allows it now, or within `readyWithin` (a relaunched
    /// title's layer must be ready and on screen first).
    private func possible(_ system: any SystemPictureInPicture) async -> Bool {
        if system.isPossible { return true }
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: Self.readyWithin)
            self?.resume(false)
        }
        defer { timeout.cancel() }
        let ok = await withCheckedContinuation { waiting.append($0) }
        return ok && system === self.system
    }

    private func resume(_ ok: Bool) {
        let all = waiting
        waiting = []
        for continuation in all { continuation.resume(returning: ok) }
    }
}
