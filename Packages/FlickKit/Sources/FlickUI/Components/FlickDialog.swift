import SwiftUI

/// A dialog travelling up to the shell, which draws it above everything
/// (sidebar and tab bar included).
struct DialogPresentation: Equatable {
    var id: String
    var dismissible: Bool
    var view: AnyView
    var close: () -> Void
    /// Always redrawn: the content follows its presenter's state.
    static func == (_: DialogPresentation, _: DialogPresentation) -> Bool { false }
}

struct DialogPreferenceKey: PreferenceKey {
    static var defaultValue: DialogPresentation? { nil }
    static func reduce(value: inout DialogPresentation?, nextValue: () -> DialogPresentation?) {
        // The first dialog presented wins: dialogs that are closed write `nil` and never hide an open one.
        if value == nil { value = nextValue() }
    }
}

/// Modal on frosted glass (port of `TvDialog`). Back (Escape, Siri Remote
/// Menu, the router's `back()`) closes it unless it is not `dismissible`.
struct FlickDialog<Icon: View, Content: View>: View {
    var title: String
    var description: String?
    var dismissible: Bool
    var icon: Icon
    var content: Content
    var onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    icon
                    Text(title).font(.flick(size: 24, weight: .bold)).tracking(-0.5).accessibilityAddTraits(.isHeader)
                    if let description {
                        Text(description).font(.flick(size: 15)).lineSpacing(4).foregroundStyle(Theme.mutedForeground)
                    }
                }
                Spacer(minLength: 0)
                if dismissible {
                    // Centred on the corner's arc (32 pt radius, 22 pt button half): concentric with the card.
                    FlickButton(icon: "xmark", variant: .ghost, size: .icon, label: L("Close"), action: onClose)
                        .padding(.top, -22.ui)
                        .padding(.trailing, -22.ui)
                }
            }
            content
        }
        .foregroundStyle(.white)
        .padding(32.ui)
        .frame(maxWidth: 608.ui, alignment: .leading)
        .flickGlass(.strong, in: RoundedRectangle(cornerRadius: 32.ui, style: .continuous))
        .padding(16)
        .accessibilityAddTraits(.isModal)
    }
}

/// Whether a dialog is presented under a host (its content goes out of reach on tvOS).
struct DialogShownKey: PreferenceKey {
    static var defaultValue: Bool { false }
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct DialogModifier<Icon: View, DialogContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    var title: String
    var description: String?
    var dismissible: Bool
    var icon: () -> Icon
    var dialogContent: () -> DialogContent
    @Environment(Router.self) private var router: Router?
    @State private var id = UUID().uuidString

    func body(content: Content) -> some View {
        content
            // `transformPreference`, not `preference(key:value:)`: with several chained dialogs on one view the
            // latter dropped the updates of all but the outermost (checked at runtime), so an inner dialog never showed.
            .transformPreference(DialogPreferenceKey.self) { value in
                if isPresented { DialogPreferenceKey.reduce(value: &value, nextValue: { presentation }) }
            }
            .transformPreference(DialogShownKey.self) { shown in
                if isPresented { shown = true }
            }
            .onChange(of: isPresented, initial: true) { _, shown in
                if shown { router?.present(dialog: id, dismissible: dismissible) } else { router?.dismissDialog(id) }
            }
            .onChange(of: router?.dialog?.id) { _, now in
                if now != id, isPresented { isPresented = false }
            }
            .onDisappear { router?.dismissDialog(id) }
    }

    private var presentation: DialogPresentation {
        let close = { isPresented = false }
        return DialogPresentation(id: id, dismissible: dismissible, view: AnyView(
            FlickDialog(title: title, description: description, dismissible: dismissible, icon: icon(), content: dialogContent(),
                        onClose: close)
        ), close: close)
    }
}

/// tvOS: what lies under a dialog takes no focus. Elsewhere nothing changes
/// (the backdrop already catches the pointer).
private struct OutOfReachUnderDialog: ViewModifier {
    var covered: Bool

    func body(content: Content) -> some View {
        #if os(tvOS)
        content.disabled(covered)
        #else
        content
        #endif
    }
}

/// tvOS: Menu closes the dialog (or does nothing for one that cannot be
/// dismissed) instead of reaching the system, which would leave the app;
/// the dialog is one region for the focus engine.
private struct DialogRemote: ViewModifier {
    var presentation: DialogPresentation

    func body(content: Content) -> some View {
        #if os(tvOS)
        content
            .focusSection()
            .onExitCommand { if presentation.dismissible { presentation.close() } }
        #else
        content
        #endif
    }
}

/// Blurs in and out with the dialog (`filter: blur(8px)`).
private struct BlurModifier: ViewModifier {
    var radius: CGFloat
    func body(content: Content) -> some View { content.blur(radius: radius) }
}

/// Draws the presented dialog above the shell, on a dimmed backdrop.
private struct DialogHost: ViewModifier {
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.focusLayer) private var layer
    /// A dialog of this host is open (not one of another host: the player's
    /// cover and the profile picker draw their own).
    @State private var covered = false

    func body(content: Content) -> some View {
        content
            // tvOS: the remote stays inside the dialog. The focus engine
            // would otherwise move to whatever lies beside it underneath (the
            // tab bar, the screen's buttons).
            .modifier(OutOfReachUnderDialog(covered: covered))
            .onPreferenceChange(DialogShownKey.self) { shown in
                MainActor.assumeIsolated { covered = shown }
            }
            .overlayPreferenceValue(DialogPreferenceKey.self) { presentation in
                ZStack {
                    if let presentation {
                        Color.black.opacity(0.5)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture { if presentation.dismissible { presentation.close() } }
                            .transition(.opacity)
                            .accessibilityHidden(true)
                        presentation.view
                            // Above what it covers: the spatial focus reaches nothing under it.
                            .environment(\.focusLayer, layer + 1)
                            .modifier(DialogRemote(presentation: presentation))
                            .id(presentation.id)
                            .transition(.asymmetric(
                                insertion: .scale(scale: 0.94).combined(with: .opacity)
                                    .combined(with: .modifier(active: BlurModifier(radius: 8), identity: BlurModifier(radius: 0))),
                                removal: .scale(scale: 0.96).combined(with: .opacity)
                                    .combined(with: .modifier(active: BlurModifier(radius: 6), identity: BlurModifier(radius: 0)))))
                    }
                }
                .animation(Motion.reduced(Motion.panel, intensity: intensity, reduceMotion: reduceMotion), value: presentation?.id)
            }
    }
}

extension View {
    /// Presents a `FlickDialog` above the whole shell while `isPresented`.
    func flickDialog<Icon: View, Content: View>(
        isPresented: Binding<Bool>, title: String, description: String? = nil, dismissible: Bool = true,
        @ViewBuilder icon: @escaping () -> Icon = { EmptyView() }, @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        modifier(DialogModifier(isPresented: isPresented, title: title, description: description, dismissible: dismissible,
                                icon: icon, dialogContent: content))
    }

    /// Where dialogs are drawn: the shell's root.
    func flickDialogHost() -> some View { modifier(DialogHost()) }
}

#Preview {
    @Previewable @State var open = true
    ZStack {
        Theme.background
        FlickButton("Add a server", variant: .primary) { open = true }
    }
    .flickDialog(isPresented: $open, title: "Add a Jellyfin server",
                 description: "Enter the address you use to reach it in a browser.") {
        FlickTextField("Server address", text: .constant("watch.example.com"))
        HStack { Spacer(); FlickButton("Continue", variant: .primary) {} }
    }
    .flickDialogHost()
    .frame(width: 900, height: 600)
}
