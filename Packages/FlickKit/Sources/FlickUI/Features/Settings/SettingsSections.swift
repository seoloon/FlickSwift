import SwiftUI
import FlickCore
import FlickPlayer

/// The rows of each section, word for word from `Settings.tsx`. Every change
/// goes through `AppModel.settings`, which saves it and applies it at once.
struct SettingsRows: View {
    var section: SettingsSection
    /// The tab of Flick Server.
    var tab: String?
    var showLicences: () -> Void
    /// Opens another section (a row that points elsewhere).
    var open: (SettingsSection) -> Void
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router

    var body: some View {
        switch section {
        case .general: GeneralRows()
        case .appearance: AppearanceRows()
        case .playback: PlaybackRows()
        case .audio: AudioRows()
        case .video: VideoRows()
        case .subtitles: SubtitleRows(open: open)
        case .network: NetworkRows()
        case .controls: ControlsRows()
        case .privacy: PrivacyRows()
        case .advanced:
            AboutRows(showLicences: showLicences)
            DiagnosticsRows()
        case .profiles: ProfilesRows(actions: .of(app, window: router, keeping: true))
        case .metadata: MetadataRows()
        case .flickserver: FlickServerRows(tab: tab)
        case .servers: EmptyView()
        }
    }
}

/// `pct` of `Settings.tsx`.
func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }

// MARK: Appearance

private struct AppearanceRows: View {
    @Environment(AppModel.self) private var app

    /// The interface density only reshapes the desktop layout (macOS, iPad).
    private var showsDensity: Bool {
        #if os(macOS)
        true
        #elseif os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
        #else
        false
        #endif
    }

    var body: some View {
        @Bindable var app = app
        SettingsGroup(L("Look")) {
            SliderRow(L("Artwork colour in background"), value: $app.settings.appearance.backgroundIntensity, in: 0...1, step: 0.05, format: percent)
            if showsDensity {
                SelectRow(L("Density"), selection: $app.settings.appearance.density,
                          options: [Choice(.comfortable, L("Comfortable")), Choice(.compact, L("Compact"))])
            }
        } note: {
            Text(L("The interface stays neutral: colour comes from the artwork you are looking at."))
        }
        SettingsGroup(L("Motion and effects")) {
            SliderRow(L("Animations"), hint: L("0 turns motion off. The system's reduced-motion setting always wins."),
                      value: $app.settings.appearance.animationIntensity, in: 0...1, step: 0.25, format: percent)
            ToggleRow(L("Frosted glass"), hint: L("Blur behind the sidebar and panels. Costs GPU time on large or 4K screens."),
                      isOn: $app.settings.appearance.blur)
        }
    }
}

// MARK: Network & Cache

private struct NetworkRows: View {
    @Environment(AppModel.self) private var app
    @State private var clearing = false

    private func whole(_ path: WritableKeyPath<FlickCore.Settings, Int>) -> Binding<Double> {
        Binding(get: { Double(app.settings[keyPath: path]) }, set: { app.settings[keyPath: path] = Int($0.rounded()) })
    }

    var body: some View {
        @Bindable var app = app
        SettingsGroup(L("Connection")) {
            SliderRow(L("Parallel requests per server"), value: whole(\.network.concurrentRequests), in: 1...16, step: 1)
            SliderRow(L("Request timeout"), value: whole(\.network.timeoutSecs), in: 5...60, step: 1) { "\(Int($0)) s" }
            // mpv's read-ahead (`demuxer-max-bytes`); the system player sizes its own buffer.
            SliderRow(L("Playback buffer"), value: whole(\.network.bufferMib), in: 32...1024, step: 16) { "\(Int($0)) MiB" }
            // "IP version" is not shown: URLSession cannot restrict the IP family
            // (`network.ipFamily` stays in the settings, desktop format).
            ToggleRow(L("Accept self-signed certificates"),
                      hint: L("For home servers with their own certificate. Applies to every server while enabled."),
                      isOn: $app.settings.network.allowInvalidCertificates)
        }
        if app.settings.network.allowInvalidCertificates {
            Notice(tone: .warn) { Text(L("Certificate checks are off. Connections could be intercepted on untrusted networks.")) }
        }
        SettingsGroup(L("Cache")) {
            SliderRow(L("Artwork cache"), value: whole(\.cache.imageCacheMib), in: 128...8192, step: 128) {
                String(format: "%.1f GiB", $0 / 1024)
            }
            SliderRow(L("Details refresh after"), value: whole(\.cache.metadataTTLSecs), in: 30...3600, step: 30) {
                L("\(Int(($0 / 60).rounded())) min")
            }
            LinkRow(L("Clear artwork cache")) { clear() }
                .disabled(clearing)
        } note: {
            Text(L("Your servers stay the source of truth. Cached details refresh after the delay below or when you change something."))
        }
    }

    private func clear() {
        clearing = true
        Task {
            let freed = await app.clearArtworkCache()
            clearing = false
            guard let freed else { return }
            app.show(L("Artwork cache cleared · \(ByteCountFormatter.string(fromByteCount: Int64(freed), countStyle: .file)) freed"))
        }
    }
}

// MARK: Notifications & Privacy

private struct PrivacyRows: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        SettingsGroup(L("Notifications")) {
            ToggleRow(L("Next episode"), isOn: $app.settings.notifications.nextEpisode)
            ToggleRow(L("Server offline"), isOn: $app.settings.notifications.serverOffline)
        }
        SettingsGroup(L("Privacy")) {
            ToggleRow(L("Report progress to servers"),
                      hint: L("Needed for resume points and watched status on your other devices."),
                      isOn: $app.settings.privacy.reportProgress)
        }
    }
}

// MARK: Advanced › Diagnostics

struct DiagnosticsRows: View {
    /// `Log detail`: what `advanced.logLevel` holds, and what the desktop calls it.
    static var levels: [Choice<String>] {
        [Choice("info", L("Normal")), Choice("debug", L("Detailed")), Choice("trace", L("Everything"))]
    }

    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router

    var body: some View {
        @Bindable var app = app
        SettingsGroup(L("Diagnostics")) {
            #if os(iOS)
            // The iPhone's way to Admin (D-C5-13), when an account administers a server.
            if app.servers.contains(where: { $0.connected && $0.server.user.isAdmin }) {
                LinkRow(L("Server Management")) { router.go(.admin) }
            }
            #endif
            SelectRow(L("Log detail"), selection: $app.settings.advanced.logLevel, options: Self.levels)
            LinkRow(L("Open diagnostics")) { router.go(.debug) }
        }
    }
}

// MARK: Advanced › About

private struct AboutRows: View {
    var showLicences: () -> Void
    @Environment(AppModel.self) private var app
    @State private var mpvVersion: String?

    /// The desktop's `libmpv` row, adapted: MPVKit is linked into the app,
    /// so its release, mpv's `mpv-version` and the client API.
    private var engine: String {
        let api = L("client API \(MPVInfo.clientAPI)")
        return [MPVInfo.kitVersion, mpvVersion].compactMap(\.self).joined(separator: " · ") + " (\(api))"
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "Flick \(short) (\($0))" } ?? "Flick \(short)"
    }

    var body: some View {
        SettingsGroup(L("About")) {
            InfoRow(L("Version"), value: version)
            // Credits: who writes Flick, and whose developer account publishes it on the App Store.
            InfoRow(L("Developed by"), value: "Seoloon")
            InfoRow(L("Published by"), value: "Maxime CHEMIN")
            InfoRow(L("MPVKit"), value: engine)
            InfoRow(L("Display"), value: Self.display)
            #if os(macOS)
            InfoRow(L("Settings"), value: app.store.paths.documentsLocation)
            InfoRow(L("Cache"), value: app.store.paths.images.path)
            #endif
            LinkRow(L("Licences"), action: showLicences)
        }
        .task { mpvVersion = await MPVInfo.mpvVersion() }
    }

    /// The main screen's name and size, as the desktop shows its display.
    static var display: String {
        #if os(macOS)
        guard let screen = NSScreen.main else { return "—" }
        let size = screen.frame.size, scale = screen.backingScaleFactor
        return "\(screen.localizedName) · \(Int(size.width * scale)) × \(Int(size.height * scale))"
        #else
        // The screen of the app's window scene (`UIScreen.main` is deprecated).
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let screen = scenes.first(where: { $0.activationState == .foregroundActive })?.screen ?? scenes.first?.screen else { return "—" }
        let size = screen.bounds.size, scale = screen.scale
        return "\(Int(size.width * scale)) × \(Int(size.height * scale))"
        #endif
    }
}
