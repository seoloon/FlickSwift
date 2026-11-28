import Observation

/// Plays the Flick intro over the app (`RootView` shows it): at start-up, and
/// on demand while the app changes underneath (entering Flick Frame). Port
/// of the desktop's `lib/intro.ts`.
@MainActor @Observable
final class IntroController {
    /// Bumped on each request; `RootView` shows one intro per value (the
    /// launch's is 0).
    private(set) var run = 0
    /// While held, the intro only covers the window (plain background) and waits.
    private(set) var held = false

    /// `held`: cover the window now, start the animation on `release()`.
    func play(held: Bool = false) {
        run += 1
        self.held = held
    }

    /// Holds the intro already showing, without a new run (Start in Flick
    /// Frame: the launch intro waits while the window goes full screen).
    func hold() {
        held = true
    }

    func release() {
        held = false
    }

    /// Returns once the intro has had a frame to cover the window (the
    /// desktop waits two animation frames).
    func covering() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(32))
    }
}
