import AVFoundation
import Foundation
import FlickCore

// The system's AirPlay route behind `AirPlayRouteSource` (task 18).
//
// - iOS / iPadOS: the audio session's route (`routeChangeNotification`), an
//   output of type `.airPlay` named by its `portName`. Whether the receiver
//   takes the video is the engine's AVPlayer `isExternalPlaybackActive`.
// - macOS: AirPlay is chosen per player (`AVRoutePickerView.player`). The
//   app has one AVPlayer the picker routes (`AirPlayHost.player`), which
//   every system-player engine plays on (D8: one session per app), so the
//   route chosen stays through a relaunch. Its `isExternalPlaybackActive`
//   is the route; the system gives no public name for the receiver.
// - tvOS: the Apple TV is a receiver; it sends no video anywhere (D16).

#if os(macOS)
/// macOS: the app's one AVPlayer that AirPlay routes (see above).
@MainActor
public enum AirPlayHost {
    public static let player: AVPlayer = {
        let player = AVPlayer()
        player.allowsExternalPlayback = true
        return player
    }()
}
#endif

/// The system's AirPlay route for this platform.
@MainActor
public final class SystemAirPlayRoutes: AirPlayRouteSource {
    public private(set) var route: AirPlayRoute?
    public private(set) var videoOnReceiver = false
    public var onChange: (@MainActor () -> Void)?

    private var observations: [NSKeyValueObservation] = []
    private var engineObservation: NSKeyValueObservation?
    private var notification: NSObjectProtocol?
    private var watched: AVPlayer?

    public init() {
        #if os(iOS)
        notification = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        #elseif os(macOS)
        observations = [
            AirPlayHost.player.observe(\.isExternalPlaybackActive) { @Sendable [weak self] _, _ in
                Self.onMain { self?.refresh() }
            },
        ]
        #endif
        refresh(notify: false)
    }

    isolated deinit {
        if let notification { NotificationCenter.default.removeObserver(notification) }
        for observation in observations { observation.invalidate() }
        engineObservation?.invalidate()
    }

    public func watch(_ engine: (any PlayerEngine)?) {
        let player = (engine as? AVPlayerEngine)?.player
        guard player !== watched else { return }
        watched = player
        engineObservation?.invalidate()
        engineObservation = player?.observe(\.isExternalPlaybackActive) { @Sendable [weak self] _, _ in
            Self.onMain { self?.refresh() }
        }
        refresh()
    }

    private func refresh(notify: Bool = true) {
        let (route, video) = Self.read(watched)
        guard route != self.route || video != videoOnReceiver else { return }
        self.route = route
        videoOnReceiver = video
        if notify { onChange?() }
    }

    private static func read(_ player: AVPlayer?) -> (AirPlayRoute?, Bool) {
        #if os(iOS)
        let output = AVAudioSession.sharedInstance().currentRoute.outputs.first { $0.portType == .airPlay }
        return (output.map { AirPlayRoute(name: $0.portName) }, output != nil && player?.isExternalPlaybackActive == true)
        #elseif os(macOS)
        let active = AirPlayHost.player.isExternalPlaybackActive
        return (active ? AirPlayRoute(name: nil) : nil, active && player === AirPlayHost.player)
        #else
        return (nil, false)
        #endif
    }

    /// KVO may call from any thread; the state lives on the main actor.
    nonisolated static func onMain(_ body: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(body)
        } else {
            Task { @MainActor in body() }
        }
    }
}
