import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Eight fading ticks that turn once a second (`Spinner` of the desktop).
struct Spinner: View {
    var label: String?
    @State private var turning = false
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.onScreen) private var onScreen

    init(label: String? = nil) { self.label = label }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                ForEach(0..<8, id: \.self) { i in
                    Capsule()
                        .fill(.white.opacity(0.25 + Double(i) / 8 * 0.75))
                        .frame(width: 2.2, height: 4)
                        .offset(y: -7.5)
                        .rotationEffect(.degrees(Double(i) * 45))
                }
            }
            .frame(width: 24, height: 24)
            .rotationEffect(.degrees(turning ? 360 : 0))
            // Turns only on a page that shows; stopped without animation, it starts afresh when shown again.
            .task(id: onScreen) {
                guard onScreen, intensity > 0, !reduceMotion else { return withTransaction(Transaction(animation: nil)) { turning = false } }
                withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { turning = true }
            }
            if let label { Text(label).font(.flick(size: 14)) }
        }
        .foregroundStyle(Theme.mutedForeground)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label ?? L("Loading"))
        .accessibilityAddTraits(.updatesFrequently)
    }
}

struct CenteredSpinner: View {
    var label: String?
    init(label: String? = nil) { self.label = label }
    var body: some View {
        Spinner(label: label).frame(maxWidth: .infinity, minHeight: 360)
    }
}

/// An inline message on glass; neutral tone, always saying what to do.
struct Notice<Content: View>: View {
    enum Tone: Sendable { case info, warn, error }

    var tone: Tone
    @ViewBuilder var content: Content
    @Environment(\.metrics) private var metrics

    init(tone: Tone = .info, @ViewBuilder content: () -> Content) {
        self.tone = tone
        self.content = content()
    }

    private var symbol: String {
        switch tone {
        case .info: "info.circle"
        case .warn: "exclamationmark.triangle"
        case .error: "exclamationmark.circle"
        }
    }

    private var toneColor: Color {
        switch tone {
        case .info: .white.opacity(0.85)
        case .warn: Theme.warning
        case .error: Theme.errorText
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.flick(size: 14, weight: .medium)).foregroundStyle(toneColor).padding(.top, 3)
            content.foregroundStyle(.white.opacity(0.85)).font(.flick(size: 14)).lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .flickGlass(in: RoundedRectangle(cornerRadius: metrics.radius2XL, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(tone == .error ? .isHeader : [])
    }
}

/// A screen with nothing to show: a title, what to do about it, and actions.
struct EmptyState<Icon: View, Message: View, Actions: View>: View {
    var title: String
    var icon: Icon
    var message: Message
    var actions: Actions
    @Environment(\.metrics) private var metrics
    @State private var shown = false
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String, @ViewBuilder icon: () -> Icon = { EmptyView() },
         @ViewBuilder message: () -> Message = { EmptyView() },
         @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.title = title
        self.icon = icon()
        self.message = message()
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            icon.padding(.bottom, 16)
            Text(title).font(.flick(size: 36, weight: .bold)).tracking(-0.8)
            message.font(.flick(size: 18)).lineSpacing(4).foregroundStyle(Theme.mutedForeground)
            HStack(spacing: 12) { actions }.padding(.top, 8)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: 576, alignment: .leading)
        .padding(.horizontal, metrics.gutter)
        .padding(.vertical, 96)
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : 16)
        .task { withAnimation(Motion.reduced(Motion.enter, intensity: intensity, reduceMotion: reduceMotion)) { shown = true } }
    }
}

/// A small tag: only what the metadata says.
struct Pill: View {
    enum Tone: Sendable { case plain, strong, warn }

    var text: String
    var tone: Tone

    init(_ text: String, tone: Tone = .plain) {
        self.text = text
        self.tone = tone
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8.ui, style: .continuous)
        Text(text)
            .font(.flick(size: 12, weight: .semibold)).tracking(0.3)
            .lineLimit(1)
            .padding(.horizontal, 8.ui)
            .frame(height: 24.ui)
            .foregroundStyle(foreground)
            .background(fill, in: shape)
            .overlay { if tone != .strong { shape.strokeBorder(stroke, lineWidth: 1) } }
            .fixedSize()
    }

    private var foreground: Color {
        switch tone {
        case .plain: .white.opacity(0.85)
        case .strong: .black
        case .warn: Theme.warning
        }
    }
    private var fill: Color {
        switch tone {
        case .plain: .white.opacity(0.12)
        case .strong: .white
        case .warn: Color(.sRGB, red: 1, green: 0.84, blue: 0.2).opacity(0.15)
        }
    }
    private var stroke: Color { tone == .warn ? Theme.warning.opacity(0.2) : .white.opacity(0.1) }
}

#Preview {
    VStack(alignment: .leading, spacing: 20) {
        Spinner(label: "Loading library")
        Notice { Text("The server did not answer. Check the address and try again.") }
        Notice(tone: .warn) { Text("Direct play is not possible on this device.") }
        Notice(tone: .error) { Text("Wrong password.") }
        HStack { Pill("4K"); Pill("Dolby Vision", tone: .strong); Pill("Offline", tone: .warn) }
        EmptyState("Nothing here yet",
                   icon: { FlickMark().frame(height: 48) },
                   message: { Text("Add a server to see your movies and shows.") },
                   actions: { FlickButton("Add a server", variant: .primary) {} })
    }
    .padding(40)
    .foregroundStyle(.white)
    .background(Theme.background)
}

/// The success tap of iPhone and iPad (Favourite, Watched, a download added); nothing elsewhere.
/// Imperative, not `sensoryFeedback`: a context menu's entry is gone before a trigger could change.
@MainActor enum Haptic {
    static func success() {
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }
}
