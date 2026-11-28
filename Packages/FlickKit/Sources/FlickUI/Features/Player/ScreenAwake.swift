import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// What keeps the screen on: the idle timer (iOS, iPadOS, tvOS) or a power
/// activity (macOS).
@MainActor protocol ScreenAwakeBackend: AnyObject {
    func set(awake: Bool)
}

/// The one owner of "do not dim, sleep or start the screensaver" while a
/// title plays (R-C4-6). Each player model holds it while it plays; the
/// screen is released only when the last holder lets go, so two windows or
/// a repeated state change never leave it on (or off) wrongly.
@MainActor final class ScreenAwake {
    static let shared = ScreenAwake(backend: SystemScreenAwake())

    private var backend: any ScreenAwakeBackend
    private var holders: Set<ObjectIdentifier> = []

    init(backend: any ScreenAwakeBackend) { self.backend = backend }

    /// Tests: the shared owner stops touching the real idle timer / power activity.
    static func silenceForTests() { shared.backend = InertBackend() }

    /// `holder` needs the screen awake (`true`) or not any more. Idempotent.
    func hold(_ holder: AnyObject, _ on: Bool) {
        let before = !holders.isEmpty
        if on { holders.insert(ObjectIdentifier(holder)) } else { holders.remove(ObjectIdentifier(holder)) }
        let after = !holders.isEmpty
        if after != before { backend.set(awake: after) }
    }
}

@MainActor private final class InertBackend: ScreenAwakeBackend {
    func set(awake: Bool) {}
}

@MainActor private final class SystemScreenAwake: ScreenAwakeBackend {
    #if os(macOS)
    private var activity: NSObjectProtocol?
    #endif

    func set(awake: Bool) {
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = awake
        #elseif os(macOS)
        if awake, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Playing video")
        } else if !awake, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        #endif
    }
}
