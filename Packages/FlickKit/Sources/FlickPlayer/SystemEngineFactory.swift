import Foundation
import FlickCore
import FlickCapabilities

/// The real engines: `MPVEngine` and `AVPlayerEngine`. The app's
/// `PlayerSession` is built on it (Task 14). The mpv engine's `decoder-list`
/// check reaches the capability report (`CapabilityManager.add(notes:)`).
@MainActor
public struct SystemEngineFactory: EngineFactory {
    private let capabilities: CapabilityManager
    private let fontsDir: URL?
    private let trustAnchors: URL?
    private let settings: @MainActor () -> Settings

    /// `settings` is read when an engine is made: mpv takes its init
    /// options and base properties from it. `trustAnchors`: the bundled
    /// root certificates mpv verifies servers against where it cannot read
    /// the system's (iOS, tvOS; R-F-1).
    public init(capabilities: CapabilityManager, fontsDir: URL? = nil, trustAnchors: URL? = nil, settings: @escaping @MainActor () -> Settings) {
        self.capabilities = capabilities
        self.fontsDir = fontsDir
        self.trustAnchors = trustAnchors
        self.settings = settings
    }

    public func make(_ kind: EngineKind) throws(FlickError) -> any PlayerEngine {
        switch kind {
        case .mpv:
            let capabilities = self.capabilities
            return MPVEngine(settings: settings(), fontsDir: fontsDir, trustAnchors: trustAnchors, capabilityNotes: { notes in
                Task { await capabilities.add(notes: notes) }
            })
        case .native:
            #if os(macOS)
            // The player the AirPlay picker routes (`AirPlayHost`).
            return AVPlayerEngine(settings: settings(), player: AirPlayHost.player)
            #else
            return AVPlayerEngine(settings: settings())
            #endif
        }
    }
}
