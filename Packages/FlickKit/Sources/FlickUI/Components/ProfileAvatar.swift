import SwiftUI
import FlickCore

extension EnvironmentValues {
    /// Where profile pictures come from; `nil` keeps every avatar on initials.
    @Entry public var profileAvatars: ProfileAvatarSource? = nil
}

/// The bytes of a profile's picture, keyed by the card's `avatarKey` (the app
/// wires it to the server that owns the picture).
public struct ProfileAvatarSource: Sendable {
    public var data: @Sendable (ProfileCard) async -> Data?

    public init(_ data: @escaping @Sendable (ProfileCard) async -> Data?) {
        self.data = data
    }
}

/// A profile's round picture: the server's avatar when there is one, else
/// the initials on a gradient of the profile's colour (`ProfileAvatar.tsx`).
struct ProfileAvatar: View {
    var card: ProfileCard
    var size: CGFloat

    @Environment(\.profileAvatars) private var avatars
    @State private var picture: CGImage?

    private struct LoadKey: Hashable { var id: ProfileID; var key: String? }

    var body: some View {
        Circle().fill(gradient)
            .overlay {
                if let picture {
                    Positioned(image: picture, contentMode: .fill, anchor: .center).transition(.opacity)
                } else {
                    // `font-heading` bold, white 95 %; 1/3 of the circle (text-5xl in a size-36).
                    Text(ProfileHelpers.initials(card.name))
                        .font(.system(size: size / 3, weight: .bold)) // `size` already carries the Frame scale
                        .tracking(-size / 3 * 0.025)
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .task(id: LoadKey(id: card.id, key: card.avatarKey)) { await load() }
    }

    /// `avatarGradient`: radial, 120 % at 30 % 20 %, stops 0 / 45 / 100 %.
    private var gradient: RadialGradient {
        let stops = ProfileHelpers.gradientStops(for: card.color).map(\.color)
        return RadialGradient(stops: [.init(color: stops[0], location: 0), .init(color: stops[1], location: 0.45), .init(color: stops[2], location: 1)],
                              center: UnitPoint(x: 0.3, y: 0.2), startRadius: 0, endRadius: size * 1.2)
    }

    private func load() async {
        picture = nil
        guard card.avatarKey != nil, let avatars, let data = await avatars.data(card), !Task.isCancelled,
              let image = await Self.decode(data, maxPixels: Int(size * 3)), !Task.isCancelled else { return }
        withAnimation(.easeIn(duration: 0.25)) { picture = image }
    }

    @concurrent private static func decode(_ data: Data, maxPixels: Int) async -> CGImage? {
        ArtworkDecoder.decode(data, maxPixels: maxPixels)
    }
}
