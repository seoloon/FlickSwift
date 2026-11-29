import SwiftUI

/// A paragraph cut after a few lines; "More" appears only when text is really
/// hidden, and expands it in place.
struct ClampedText: View {
    var text: String
    var lines: Int

    @State private var expanded = false
    @State private var clampedHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    init(_ text: String, lines: Int) {
        self.text = text
        self.lines = lines
    }

    private var overflows: Bool { fullHeight > clampedHeight + 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .lineLimit(expanded ? nil : lines)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { if !expanded { clampedHeight = $0 } }
                .background {
                    Text(text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { fullHeight = $0 }
                }
                #if os(iOS)
                // A touch on the text opens it too (More / Less stays for VoiceOver).
                .onTapGesture { if overflows || expanded { toggle() } }
                #endif
            if overflows || expanded {
                FlickButton(expanded ? L("Less") : L("More"), variant: .ghost, size: .sm) { toggle() }
            }
        }
    }

    private func toggle() {
        withAnimation(Motion.panel) { expanded.toggle() }
    }
}

#Preview {
    ClampedText(String(repeating: "A long synopsis that keeps going and going. ", count: 12), lines: 3)
        .font(.flick(size: 16))
        .foregroundStyle(.white.opacity(0.8))
        .frame(maxWidth: 420)
        .padding(40)
        .background(Theme.background)
}
