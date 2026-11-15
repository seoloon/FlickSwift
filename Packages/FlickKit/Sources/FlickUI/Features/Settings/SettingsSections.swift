import SwiftUI
import FlickCore

/// The rows of each section, word for word from `Settings.tsx`. Every change
/// goes through `AppModel.settings`, which saves it and applies it at once.
struct SettingsRows: View {
    var section: SettingsSection
    var showLicences: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        switch section {
        case .appearance: AppearanceRows()
        case .network: NetworkRows()
        case .privacy: PrivacyRows()
        case .advanced: AboutRows(showLicences: showLicences)
        case .servers: EmptyView()
        }
    }
}

private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }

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
        SettingsGroup("Look") {
            SliderRow("Artwork colour in background", value: $app.settings.appearance.backgroundIntensity, in: 0...1, step: 0.05, format: percent)
            if showsDensity {
                SelectRow("Density", selection: $app.settings.appearance.density,
                          options: [Choice(.comfortable, "Comfortable"), Choice(.compact, "Compact")])
            }
        } note: {
            Text("The interface stays neutral: colour comes from the artwork you are looking at.")
        }
        SettingsGroup("Motion and effects") {
            SliderRow("Animations", hint: "0 turns motion off. The system's reduced-motion setting always wins.",
                      value: $app.settings.appearance.animationIntensity, in: 0...1, step: 0.25, format: percent)
            ToggleRow("Frosted glass", hint: "Blur behind the sidebar and panels. Costs GPU time on large or 4K screens.",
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
        SettingsGroup("Connection") {
            SliderRow("Parallel requests per server", value: whole(\.network.concurrentRequests), in: 1...16, step: 1)
            SliderRow("Request timeout", value: whole(\.network.timeoutSecs), in: 5...60, step: 1) { "\(Int($0)) s" }
            SelectRow("IP version", selection: $app.settings.network.ipFamily,
                      options: [Choice(.any, "Automatic"), Choice(.v4Only, "IPv4 only"), Choice(.v6Only, "IPv6 only")])
            ToggleRow("Accept self-signed certificates",
                      hint: "For home servers with their own certificate. Applies to every server while enabled.",
                      isOn: $app.settings.network.allowInvalidCertificates)
        } note: {
            Text("Connection changes apply the next time Flick opens.")
        }
        if app.settings.network.allowInvalidCertificates {
            Notice(tone: .warn) { Text("Certificate checks are off. Connections could be intercepted on untrusted networks.") }
        }
        SettingsGroup("Cache") {
            SliderRow("Artwork cache", value: whole(\.cache.imageCacheMib), in: 128...8192, step: 128) {
                String(format: "%.1f GiB", $0 / 1024)
            }
            SliderRow("Details refresh after", value: whole(\.cache.metadataTTLSecs), in: 30...3600, step: 30) {
                "\(Int(($0 / 60).rounded())) min"
            }
            LinkRow("Clear artwork cache") { clear() }
                .disabled(clearing)
        } note: {
            Text("Your servers stay the source of truth. Cached details refresh after the delay below or when you change something.")
        }
    }

    private func clear() {
        clearing = true
        Task {
            let freed = await app.clearArtworkCache()
            clearing = false
            guard let freed else { return }
            app.show("Artwork cache cleared · \(ByteCountFormatter.string(fromByteCount: Int64(freed), countStyle: .file)) freed")
        }
    }
}

// MARK: Notifications & Privacy

private struct PrivacyRows: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        SettingsGroup("Notifications") {
            ToggleRow("Next episode", isOn: $app.settings.notifications.nextEpisode)
            ToggleRow("Server offline", isOn: $app.settings.notifications.serverOffline)
        }
        SettingsGroup("Privacy") {
            ToggleRow("Report progress to servers",
                      hint: "Needed for resume points and watched status on your other devices.",
                      isOn: $app.settings.privacy.reportProgress)
        }
    }
}

// MARK: Advanced › About

private struct AboutRows: View {
    var showLicences: () -> Void
    @Environment(AppModel.self) private var app

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "Flick \(short) (\($0))" } ?? "Flick \(short)"
    }

    var body: some View {
        SettingsGroup("About") {
            InfoRow("Version", value: version)
            InfoRow("Display", value: Self.display)
            #if os(macOS)
            InfoRow("Settings", value: app.store.paths.root.path)
            InfoRow("Cache", value: app.store.paths.images.path)
            #endif
            LinkRow("Licences", action: showLicences)
        }
    }

    /// The main screen's name and size, as the desktop shows its display.
    static var display: String {
        #if os(macOS)
        guard let screen = NSScreen.main else { return "—" }
        let size = screen.frame.size, scale = screen.backingScaleFactor
        return "\(screen.localizedName) · \(Int(size.width * scale)) × \(Int(size.height * scale))"
        #else
        let screen = UIScreen.main
        let size = screen.bounds.size, scale = screen.scale
        return "\(Int(size.width * scale)) × \(Int(size.height * scale))"
        #endif
    }
}
