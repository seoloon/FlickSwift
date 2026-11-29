import SwiftUI

extension EnvironmentValues {
    /// `CompactRows`: the same rows, smaller (the player menu).
    @Entry var compactRows = false
}

/// Settings rows in the tvOS style: an inset grouped list on glass; the
/// focused row turns white. Every row is one focus target: pickers and
/// sliders change with left / right while focused, so a remote never needs
/// a popup.
///
/// Shape: the group is a 25 pt panel with 6 pt padding, so rows use 19.6 pt
/// (the panel radius minus the padding) and sit concentric with its corners.
struct SettingsGroup<Content: View, Note: View>: View {
    var title: String?
    var note: Note
    var content: Content
    @Environment(\.metrics) private var metrics
    @State private var shown = false

    init(_ title: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder note: () -> Note = { EmptyView() }) {
        self.title = title
        self.content = content()
        self.note = note()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10.ui) {
            if let title {
                Text(title.uppercased())
                    .font(.flick(size: 13, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(Theme.mutedForeground)
                    .padding(.horizontal, 20.ui)
                    .accessibilityAddTraits(.isHeader)
            }
            // A group of a note alone draws no empty panel (Controls on tvOS).
            if Content.self != EmptyView.self {
                VStack(spacing: 0) { content }
                    .padding(6.ui)
                    .flickGlass(in: RoundedRectangle(cornerRadius: metrics.radius2XL, style: .continuous))
                    .opacity(shown ? 1 : 0)
                    .task { withAnimation(.easeOut(duration: 0.4)) { shown = true } }
            }
            VStack(alignment: .leading, spacing: 8) { note }
                .font(.flick(size: 13))
                .lineSpacing(4)
                .foregroundStyle(Theme.mutedForeground)
                .padding(.horizontal, 20.ui)
        }
    }
}

/// Renders its rows smaller.
struct CompactRows<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { content.environment(\.compactRows, true) }
}

/// One focus target: white under focus, a faint fill under the pointer.
/// Internal: the tvOS choice list (`OptionListTV`) draws its options with it.
struct RowShell<Trailing: View>: View {
    var label: String
    var hint: String?
    var action: (() -> Void)?
    /// Left / right while focused.
    var onArrow: ((Int) -> Void)?
    /// Takes the remote's focus when it appears (the checked choice of `OptionListTV`).
    var takesFocus = false
    @ViewBuilder var trailing: (_ focused: Bool) -> Trailing

    var body: some View {
        Button { action?() } label: { EmptyView() }
            .buttonStyle(RowStyle(label: label, hint: hint, holdsArrows: onArrow != nil, trailing: trailing))
            // Inside the spatial target: it reads whether the target is focused.
            .modifier(ArrowKeys(onArrow: onArrow))
            .flickFocusable { action?() }
            // `remembersRemoteFocus()` when `takesFocus` is false.
            .takesRemoteFocusOnAppear(takesFocus)
            .accessibilityLabel(label)
            .accessibilityHint(hint ?? "")
    }
}

private struct RowStyle<Trailing: View>: ButtonStyle {
    var label: String
    var hint: String?
    var holdsArrows: Bool
    var trailing: (_ focused: Bool) -> Trailing

    func makeBody(configuration: Configuration) -> some View {
        FlickFocusHover { focused, hovering in
            RowFace(label: label, hint: hint, focused: focused, hovering: hovering, pressed: configuration.isPressed) {
                trailing(focused)
            }
            .transformPreference(ArrowsHeldKey.self) { if focused && holdsArrows { $0 = true } }
        }
    }
}

/// tvOS: a focused row that takes left / right (a choice, a slider). Settings
/// puts its sections column out of reach meanwhile, or "left" would move the
/// focus there instead of reaching the row (Menu, or up / down to another row, leaves).
struct ArrowsHeldKey: PreferenceKey {
    static var defaultValue: Bool { false }
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct RowFace<Trailing: View>: View {
    var label: String
    var hint: String?
    var focused: Bool
    var hovering: Bool
    var pressed: Bool
    @ViewBuilder var trailing: Trailing
    @Environment(\.compactRows) private var compact
    @Environment(\.metrics) private var metrics
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: (compact ? 16 : 24).ui) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.flick(size: compact ? 13 : 15, weight: .medium))
                if let hint {
                    Text(hint)
                        .font(.flick(size: compact ? 11 : 13))
                        .lineSpacing(2)
                        .foregroundStyle(focused ? Color.black.opacity(0.6) : Theme.mutedForeground)
                }
            }
            .multilineTextAlignment(.leading)
            .layoutPriority(1)
            Spacer(minLength: 0)
            HStack(spacing: 8.ui) { trailing }
                .font(.flick(size: compact ? 13 : 15))
                .foregroundStyle(focused ? Color.black.opacity(0.7) : .white.opacity(0.6))
        }
        .foregroundStyle(focused ? Color.black : .white)
        .padding(.horizontal, (compact ? 12 : 16).ui)
        .padding(.vertical, (compact ? 8 : 12).ui)
        .frame(minHeight: (compact ? 40 : 56).ui)
        .background {
            let shape = RoundedRectangle(cornerRadius: metrics.radiusXL, style: .continuous)
            shape.fill(.white.opacity(focused ? 1 : hovering ? 0.07 : 0))
                .shadow(color: .black.opacity(focused ? 0.55 : 0), radius: 18, y: 16)
        }
        .contentShape(Rectangle())
        .scaleEffect(pressed ? 0.99 : focused ? (compact ? 1.02 : 1.025) : 1)
        .zIndex(focused ? 1 : 0)
        .opacity(enabled ? 1 : 0.4)
        .flickAnimation(Motion.focus, value: focused)
        .flickAnimation(.easeOut(duration: 0.2), value: hovering)
    }
}

/// Left / right change the focused row's value (keyboard and Siri Remote).
private struct ArrowKeys: ViewModifier {
    var onArrow: ((Int) -> Void)?
    @Environment(\.spatialFocused) private var spatialFocused

    func body(content: Content) -> some View {
        if let onArrow {
            #if os(tvOS)
            content.onMoveCommand { direction in
                if direction == .left { onArrow(-1) } else if direction == .right { onArrow(1) }
            }
            #else
            content
                .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                    onArrow(press.key == .leftArrow ? -1 : 1)
                    return .handled
                }
                // The spatial focus's left / right too (`useArrows` in `SettingsList.tsx`).
                .onInput(enabled: spatialFocused) { action in
                    guard case .move(let direction) = action, direction == .left || direction == .right else { return false }
                    onArrow(direction == .left ? -1 : 1)
                    return true
                }
            #endif
        } else {
            content
        }
    }
}

struct ToggleRow: View {
    var label: String
    var hint: String?
    @Binding var isOn: Bool
    @Environment(\.compactRows) private var compact

    init(_ label: String, hint: String? = nil, isOn: Binding<Bool>) {
        self.label = label
        self.hint = hint
        _isOn = isOn
    }

    var body: some View {
        RowShell(label: label, hint: hint, action: { isOn.toggle() }) { focused in
            let thumb: Color = isOn ? (focused ? .white : .black) : .white
            let track: Color = isOn ? (focused ? .black : .white) : (focused ? .black.opacity(0.15) : .white.opacity(0.2))
            Capsule().fill(track)
                .frame(width: (compact ? 40 : 48).ui, height: (compact ? 24 : 28).ui)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(thumb).frame(width: (compact ? 20 : 24).ui, height: (compact ? 20 : 24).ui)
                        .shadow(color: .black.opacity(0.15), radius: 1.5, y: 1)
                        .padding(2)
                }
                .flickAnimation(Motion.focus, value: isOn)
        }
        .accessibilityValue(isOn ? L("On") : L("Off"))
        .accessibilityAddTraits(.isToggle)
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: isOn)
        #endif
    }
}

/// When a `SelectRow` stops cycling in place (tvOS): past `inlineLimit`
/// options, a click opens the list of them instead of stepping one by one.
enum OptionList {
    static let inlineLimit = 3
    static func opensList(optionCount: Int) -> Bool { optionCount > inlineLimit }
}

/// A value picked by cycling: click / Return steps forward, left / right
/// step either way. Never a popup on macOS; on iPhone and iPad a touch opens the system menu; on tvOS past three options a click
/// opens the list of them (`OptionListTV`).
struct SelectRow<T: Hashable>: View {
    var label: String
    var hint: String?
    @Binding var selection: T
    var options: [Choice<T>]
    #if os(tvOS)
    @State private var listing = false
    #endif

    init(_ label: String, hint: String? = nil, selection: Binding<T>, options: [Choice<T>]) {
        self.label = label
        self.hint = hint
        _selection = selection
        self.options = options
    }

    private var current: String { options.first { $0.value == selection }?.label ?? String(describing: selection) }

    private func cycle(_ step: Int) {
        guard !options.isEmpty else { return }
        let i = options.firstIndex { $0.value == selection } ?? 0
        selection = options[(i + step + options.count) % options.count].value
    }

    private func click() {
        #if os(tvOS)
        if OptionList.opensList(optionCount: options.count) { listing = true; return }
        #endif
        cycle(1)
    }

    var body: some View {
        #if os(iOS)
        // A touch opens the system menu, current value checked; Return (hardware keyboard) still cycles.
        // The Menu is the one VoiceOver element; the row underneath is hidden from it.
        RowShell(label: label, hint: hint, action: click, onArrow: cycle) { _ in
            Text(current)
            Image(systemName: "chevron.up.chevron.down").font(.flick(size: 12, weight: .semibold)).opacity(0.6)
        }
        .accessibilityHidden(true)
        .overlay {
            Menu {
                Picker(label, selection: $selection) {
                    ForEach(options, id: \.value) { Text(verbatim: $0.label).tag($0.value) }
                }
            } label: { Color.clear.contentShape(Rectangle()) }
                .accessibilityLabel(label)
                .accessibilityHint(hint ?? "")
                .accessibilityValue(current)
                .accessibilityAdjustableAction { direction in
                    cycle(direction == .increment ? 1 : -1)
                }
        }
        .sensoryFeedback(.selection, trigger: selection)
        #else
        RowShell(label: label, hint: hint, action: click, onArrow: cycle) { focused in
            SelectValue(current: current, focused: focused) { cycle(-1) }
        }
        .accessibilityValue(current)
        .accessibilityAdjustableAction { direction in
            cycle(direction == .increment ? 1 : -1)
        }
        #if os(tvOS)
        .flickDialog(isPresented: $listing, title: label) {
            OptionListTV(title: label, options: options, selection: $selection) { listing = false }
        }
        #endif
        #endif
    }

    private struct SelectValue: View {
        var current: String
        var focused: Bool
        var back: () -> Void
        @State private var hovering = false

        var body: some View {
            HStack(spacing: 8) {
                Image(systemName: "chevron.left")
                    .font(.flick(size: 12, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
                    .onTapGesture(perform: back)
                    .opacity(focused || hovering ? 1 : 0)
                Text(current)
                    .frame(minWidth: 64, alignment: .trailing)
                    .id(current)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 4)), removal: .identity))
                Image(systemName: "chevron.right").font(.flick(size: 12, weight: .semibold)).opacity(0.6)
            }
            .animation(.easeOut(duration: 0.18), value: current)
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
        }
    }
}

struct SliderRow: View {
    var label: String
    var hint: String?
    @Binding var value: Double
    var range: ClosedRange<Double>
    var step: Double
    var format: (Double) -> String

    init(_ label: String, hint: String? = nil, value: Binding<Double>, in range: ClosedRange<Double>, step: Double,
         format: @escaping (Double) -> String = { String(format: "%g", $0) }) {
        self.label = label
        self.hint = hint
        _value = value
        self.range = range
        self.step = step
        self.format = format
    }

    /// Snapped to `step` from the bottom of the range, clamped.
    static func clamp(_ v: Double, range: ClosedRange<Double>, step: Double) -> Double {
        let snapped = ((v - range.lowerBound) / step).rounded() * step + range.lowerBound
        return (min(range.upperBound, max(range.lowerBound, snapped)) * 10_000).rounded() / 10_000
    }

    /// The longest label: the bounds, and the step under the top ("5.5" past "6" with `%g`).
    private var widest: String {
        [range.lowerBound, max(range.lowerBound, range.upperBound - step), range.upperBound]
            .map(format).max { $0.count < $1.count } ?? ""
    }

    var body: some View {
        RowShell(label: label, hint: hint, onArrow: { value = Self.clamp(value + Double($0) * step, range: range, step: step) }) { focused in
            Track(value: $value, range: range, step: step, focused: focused)
            #if os(tvOS)
            // "‹ value ›" under focus: left / right step it.
            Image(systemName: "chevron.left").font(.flick(size: 12, weight: .semibold))
                .frame(width: 16.ui).opacity(focused ? 1 : 0)
            #endif
            // The slot is as wide as the widest value, so "1024 MiB" never wraps.
            Text(widest).monospacedDigit().lineLimit(1).fixedSize().hidden()
                .overlay(alignment: .trailing) { Text(format(value)).monospacedDigit().lineLimit(1).fixedSize() }
            #if os(tvOS)
            Image(systemName: "chevron.right").font(.flick(size: 12, weight: .semibold))
                .frame(width: 16.ui).opacity(focused ? 1 : 0)
            #endif
        }
        .accessibilityValue(format(value))
        .accessibilityAdjustableAction { direction in
            value = Self.clamp(value + (direction == .increment ? step : -step), range: range, step: step)
        }
    }

    private struct Track: View {
        @Binding var value: Double
        var range: ClosedRange<Double>
        var step: Double
        var focused: Bool
        @Environment(\.compactRows) private var compact

        var body: some View {
            let fraction = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(focused ? Color.black.opacity(0.15) : .white.opacity(0.2)).frame(height: 6.ui)
                    Capsule().fill(focused ? Color.black : .white).frame(width: geo.size.width * fraction, height: 6.ui)
                    Circle().fill(.white)
                        .frame(width: 16.ui, height: 16.ui)
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                        .overlay { Circle().strokeBorder(.black.opacity(0.1), lineWidth: 1) }
                        .offset(x: geo.size.width * fraction - 8.ui)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                #if !os(tvOS)
                .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let raw = range.lowerBound + Double(drag.location.x / geo.size.width) * (range.upperBound - range.lowerBound)
                    value = SliderRow.clamp(raw, range: range, step: step)
                })
                #endif
            }
            .frame(minWidth: 64, idealWidth: (compact ? 112 : 176).ui, maxWidth: (compact ? 112 : 176).ui)
            .frame(height: 24)
        }
    }
}

struct LinkRow: View {
    var label: String
    var hint: String?
    var value: String?
    var action: () -> Void

    init(_ label: String, hint: String? = nil, value: String? = nil, action: @escaping () -> Void) {
        self.label = label
        self.hint = hint
        self.value = value
        self.action = action
    }

    var body: some View {
        RowShell(label: label, hint: hint, action: action) { _ in
            if let value { Text(value).lineLimit(1) }
            Image(systemName: "chevron.right").font(.flick(size: 12, weight: .semibold)).opacity(0.6)
        }
    }
}

/// A `LinkRow` whose value is a view (a profile's account pills).
struct LinkViewRow<Value: View>: View {
    var label: String
    var action: () -> Void
    var value: Value

    init(_ label: String, action: @escaping () -> Void, @ViewBuilder value: () -> Value) {
        self.label = label
        self.action = action
        self.value = value()
    }

    var body: some View {
        RowShell(label: label, action: action) { _ in
            value
            Image(systemName: "chevron.right").font(.flick(size: 12, weight: .semibold)).opacity(0.6)
        }
    }
}

/// A read-only fact inside a group.
struct InfoRow<Value: View>: View {
    var label: String
    var value: Value

    init(_ label: String, @ViewBuilder value: () -> Value) {
        self.label = label
        self.value = value()
    }

    var body: some View {
        HStack(spacing: 24) {
            Text(label).foregroundStyle(.white.opacity(0.9))
            Spacer(minLength: 0)
            value
                .multilineTextAlignment(.trailing)
                .foregroundStyle(Theme.mutedForeground)
                #if !os(tvOS)
                .textSelection(.enabled)
                #endif
        }
        .font(.flick(size: 15))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 48.ui)
        .accessibilityElement(children: .combine)
    }
}

extension InfoRow where Value == Text {
    init(_ label: String, value: String) {
        self.init(label) { Text(value) }
    }
}

#Preview {
    @Previewable @State var blur = true
    @Previewable @State var density = "comfortable"
    @Previewable @State var strength = 0.6
    VStack(spacing: 32) {
        SettingsGroup("Appearance") {
            ToggleRow("Frosted glass", hint: "Turn off on slow graphics or very large screens.", isOn: $blur)
            SelectRow("Density", selection: $density, options: [Choice("comfortable", "Comfortable"), Choice("compact", "Compact")])
            SliderRow("Artwork colour in background", value: $strength, in: 0...1, step: 0.05) { "\(Int($0 * 100)) %" }
            LinkRow("Servers", value: "2") {}
            InfoRow("Version", value: "0.1.0")
        } note: {
            Text("Changes apply at once.")
        }
        CompactRows {
            SettingsGroup { ToggleRow("Volume boost", isOn: $blur) }
        }
    }
    .padding(56)
    .frame(width: 720)
    .background(Theme.background)
}
