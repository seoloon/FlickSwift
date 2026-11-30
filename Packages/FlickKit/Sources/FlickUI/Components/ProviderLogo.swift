import SwiftUI
import FlickCore

private let logoBox = CGRect(x: 0, y: 0, width: 24, height: 24)

/// Jellyfin / Plex logos in their brand colours (content, not chrome), 24-unit viewBox.
struct ProviderLogo: View {
    var kind: ProviderKind
    var size: CGFloat

    init(kind: ProviderKind, size: CGFloat = 16) {
        self.kind = kind
        self.size = size
    }

    private static let gradient = LinearGradient(
        colors: [Color(.sRGB, red: 0xAA / 255, green: 0x5C / 255, blue: 0xC3 / 255),
                 Color(.sRGB, red: 0, green: 0xA4 / 255, blue: 0xDC / 255)],
        startPoint: .topLeading, endPoint: .bottomTrailing)

    var body: some View {
        Group {
            switch kind {
            case .plex:
                PlexChevron().fill(Color(.sRGB, red: 0xEB / 255, green: 0xAF / 255, blue: 0))
            case .jellyfin:
                ZStack {
                    JellyfinOuter().stroke(Self.gradient, style: StrokeStyle(lineWidth: 2.6, lineJoin: .round))
                    JellyfinInner().fill(Self.gradient)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(kind.label)
        .accessibilityAddTraits(.isImage)
    }

    // Each mark parsed once, in its viewBox; a draw only fits it to the rect.

    private struct PlexChevron: Shape {
        private static let mark = SVGPath.path("M5.5 2h6.2l6.8 10-6.8 10H5.5l6.8-10z")
        func path(in rect: CGRect) -> Path {
            Self.mark.fitted(viewBox: logoBox, in: rect)
        }
    }

    private struct JellyfinOuter: Shape {
        private static let mark = SVGPath.path("M12 2.8 22 20.2H2z")
        func path(in rect: CGRect) -> Path {
            Self.mark.fitted(viewBox: logoBox, in: rect)
        }
    }

    private struct JellyfinInner: Shape {
        private static let mark = SVGPath.path("M12 10.2 16 17.2H8z")
        func path(in rect: CGRect) -> Path {
            Self.mark.fitted(viewBox: logoBox, in: rect)
        }
    }
}

#Preview {
    HStack(spacing: 20) {
        ProviderLogo(kind: .jellyfin, size: 32)
        ProviderLogo(kind: .plex, size: 32)
        ProviderLogo(kind: .plex)
    }
    .padding(40)
    .background(Theme.background)
}
