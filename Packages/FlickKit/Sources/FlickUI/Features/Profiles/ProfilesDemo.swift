#if DEBUG
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import FlickCore

/// Sample profiles for debug builds: `-FlickDemoProfiles` shows a row of
/// tiles, `-FlickDemoPin` the PIN pad.
enum ProfilesDemo {
    private static func account(_ server: String, kind: ProviderKind = .jellyfin, state: AccountState = .connected) -> ProfileAccount {
        ProfileAccount(kind: kind, serverName: server, userName: "demo", state: state, connection: nil,
                       baseURL: URL(string: "http://\(server.lowercased()).local/")!, needsPassword: false, plexPin: false)
    }

    static let cards = [
        ProfileCard(id: ProfileID(), name: "Antoine", color: "#5e8bff", avatarKey: "demo", locked: true, hidden: false, merged: false,
                    accounts: [account("Home"), account("Cinema", kind: .plex)]),
        ProfileCard(id: ProfileID(), name: "Élodie Martin", color: "#ff7ac6", locked: false, hidden: false, merged: false,
                    accounts: [account("Home"), account("Cinema", kind: .plex, state: .pending)]),
        ProfileCard(id: ProfileID(), name: "Léo", color: "#3ecf8e", locked: false, hidden: false, merged: true,
                    accounts: [account("Home", state: .offline)]),
    ]

    /// A picture for the first profile: stripes under a circle, as PNG bytes.
    static let avatars = ProfileAvatarSource { _ in
        let size = 256
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 0.96, green: 0.68, blue: 0.2, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.25, blue: 0.4, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 78, y: 120, width: 100, height: 100))
        ctx.fillEllipse(in: CGRect(x: 34, y: -60, width: 188, height: 150))
        guard let image = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        return out as Data
    }
}

struct ProfilesDemoScreen: View {
    var pin: Bool
    @State private var picked: ProfileID?

    var body: some View {
        Group {
            if pin {
                PinPad(title: "Enter your PIN", hint: "Antoine is protected.") { code in
                    try? await Task.sleep(for: .milliseconds(300))
                    return code == "1234" ? .ok : (code == "0000" ? .locked(30) : .wrong)
                }
            } else {
                VStack(spacing: 32) {
                    Text("Who's watching?").font(.system(size: 32, weight: .bold)).tracking(-0.6)
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 32) {
                            ForEach(Array(ProfilesDemo.cards.enumerated()), id: \.offset) { i, card in
                                ProfileTile(card: card, selected: picked == card.id, dimmed: picked != nil && picked != card.id, index: i) { picked = card.id }
                            }
                        }
                        .padding(.vertical, 40)
                        .padding(.horizontal, 32)
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.profileAvatars, ProfilesDemo.avatars)
    }
}
#endif
