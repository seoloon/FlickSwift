import SwiftUI

/// The launch animation over the whole window, above everything (the
/// profile picker included), while the app starts and loads underneath: at
/// start-up, and when entering Flick Frame. It always plays to the end, then
/// fades out; input during it never reaches the app below. Port of the
/// desktop's `LaunchIntro.tsx`. Remove it in `onDone`.
///
/// Skipped (`onDone` at once) when *Animations* is 0, when the system asks
/// to reduce motion, and in debug builds with `-FlickNoIntro` or any
/// `-FlickDemo…` launch (screenshots, UI tests).
struct LaunchIntro: View {
    /// Called once the intro has played and faded, or right away when it is skipped.
    var onDone: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// When the animation started; `nil` while held (only the page colour covers).
    @State private var start: Date?
    @State private var leaving = false

    /// The hand-off to the app: the last frame is the page colour, this reveals what is behind.
    private static let fade = Animation.timingCurve(0.4, 0, 0.2, 1, duration: 0.3)

    var body: some View {
        if Self.skips(intensity: intensity, reduceMotion: reduceMotion) {
            Color.clear
                .allowsHitTesting(false)
                .onAppear { onDone() }
        } else {
            cover
        }
    }

    private var cover: some View {
        Theme.background
            .overlay {
                if let start, !app.intro.brief { FlickIntroView(start: start) }
            }
            .ignoresSafeArea()
            // Not skippable: every tap and click lands here, not on the app below.
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "Flick"))
            .accessibilityAddTraits(.isModal)
            .modifier(SwallowsRemote())
            .opacity(leaving ? 0 : 1)
            // Held while the window goes fullscreen: the clock starts on release.
            .onChange(of: app.intro.held, initial: true) { _, held in
                if !held, start == nil { start = .now }
            }
            .task(id: start) {
                guard start != nil else { return }
                if !app.intro.brief {
                    do { try await Task.sleep(for: .seconds(Double(IntroTimeline.frames) / IntroTimeline.fps)) } catch { return }
                }
                withAnimation(Self.fade) { leaving = true } completion: { onDone() }
            }
    }

    /// It hands over at once, without covering anything.
    static func skips(intensity: Double, reduceMotion: Bool) -> Bool {
        intensity <= 0 || reduceMotion || skippedByLaunch
    }

    private static var skippedByLaunch: Bool {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-FlickNoIntro") || args.contains(where: { $0.hasPrefix("-FlickDemo") })
        #else
        return false
        #endif
    }
}

/// tvOS: the intro takes the remote's focus and swallows Menu and Play/Pause
/// (Menu would otherwise leave the app). Elsewhere, nothing.
private struct SwallowsRemote: ViewModifier {
    #if os(tvOS)
    @FocusState private var focused: Bool
    #endif

    func body(content: Content) -> some View {
        #if os(tvOS)
        content
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .defaultFocus($focused, true)
            .onAppear { Task { @MainActor in focused = true } }
            .onExitCommand {}
            .onPlayPauseCommand {}
        #else
        content
        #endif
    }
}
