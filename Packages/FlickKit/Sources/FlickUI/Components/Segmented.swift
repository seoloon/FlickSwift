import SwiftUI

struct Choice<T: Hashable>: Hashable {
    var value: T
    var label: String
    init(_ value: T, _ label: String) {
        self.value = value
        self.label = label
    }
}

/// Tab strip / sort control on glass. The selection is a soft pill that
/// slides between segments (`pill` spring); the active segment turns white on black.
struct Segmented<T: Hashable>: View {
    enum Size { case sm, md }

    var options: [Choice<T>]
    @Binding var selection: T
    var size: Size = .md
    var label: String?

    @Namespace private var ns
    @State private var active: T?

    init(_ options: [Choice<T>], selection: Binding<T>, size: Size = .md, label: String? = nil) {
        self.options = options
        _selection = selection
        self.size = size
        self.label = label
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            strip
            ScrollView(.horizontal) { strip }.scrollIndicators(.hidden).scrollClipDisabled()
        }
        .padding(4.ui)
        .flickGlass()
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label ?? "")
    }

    private var strip: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                Segment(label: option.label, selected: option.value == selection, size: size, ns: ns,
                        onActive: { on in
                            if on { active = option.value } else if active == option.value { active = nil }
                        }) { selection = option.value }
            }
        }
        .flickAnimation(Motion.pill, value: selection)
        .flickAnimation(Motion.pill, value: active)
    }

    private struct Segment: View {
        let label: String
        let selected: Bool
        let size: Size
        let ns: Namespace.ID
        let onActive: (Bool) -> Void
        let select: () -> Void

        var body: some View {
            Button(action: select) {
                FlickInteractive { active in
                    Text(label)
                        .font(.flick(size: size == .sm ? 13 : 14, weight: .semibold))
                        .lineLimit(1)
                        .padding(.horizontal, (size == .sm ? 14 : 18).ui)
                        .frame(height: (size == .sm ? 32 : 36).ui)
                        .foregroundStyle(active ? Color.black : (selected ? .white : .white.opacity(0.6)))
                        .background {
                            if selected {
                                Capsule().fill(.white.opacity(0.18)).matchedGeometryEffect(id: "selected", in: ns)
                            }
                            if active {
                                Capsule().fill(.white).shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                                    .matchedGeometryEffect(id: "focus", in: ns)
                            }
                        }
                        .scaleEffect(active ? 1.06 : 1)
                        .flickAnimation(Motion.focus, value: active)
                        .onChange(of: active) { _, new in onActive(new) }
                }
                .touchTarget(CGSize(width: TouchTarget.minimum, height: (size == .sm ? 32 : 36).ui))
            }
            .buttonStyle(FlickPressStyle(pressedScale: 0.97))
            .tint(.white)
            .flickFocusable(activate: select)
            .accessibilityAddTraits(selected ? [.isSelected] : [])
        }
    }
}

#Preview {
    @Previewable @State var tab = "movies"
    @Previewable @State var sort = 1
    VStack(spacing: 24) {
        Segmented([Choice("movies", "Movies"), Choice("shows", "Shows"), Choice("people", "People")], selection: $tab, label: "Library")
        Segmented([Choice(0, "A to Z"), Choice(1, "Recent"), Choice(2, "Rating")], selection: $sort, size: .sm)
    }
    .padding(40)
    .background(LinearGradient(colors: [.teal, .black], startPoint: .top, endPoint: .bottom))
}
