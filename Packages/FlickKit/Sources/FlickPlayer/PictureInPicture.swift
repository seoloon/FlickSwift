import AVKit
import FlickCore
import FlickPlayback

// System Picture in Picture (task 17), the engine side. The desktop has no
// system PiP: it shrinks its window (`window_pip`, the macOS mini player
// here). On Apple platforms the system's Picture in Picture takes the
// picture of an `AVPlayerLayer`; mpv cannot give one (`MPVAbilities`), so
// a title mpv plays is relaunched on the system player when the file is
// eligible (D4, `engine-native-pip`), and Picture in Picture is otherwise
// unavailable for it (D15), never obtained by asking the server to transcode.

/// How Picture in Picture can happen for the title playing now.
public enum PictureInPictureRoute: Hashable, Sendable {
    /// The engine playing gives a content source: PiP starts on it.
    case engine
    /// The title is relaunched on the system player at the same position
    /// (`switchPurpose(.pictureInPicture)`), then PiP starts on its layer.
    case nativeRelaunch
    /// Nothing plays, or the file stays on mpv (not eligible to the system
    /// player, *Always mpv*, a failure of the system player on this title).
    case unavailable
}

/// What the Picture in Picture route depends on: the start (`generation`:
/// a new `Current` comes with a new one), the engine and whether it gives a
/// content source, and the tracks a relaunch would keep. Not the position.
struct PictureInPictureKey: Equatable {
    var generation: Int
    var playing: Bool
    var engineToken: Int
    var engineSource: Bool
    var audio: TrackRequest?
    var subtitle: TrackRequest?
}

extension PlayerSession {
    /// Works `pictureInPictureRoute` out again when what it depends on
    /// changed (`PictureInPictureKey`): the decision of the title replayed
    /// for `.pictureInPicture`, on the tracks playing, as `switchPurpose`
    /// would make it. Called on every change of the engine and the current
    /// title, and of the snapshot's tracks, phase, title or decision (never
    /// on a position tick, `PlayerSession.snapshot`).
    func refreshPictureInPictureRoute() {
        let resume = current == nil ? nil : resumeRequest()
        let key = PictureInPictureKey(
            generation: generation,
            playing: current != nil,
            engineToken: engineToken,
            engineSource: engine?.pictureInPicture != nil,
            audio: resume?.audio,
            subtitle: resume?.subtitle
        )
        guard key != pictureInPictureKey else { return }
        pictureInPictureKey = key
        let route = decidePictureInPictureRoute(resume)
        if route != pictureInPictureRoute { pictureInPictureRoute = route }
    }

    private func decidePictureInPictureRoute(_ resume: PlayRequest?) -> PictureInPictureRoute {
        guard let engine, let s = current else { return .unavailable }
        if engine.pictureInPicture != nil { return .engine }
        var input = s.input
        input.engine.purpose = .pictureInPicture
        if let resume {
            input.audio = resume.audio
            input.subtitle = resume.subtitle
        }
        pictureInPictureDecisions += 1
        guard let decision = try? DecisionEngine.decide(input), decision.engine == .native else { return .unavailable }
        return .nativeRelaunch
    }
}

// MARK: - The system's controller

/// What the system controller reports.
public enum PictureInPictureEvent: Sendable {
    /// `isPictureInPicturePossible` changed (the layer is ready and on screen, or not).
    case possible(Bool)
    case started
    case stopped
    /// The system could not start it.
    case failed(String)
    /// The user asked, from the PiP window, to go back to the app.
    case restore
}

/// The system's Picture in Picture for one content source
/// (`AVPictureInPictureController`; a fake in tests).
@MainActor
public protocol SystemPictureInPicture: AnyObject {
    var isPossible: Bool { get }
    var isActive: Bool { get }
    var onEvent: (@MainActor (PictureInPictureEvent) -> Void)? { get set }
    func start()
    func stop()
}

/// `AVPictureInPictureController` over an engine's content source. On iOS
/// it starts by itself when the app goes to the background while the
/// picture plays inline (`canStartPictureInPictureAutomaticallyFromInline`).
@MainActor
public final class SystemPictureInPictureController: NSObject, SystemPictureInPicture {
    /// The device can do Picture in Picture at all.
    public static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    public var onEvent: (@MainActor (PictureInPictureEvent) -> Void)?
    private let controller: AVPictureInPictureController
    private var possible: NSKeyValueObservation?

    /// `nil` where the device has no Picture in Picture: AVKit then gives
    /// back no controller at all, although the API says it never does
    /// (seen on the iPhone simulator, where `observe` then traps).
    public init?(_ source: PictureInPictureSource) {
        // The real protection: no controller is asked for without support.
        guard Self.isSupported else { return nil }
        // A second line only: the initializer is declared nonnull, so an
        // optimised (-O) build may drop this nil check.
        let made: AVPictureInPictureController? = AVPictureInPictureController(contentSource: source.contentSource)
        guard let made else { return nil }
        controller = made
        super.init()
        controller.delegate = self
        #if os(iOS)
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        #endif
        possible = controller.observe(\.isPictureInPicturePossible, options: [.new]) { [weak self] _, change in
            let value = change.newValue ?? false
            Self.onMain { self?.onEvent?(.possible(value)) }
        }
    }

    isolated deinit {
        possible?.invalidate()
    }

    public var isPossible: Bool { controller.isPictureInPicturePossible }
    public var isActive: Bool { controller.isPictureInPictureActive }

    public func start() {
        guard !controller.isPictureInPictureActive else { return }
        controller.startPictureInPicture()
    }

    public func stop() {
        guard controller.isPictureInPictureActive else { return }
        controller.stopPictureInPicture()
    }

    /// AVKit calls its delegate and KVO on the main thread; anything else
    /// is brought there.
    nonisolated static func onMain(_ body: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(body)
        } else {
            Task { @MainActor in body() }
        }
    }
}

extension SystemPictureInPictureController: AVPictureInPictureControllerDelegate {
    public nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        Self.onMain { [weak self] in self?.onEvent?(.started) }
    }

    public nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        Self.onMain { [weak self] in self?.onEvent?(.stopped) }
    }

    public nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error) {
        let message = error.localizedDescription
        Self.onMain { [weak self] in self?.onEvent?(.failed(message)) }
    }

    public nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        // The player screen never closed under Picture in Picture: it only
        // has to come forward, which the app does on `restore`.
        nonisolated(unsafe) let done = completionHandler
        Self.onMain { [weak self] in
            self?.onEvent?(.restore)
            done(true)
        }
    }
}
