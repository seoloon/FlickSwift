import SwiftUI

/// A glass text field with a label above it. Focused: lighter fill and a white ring.
struct FlickTextField: View {
    enum Kind: Sendable { case text, password, url, search }

    var label: String
    @Binding var text: String
    var kind: Kind
    var prompt: String?
    var large: Bool
    /// Takes the focus when it appears (the desktop's `autoFocus`).
    var autofocus: Bool
    var onSubmit: (() -> Void)?

    @FocusState private var focused: Bool
    @Environment(\.metrics) private var metrics
    @Environment(\.spatialFocus) private var spatialFocus

    init(_ label: String, text: Binding<String>, kind: Kind = .text, prompt: String? = nil,
         large: Bool = false, autofocus: Bool = false, onSubmit: (() -> Void)? = nil) {
        self.label = label
        _text = text
        self.kind = kind
        self.prompt = prompt
        self.large = large
        self.autofocus = autofocus
        self.onSubmit = onSubmit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !large {
                Text(label)
                    .font(.flick(size: 13, weight: .medium))
                    .foregroundStyle(Theme.mutedForeground)
                    .padding(.horizontal, 4)
            }
            field
                #if os(tvOS)
                // The system's field: its own focus platter is the focus. A frame of ours around it drew a second bubble.
                .font(.flick(size: large ? 24 : 15, weight: large ? .medium : .regular))
                // Dark on the focused (light) platter: the dialog's white otherwise reaches the text.
                .foregroundStyle(focused ? Color.black : Color.white)
                #else
                .textFieldStyle(.plain)
                // No system focus ring inside the field's own white border.
                .focusEffectDisabled()
                #endif
                .focused($focused)
                // The menus' Playback keys stay off while typing (`Shortcuts.playbackEnabled`).
                .focusedValue(\.textEditing, focused)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(kind == .url ? .URL : .default)
                #endif
                #if !os(tvOS)
                .font(.flick(size: large ? 24 : 15, weight: large ? .medium : .regular))
                .foregroundStyle(.white)
                .tint(.white)
                .padding(.horizontal, (large ? 24 : 16).ui)
                .frame(height: (large ? 64 : 48).ui)
                .background {
                    let shape = RoundedRectangle(cornerRadius: metrics.radius2XL, style: .continuous)
                    ZStack {
                        Color.clear.flickGlass(in: shape)
                        shape.fill(.white.opacity(focused ? 0.14 : 0))
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: metrics.radius2XL, style: .continuous)
                        .strokeBorder(.white, lineWidth: 3.ui)
                        .opacity(focused ? 1 : 0)
                }
                .flickAnimation(.easeOut(duration: 0.2), value: focused)
                #endif
                .accessibilityLabel(label)
        }
        .task {
            if autofocus { focused = true }
        }
        // The keys are the field's while it has the focus (`isTextInput` in `input.ts`). Set
        // a beat later when gained: the field losing it in the same update must not clear it.
        .onChange(of: focused) { _, now in
            if now { Task { if focused { spatialFocus?.typing = true } } } else { spatialFocus?.typing = false }
        }
        // Unconditionally: SwiftUI may reset `focused` first (a dialog closing on submit).
        .onDisappear { spatialFocus?.typing = false }
        // A controller moved the spatial focus away (up / down): the field lets go, as on the desktop.
        .onChange(of: spatialFocus?.current) { if focused { focused = false } }
    }

    @ViewBuilder private var field: some View {
        #if os(tvOS)
        // Grey on both the dark field and the light focused platter.
        let p = Text(prompt ?? "").foregroundStyle(focused ? Color.black.opacity(0.45) : Color.white.opacity(0.45))
        #else
        let p = Text(prompt ?? "").foregroundStyle(.white.opacity(0.35))
        #endif
        if kind == .password {
            SecureField(label, text: $text, prompt: p).onSubmit { onSubmit?() }
        } else {
            TextField(label, text: $text, prompt: p).onSubmit { onSubmit?() }
        }
    }
}

#Preview {
    @Previewable @State var name = ""
    @Previewable @State var pass = "secret"
    VStack(spacing: 20) {
        FlickTextField("Server name", text: $name, prompt: "Living room")
        FlickTextField("Password", text: $pass, kind: .password)
        FlickTextField("Search", text: $name, kind: .search, prompt: "Search", large: true)
    }
    .frame(maxWidth: 420)
    .padding(40)
    .background(LinearGradient(colors: [.purple, .black], startPoint: .top, endPoint: .bottom))
}
