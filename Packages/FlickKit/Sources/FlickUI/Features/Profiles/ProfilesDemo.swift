#if DEBUG
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import FlickCore
import FlickCatalog

/// Sample profiles for debug builds: `-FlickDemoProfiles` opens "Who's
/// watching?" on them (PIN 1234, 0000 locks), `-FlickDemoPickerPin` with
/// the locked one chosen, `-FlickDemoPin` shows the PIN pad alone.
/// `-FlickDemoSwitcher` puts Antoine in use and opens the quick switch,
/// `-FlickDemoEditor` opens Élodie's sheet on Settings › Profiles, and
/// `-FlickDemoSettings profiles` shows that section over the sample.
/// `-FlickDemoManage` (Flick Frame) opens the quick switch over Settings
/// and chooses Manage Profiles; `-FlickDemoPreferences [root]` shows "Your
/// Preferences" (on Playback, or its list of sections).
enum ProfilesDemo {
    static var isOn: Bool {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-FlickDemoProfiles") || args.contains("-FlickDemoPickerPin")
    }

    /// The shell, Settings › Profiles and the profile sheets show the sample.
    static var inShell: Bool {
        let args = ProcessInfo.processInfo.arguments
        if isOn || ["-FlickDemoSwitcher", "-FlickDemoEditor", "-FlickDemoManage", "-FlickDemoPreferences"].contains(where: args.contains) { return true }
        guard let i = args.firstIndex(of: "-FlickDemoSettings"), i + 1 < args.count else { return false }
        return args[i + 1] == "profiles"
    }

    /// Antoine in use (the shell, the quick switch), nobody in the picker.
    static var state: ProfilesState {
        ProfilesState(enabled: true, mode: .serverUsers, askOnStartup: true, active: isOn ? nil : cards[0].id,
                      profiles: cards + [hidden], anyLocked: true)
    }

    private static let hidden = ProfileCard(id: ProfileID(), name: "Guest", color: "#a3a3a3", locked: false, hidden: true, merged: false,
                                            accounts: [account(servers[0])])

    private static func account(_ server: String, kind: ProviderKind = .jellyfin, state: AccountState = .connected) -> ProfileAccount {
        ProfileAccount(kind: kind, serverName: server, userName: "demo", state: state, connection: nil,
                       baseURL: URL(string: "http://\(server.lowercased().filter(\.isLetter)).local/")!, needsPassword: false, plexPin: false)
    }

    /// The sample's people and servers; `-FlickShowcase`: the catalogue's
    /// `profiles` (three at least, else neutral names) and servers.
    private static let names = ShowcaseCatalog.current.map { $0.profiles.count >= 3 ? $0.profiles : ["Alex", "Sam", "Kids"] }
        ?? ["Antoine", "Élodie Martin", "Léo"]
    private static let servers = ShowcaseCatalog.current.map { [$0.server.name, ShowcaseCatalog.otherServer] } ?? ["Home", "Cinema"]

    static let cards = [
        ProfileCard(id: ProfileID(), name: names[0], color: "#5e8bff", avatarKey: "demo", locked: true, hidden: false, merged: false,
                    accounts: [account(servers[0]), account(servers[1], kind: .plex)]),
        ProfileCard(id: ProfileID(), name: names[1], color: "#ff7ac6", locked: false, hidden: false, merged: false,
                    accounts: [account(servers[0]), account(servers[1], kind: .plex, state: .pending)]),
        ProfileCard(id: ProfileID(), name: names[2], color: "#3ecf8e", locked: false, hidden: false, merged: true,
                    accounts: [account(servers[0], state: .offline)]),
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

extension ProfilesDemo {
    /// The picker over the sample: PIN 1234 opens Antoine, 0000 locks him;
    /// a switch takes a moment and says "Cinema" did not answer.
    @MainActor static func services(_ app: AppModel) -> ProfilePickerModel.Services {
        var live = ProfilePickerModel.Services.live(app)
        live.state = { state }
        live.discover = {}
        live.checkPIN = { (_, pin) async throws(FlickError) in
            try? await Task.sleep(for: .milliseconds(300))
            if pin == "0000" { throw .pinLocked(30) }
            if pin != "1234" { throw .wrongPin }
        }
        live.switchProfile = { (_, _, _) async throws(FlickError) -> SwitchOutcome in
            try? await Task.sleep(for: .seconds(1.5))
            return SwitchOutcome(failed: [ProfilesDemo.servers[1]])
        }
        return live
    }

    /// Settings › Profiles, the sheets and the quick switch over the sample:
    /// PIN 1234, nothing saved; Élodie's sheet opens with `-FlickDemoEditor`.
    @MainActor static func actions(_ app: AppModel, window: Router) -> ProfileActions {
        var actions = ProfileActions.inert(state: { state })
        actions.connections = { app.registry.entries(all: true) }
        actions.checkPIN = { (_, pin) async throws(FlickError) in
            try? await Task.sleep(for: .milliseconds(300))
            if pin != "1234" { throw .wrongPin }
        }
        actions.openPicker = { app.openPicker(pick: $0) }
        actions.open = { window.go($0) }
        actions.show = { app.show($0) }
        actions.fail = { app.show($0) }
        return actions
    }
}

/// The PIN pad alone (`-FlickDemoPin`).
struct ProfilesDemoScreen: View {
    var body: some View {
        PinPad(title: "Enter your PIN", hint: "\(ProfilesDemo.cards[0].name) is protected.") { code in
            try? await Task.sleep(for: .milliseconds(300))
            return code == "1234" ? .ok : (code == "0000" ? .locked(30) : .wrong)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
#endif
