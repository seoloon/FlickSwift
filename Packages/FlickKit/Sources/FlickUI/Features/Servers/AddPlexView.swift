import SwiftUI
import FlickCatalog

/// The body of the "Add Plex Servers" dialog.
struct AddPlexView: View {
    var model: AddPlexModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch model.step {
            case .intro:
                Text(model.opensBrowser ? L("You sign in on plex.tv in your browser. Flick never sees your Plex password.") : L("You sign in on plex.tv from another device. Flick never sees your Plex password."))
                    .foregroundStyle(Theme.mutedForeground)
                HStack {
                    FlickButton(L("Open Plex Sign-In"), variant: .primary) { Task { await model.start() } }.disabled(model.isBusy)
                        .takesRemoteFocusOnAppear()
                }
            case .waiting(let code) where !model.opensBrowser:
                HStack(spacing: 48.ui) {
                    VStack(spacing: 16) {
                        Text(L("On another device, go to plex.tv/link and enter this code:"))
                            .foregroundStyle(Theme.mutedForeground).multilineTextAlignment(.center)
                        CodeBadge(code: code)
                        Spinner(label: L("Waiting for Plex"))
                        FlickButton(L("Get a new code"), variant: .ghost, size: .sm) { Task { await model.newCode() } }
                            .takesRemoteFocusOnAppear()
                    }
                    QRCode(text: "https://plex.tv/link")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            case .waiting(let code):
                VStack(spacing: 16) {
                    Text(L("Approve the request in your browser. If asked, the code is"))
                        .foregroundStyle(Theme.mutedForeground).multilineTextAlignment(.center)
                    CodeBadge(code: code)
                    Spinner(label: L("Waiting for Plex"))
                    FlickButton("plex.tv/link", icon: "arrow.up.right.square", variant: .ghost, size: .sm) { model.reopenSignIn() }
                        .takesRemoteFocusOnAppear()
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            case .choosing:
                Text(L("Choose the servers to add:")).foregroundStyle(.white.opacity(0.85))
                VStack(spacing: 8) {
                    ForEach(model.choices, id: \.machineID) { choice in
                        PlexChoiceRow(choice: choice, picked: model.isPicked(choice)) { model.toggle(choice) }
                    }
                }
                HStack {
                    FlickButton(model.addTitle, variant: .primary) { Task { await model.add() } }.disabled(!model.canAdd)
                        .takesRemoteFocusOnAppear()
                }
            case .done:
                Spinner(label: L("Connecting…"))
            }
            if let error = model.error {
                Notice(tone: .error) { Text(error) }
            }
        }
    }
}

private struct PlexChoiceRow: View {
    var choice: PlexServerChoice
    var picked: Bool
    var toggle: () -> Void
    @Environment(\.metrics) private var metrics

    var body: some View {
        Button(action: toggle) {
            FlickInteractive { active in
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(choice.name).font(.flick(size: 17, weight: .semibold)).lineLimit(1)
                        Text(detail).font(.flick(size: 13)).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(active ? .black.opacity(0.6) : Theme.mutedForeground)
                    }
                    Spacer(minLength: 8)
                    Circle()
                        .strokeBorder((active ? Color.black : Color.white).opacity(picked ? 0 : 0.4), lineWidth: 1)
                        .background(Circle().fill(picked ? (active ? .black : .white) : .clear))
                        .overlay {
                            if picked { Image(systemName: "checkmark").font(.flick(size: 12, weight: .heavy)).foregroundStyle(active ? .white : .black) }
                        }
                        .frame(width: 24, height: 24)
                }
                .foregroundStyle(active ? .black : .white)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background {
                    let shape = RoundedRectangle(cornerRadius: metrics.radius2XL, style: .continuous)
                    ZStack {
                        Color.clear.flickGlass(in: shape)
                        shape.fill(.white).opacity(active ? 1 : 0)
                    }
                }
                .scaleEffect(active ? 1.02 : 1)
                .flickAnimation(Motion.focus, value: active)
            }
        }
        .buttonStyle(FlickPressStyle(pressedScale: 0.98))
        .flickFocusable(activate: toggle)
        .disabled(choice.url == nil)
        .opacity(choice.url == nil ? 0.4 : 1)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(picked ? L("On") : L("Off"))
        .accessibilityLabel(choice.name)
    }

    private var detail: String {
        guard let url = choice.url else { return L("No reachable address from this network") }
        return "\(choice.owned ? L("Your server") : L("Shared with you")) · \(url.absoluteString)"
    }
}
