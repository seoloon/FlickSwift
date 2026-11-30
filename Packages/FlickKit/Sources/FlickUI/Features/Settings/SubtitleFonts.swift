import Foundation
import CoreText
import FlickCore
import FlickPlayer
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Subtitle fonts. Port of `DESK/ui/src/lib/fonts.ts` and of the desktop's
/// `FontRow` (D17).
///
/// mpv (libass) resolves a family through CoreText, as SwiftUI does: a
/// family the preview can draw is one libass finds. The four faces the app
/// ships (`Resources/Fonts`, given to mpv as `sub-fonts-dir`) are always
/// offered; macOS adds the installed families among the desktop's
/// candidates; iOS and tvOS, whose installed fonts are the system's, add
/// Helvetica Neue, the default.
enum SubtitleFonts {
    /// `BUNDLED`: shipped with the app, with their OFL licences beside them.
    static let bundled = ["Inter", "Roboto", "Montserrat", "Poppins"]

    /// `CANDIDATES`: clean sans faces that read well over video.
    static let candidates = [
        "Arial",
        // Not bare "Helvetica": Windows aliases it to Arial, so it would show twice.
        "Helvetica Neue",
        "SF Pro Display",
        "Segoe UI",
        "Open Sans",
        "Noto Sans",
        "Source Sans 3",
        "Lato",
        "Avenir Next",
        "Verdana",
        "Tahoma",
        "Trebuchet MS",
        "Calibri",
        "Bahnschrift",
        "DejaVu Sans",
        "Liberation Sans",
        "Ubuntu",
        "Georgia",
    ]

    /// What an empty setting means (`defaultSubtitleFont`, mirrors mpv's).
    static var defaultFont: String { MPVOptions.defaultSubtitleFont }

    /// The folder of the bundled faces: mpv's `sub-fonts-dir`.
    static var directory: URL? {
        Bundle.module.url(forResource: "Fonts", withExtension: nil)
    }

    /// Makes the bundled faces drawable by this process (the preview), once.
    /// In the background (CoreText's font manager is thread-safe): not before
    /// the first frame, and long done when the preview, deep in Settings, shows.
    @MainActor static func registerBundled() {
        guard !registered, let directory else { return }
        registered = true
        Task.detached(priority: .utility) {
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for url in files where url.pathExtension.lowercased() == "ttf" {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    @MainActor private static var registered = false

    /// The families offered, in order (`installedSubtitleFonts`, D17):
    /// the bundled ones, then on macOS the installed candidates, elsewhere
    /// Helvetica Neue.
    static func families(os: OSKind, installed: Set<String>) -> [String] {
        switch os {
        case .macOS: bundled + candidates.filter { !bundled.contains($0) && installed.contains($0) }
        default: bundled + [defaultFont]
        }
    }

    /// The font families installed here.
    static var installedFamilies: Set<String> {
        #if os(macOS)
        Set(NSFontManager.shared.availableFontFamilies)
        #else
        Set(UIFont.familyNames)
        #endif
    }

    /// `FontRow`'s options: Automatic (the default family), the families
    /// but the default, and a family typed in the settings file.
    static func options(families: [String], current: String) -> [Choice<String>] {
        let fallback = defaultFont
        var options = [Choice("", L("Automatic (\(fallback))"))]
        options += families.filter { $0 != fallback }.map { Choice($0, $0) }
        if !current.isEmpty && !families.contains(current) && current != fallback {
            options.append(Choice(current, current))
        }
        return options
    }
}
