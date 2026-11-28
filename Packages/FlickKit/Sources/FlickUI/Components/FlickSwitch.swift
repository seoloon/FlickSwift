import SwiftUI

/// A standalone on/off switch. The thumb slides on the `focus` spring; active
/// (focus or hover) it grows and takes a white ring.
struct FlickSwitch: View {
    @Binding var isOn: Bool
    var label: String

    init(isOn: Binding<Bool>, label: String) {
        _isOn = isOn
        self.label = label
    }

    var body: some View {
        Button { isOn.toggle() } label: {
            FlickInteractive { active in
                Capsule()
                    .fill(isOn ? Color.white : Color.white.opacity(active ? 0.28 : 0.20))
                    .frame(width: 48.ui, height: 28.ui)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle().fill(isOn ? Color.black : Color.white)
                            .frame(width: 24.ui, height: 24.ui)
                            .shadow(color: .black.opacity(0.15), radius: 1.5, y: 1)
                            .padding(2)
                    }
                    .overlay {
                        if active {
                            Capsule().inset(by: -1.5).stroke(.black.opacity(0.5), lineWidth: 3)
                            Capsule().inset(by: -4).stroke(.white, lineWidth: 2)
                        }
                    }
                    .scaleEffect(active ? 1.1 : 1)
                    .flickAnimation(Motion.focus, value: active)
                    .flickAnimation(Motion.focus, value: isOn)
            }
        }
        .buttonStyle(FlickPressStyle(pressedScale: 0.94))
        .tint(.white)
        .flickFocusable { isOn.toggle() }
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? L("On") : L("Off"))
        .accessibilityAddTraits(.isToggle)
    }
}

#Preview {
    @Previewable @State var on = true
    @Previewable @State var off = false
    HStack(spacing: 24) {
        FlickSwitch(isOn: $on, label: "Enabled")
        FlickSwitch(isOn: $off, label: "Disabled server")
        FlickSwitch(isOn: $on, label: "Unavailable").disabled(true)
    }
    .padding(40)
    .background(Theme.background)
}
