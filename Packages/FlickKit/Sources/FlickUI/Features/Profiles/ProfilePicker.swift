import SwiftUI
import FlickCore

extension EnvironmentValues {
    /// Where profile avatars fly (`layoutId="profile-avatar-<id>"`): one
    /// namespace per window (`RootView`), shared by the picker's tiles, its
    /// centred avatar and the shell's avatar of the active profile.
    @Entry var profileAvatarFlight: Namespace.ID? = nil
}

private struct AvatarFlight: ViewModifier {
    var id: ProfileID
    var enabled: Bool
    @Environment(\.profileAvatarFlight) private var flight

    func body(content: Content) -> some View {
        if let flight {
            // Off, it answers to an id of its own: never a second source of
            // this profile's flight (the picker's avatar while it shows),
            // and the view keeps its identity when it turns back on.
            content.matchedGeometryEffect(id: enabled ? AnyHashable(id) : AnyHashable("resting-\(id)"), in: flight)
        } else {
            content
        }
    }
}

extension View {
    /// This profile's avatar, flying wherever its next appearance is;
    /// `enabled` false keeps it out of the flight (the shell's avatar while
    /// "Who's watching?" shows its own).
    func profileAvatarFlight(_ id: ProfileID, enabled: Bool = true) -> some View { modifier(AvatarFlight(id: id, enabled: enabled)) }
}

/// "Who's watching?", over the whole window (D9: an overlay of `RootView`,
/// outside the shell; port of `ProfilePicker.tsx`). The Flick mark
/// breathes while the cached profiles load, rises, then the people cascade
/// in. Choosing one flies its avatar to the centre when something must be
/// typed (Flick PIN, Plex PIN, one-time sign-ins), a ring turns while the
/// profile loads, and the picker gives way to Home.
struct ProfilePicker: View {
    @State private var model: ProfilePickerModel
    /// What a profile's sheet changes, opened over the picker.
    var actions: ProfileActions
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @FocusState private var focus: TileFocus?

    private enum TileFocus: Hashable {
        case profile(ProfileID)
        case add
    }

    /// `pick`: a profile to open at once (the switcher's way in for one that needs typing).
    init(services: ProfilePickerModel.Services, actions: ProfileActions, pick: ProfileID? = nil) {
        _model = State(initialValue: ProfilePickerModel(services: services, pick: pick))
        self.actions = actions
    }

    private var compact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    /// The avatar on a tile (`size-36`), smaller on a phone so two fit a row.
    private var tileSize: CGFloat { (compact ? 112 : 144).ui }

    private func animated(_ animation: Animation) -> Animation? {
        Motion.reduced(animation, intensity: intensity, reduceMotion: reduceMotion)
    }

    var body: some View {
        @Bindable var model = model
        GeometryReader { geometry in
            ScrollView {
                // A phone with a pad on screen: everything tighter, so it fits above the home indicator.
                VStack(spacing: compact ? (model.onTiles ? 32 : 16) : 48) {
                    header
                    if model.ready && model.onTiles {
                        tiles.transition(.opacity)
                    }
                    if let step = model.step, !step.direct {
                        chosen(step).transition(.opacity)
                    }
                }
                .padding(.horizontal, compact ? 16 : 56)
                .padding(.vertical, compact ? (model.onTiles ? 24 : 8) : 48)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
        .animation(animated(Motion.panel), value: model.step?.stage)
        .animation(animated(Motion.panel), value: model.step?.signIn)
        .animation(animated(Motion.panel), value: model.ready)
        .background { AmbientBackdrop(strength: app.settings.appearance.backgroundIntensity) }
        #if os(macOS)
        .overlay(alignment: .top) { WindowDragStrip() }
        .ignoresSafeArea(edges: .top)
        #endif
        #if !os(tvOS)
        .background { shortcuts }
        #endif
        #if os(tvOS)
        // Menu cancels a choice or closes the dialog; on the tiles it is the system's.
        .onExitCommand(perform: router.dialog != nil || model.backHandled ? { back() } : nil)
        #endif
        .otherUserDialog(isPresented: $model.otherUser)
        .profileEditor($model.editing, actions: actions)
        .task { await model.appear() }
        // The light follows the focused (or chosen) profile's colour.
        .onChange(of: model.light, initial: true) { model.lightChanged() }
        .onDisappear { model.disappeared() }
        .onChange(of: focus) { _, now in
            switch now {
            case .profile(let id): model.focused = id
            case .add: model.focused = nil
            case nil: break
            }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 24) {
            FlickMark(title: "Flick")
                .frame(height: compact && !model.onTiles ? 40 : 56)
                .phaseAnimator([0.96, 1.0]) { mark, phase in
                    mark.scaleEffect(model.introducing && animated(Motion.panel) != nil ? phase : 1)
                } animation: { _ in .easeInOut(duration: 1.2) }
                .shadow(color: .white.opacity(0.25), radius: 20)
                .scaleEffect(model.introducing ? 1 : 0.62)
                .opacity(model.introducing ? 1 : 0.9)
                .animation(animated(Motion.panel), value: model.introducing)
            if model.ready && model.onTiles {
                Text(L("Who’s watching?"))
                    .font(.flick(size: compact ? 34 : 44, weight: .bold)).tracking(compact ? -0.85 : -1.1)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                    .transition(.opacity.combined(with: .offset(y: 8)).animation(animated(Motion.apple(duration: 0.45)) ?? .default))
            }
        }
    }

    // MARK: Tiles

    private var tiles: some View {
        let step = model.step
        return FlowLayout(spacing: compact ? 24 : 40, lineSpacing: compact ? 32 : 48, centered: true) {
            ForEach(Array(model.cards.enumerated()), id: \.element.id) { i, card in
                ProfileTile(card: card, selected: step?.id == card.id, dimmed: dimmed(card), index: i, size: tileSize,
                            onEdit: { model.edit(card) }, action: { choose(card) }) {
                    if step?.id == card.id, step?.stage == .loading {
                        ProgressRing(done: model.landed, size: tileSize)
                    }
                }
                .focused($focus, equals: .profile(card.id))
                #if !os(tvOS)
                .onHover { if $0 { model.focused = card.id } }
                #endif
            }
            AddTile(label: model.addLabel, index: model.cards.count, size: tileSize) {
                model.add()
            }
            .focused($focus, equals: .add)
            #if !os(tvOS)
            .onHover { if $0 { model.focused = nil } }
            #endif
        }
        .frame(maxWidth: 1152.ui)
        .defaultFocus($focus, model.cards.first.map { .profile($0.id) })
        .modifier(MenuFocusSection())
    }

    private func dimmed(_ card: ProfileCard) -> Bool {
        if let step = model.step { return step.id != card.id }
        return model.focused != nil && model.focused != card.id
    }

    private func choose(_ card: ProfileCard) {
        withAnimation(animated(Motion.panel)) { model.choose(card) }
    }

    private func back() {
        if router.dialog != nil { return router.back() }
        withAnimation(animated(Motion.panel)) { _ = model.back() }
    }

    // MARK: The chosen profile

    private func chosen(_ step: ProfilePickerModel.Step) -> some View {
        // `size-40`; smaller on a phone so the pad fits under it, above the home indicator.
        let size: CGFloat = (compact ? 72 : 160).ui
        return VStack(spacing: compact ? 12 : 32) {
            ZStack {
                ProfileAvatar(card: step.card, size: size)
                    .profileAvatarFlight(step.id)
                if step.stage == .loading {
                    ProgressRing(done: model.landed, size: size)
                }
            }
            .frame(width: size, height: size)
            Text(step.card.name).font(.flick(size: compact ? 20 : 24, weight: .semibold)).lineLimit(1)
                .transition(.opacity)
            stage(step)
        }
    }

    @ViewBuilder
    private func stage(_ step: ProfilePickerModel.Step) -> some View {
        switch step.stage {
        case .pin:
            PinPanel(compact: compact) {
                PinPad(title: L("Enter PIN"), hint: L("\(step.card.name)’s profile is protected."),
                       onSubmit: { await model.submitPIN($0) }, onCancel: back)
            }
            // The pad stays busy after `.ok`: each stage gets a pad of its own.
            .id(PickStage.pin)
        case .plexPin:
            PinPanel(compact: compact) {
                VStack(spacing: 16) {
                    PinPad(title: L("Plex PIN"),
                           hint: step.plexWrong ? L("Wrong Plex PIN. Try again.") : L("This Plex Home member is protected by Plex."),
                           onSubmit: { model.submitPlexPin($0) }, onCancel: back)
                    // Without the Plex PIN the member's servers stay unavailable; the rest loads.
                    FlickButton(L("Skip"), variant: .ghost, size: .sm) {
                        withAnimation(animated(Motion.panel)) { model.skipPlexPin() }
                    }
                }
            }
            .id(PickStage.plexPin)
        case .signIn:
            if let account = model.signingIn {
                AccountSignIn(account: account) { withAnimation(animated(Motion.panel)) { model.signedIn() } }
                    .id("sign-in-\(step.signIn)")
                    .transition(.opacity.combined(with: .offset(y: 40)))
            }
        case .loading:
            EmptyView()
        }
    }

    // MARK: Keys

    #if !os(tvOS)
    /// Escape cancels a choice (or closes the dialog); digits 1–9 choose the
    /// nth profile. The Siri Remote uses `onExitCommand` instead.
    private var shortcuts: some View {
        Group {
            Button { back() } label: { Text(L("Back")) }.keyboardShortcut(.cancelAction)
            if model.step == nil, model.ready, !model.otherUser, model.editing == nil {
                ForEach(Array(model.cards.prefix(9).enumerated()), id: \.element.id) { i, card in
                    Button { choose(card) } label: { Text(verbatim: "\(i + 1)") }
                        .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [])
                }
            }
        }
        .focusable(false)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    #endif
}

/// The pad on strong glass, rising into place.
private struct PinPanel<Content: View>: View {
    /// A phone: a thinner frame.
    var compact = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, compact ? 24 : 32)
            .padding(.vertical, compact ? 20 : 32)
            .flickGlass(.strong, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 48)), removal: .opacity.combined(with: .offset(y: 24))))
    }
}

/// Thin ring around the avatar: turns while loading, closes when ready.
private struct ProgressRing: View {
    var done: Bool
    /// The avatar's; the ring sits 12 pt outside it.
    var size: CGFloat
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let side = size + 24
        // `r="48"`, `strokeWidth="1.5"` in a 100-wide box.
        let line = side * 0.015
        let still = Motion.reduced(.linear, intensity: intensity, reduceMotion: reduceMotion) == nil
        // Paused once done: the arc stays where it is and closes into a full circle.
        TimelineView(.animation(paused: done || still)) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: line)
                Circle()
                    .trim(from: 0, to: done ? 1 : 0.22)
                    .stroke(.white, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(Motion.reduced(Motion.apple(duration: 0.28), intensity: intensity, reduceMotion: reduceMotion), value: done)
            }
            .frame(width: side * 0.96, height: side * 0.96)
            .rotationEffect(.degrees(still ? 0 : turn * 360))
        }
        .frame(width: side, height: side)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The last tile: "Add Profile" (modes A/C) or "Other User" (mode B).
private struct AddTile: View {
    var label: String
    var index: Int
    var size: CGFloat
    var action: () -> Void

    @State private var appeared = false
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            FlickInteractive { active in
                VStack(spacing: 16) {
                    ZStack {
                        Circle().fill(active ? Color.white : .clear)
                        Circle().strokeBorder(active ? Color.white : .white.opacity(0.25), style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                        Image(systemName: "plus").font(.system(size: size * 0.28, weight: .medium)) // `size` already carries the Frame scale
                            .foregroundStyle(active ? Color.black : .white.opacity(0.6))
                    }
                    .frame(width: size, height: size)
                    .scaleEffect(active ? 1.1 : 1)
                    .flickAnimation(Motion.focus, value: active)
                    Text(label).font(.flick(size: 18, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .frame(width: size + 32.ui)
            }
        }
        .buttonStyle(FlickPressStyle())
        .flickFocusable(activate: action)
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 24)
        .scaleEffect(appeared ? 1 : 0.92)
        .animation(Motion.reduced(Motion.panel.delay(Double(index) * 0.06), intensity: intensity, reduceMotion: reduceMotion), value: appeared)
        .onAppear { appeared = true }
        .accessibilityLabel(label)
    }
}
