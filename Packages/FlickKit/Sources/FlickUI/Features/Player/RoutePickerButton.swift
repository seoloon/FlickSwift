#if !os(tvOS)
import AVKit
import SwiftUI
import FlickPlayer

/// The player bar's AirPlay button (task 18), in place of the desktop's
/// Cast button (`PlayerView.tsx`, label "Cast"): the system's route picker
/// (`AVRoutePickerView`), white, the size of the bar's other buttons. It
/// lists video receivers first (iOS, iPadOS). On macOS it routes the app's
/// one system player (`AirPlayHost.player`). None on tvOS (D16: the Apple
/// TV is a receiver) and none during a preroll (the bar leaves it out).
struct RoutePickerButton: View {
    var body: some View {
        RoutePicker()
            .frame(width: 36, height: 36)
            .accessibilityLabel(L("Cast"))
    }
}

#if os(macOS)
private struct RoutePicker: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.player = AirPlayHost.player
        view.isRoutePickerButtonBordered = false
        for state in [AVRoutePickerView.ButtonState.normal, .normalHighlighted, .active, .activeHighlighted] {
            view.setRoutePickerButtonColor(.white, for: state)
        }
        return view
    }

    func updateNSView(_ view: AVRoutePickerView, context: Context) {}
}
#else
private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .white
        view.prioritizesVideoDevices = true
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
#endif
#endif
