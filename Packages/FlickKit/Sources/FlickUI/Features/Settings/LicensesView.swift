import SwiftUI

/// The licences Flick ships under and with: its own (MPL-2.0), GRDB's, the
/// playback engine's (MPVKit, LGPL build: mpv, FFmpeg and the libraries
/// linked with them), the bundled subtitle fonts' and the bundled root
/// certificates' (Mozilla's, MPL-2.0), as text files of
/// FlickUI (`Resources/Licenses`; the fonts' sit beside them in
/// `Resources/Fonts`). A licence text shared by several components shows
/// once, under the components it covers; a text not available offline is
/// named with its SPDX id and where to read it. No file name says "GPL":
/// Flick.app is checked for `*GPL*` files (LGPL MPVKit only).
struct LicensesView: View {
    struct Entry: Identifiable {
        var title: String
        /// SPDX id, then what it covers.
        var note: String
        /// The text in the bundle (`Licenses/<file>.txt`, or `Fonts/…`).
        var file: String?
        /// Where the full text lives, when it is not (all) bundled.
        var source: String?
        var id: String { title }
    }

    static var entries: [Entry] {
        [
            Entry(title: "Flick", note: "MPL-2.0", file: "MPL-2.0"),
            Entry(title: "GRDB.swift", note: L("MIT licence"), file: "GRDB-MIT"),
            Entry(title: "swift-sodium", note: L("ISC · Argon2id hashing of profile PINs"), file: "swift-sodium"),
            Entry(title: "libsodium", note: L("ISC · the library behind swift-sodium"), file: "libsodium"),
            Entry(title: "MPVKit", note: L("LGPL-3.0 · MPVKit's LGPL build; also Nettle and GMP (LGPL-3.0-or-later)"), file: "LesserGeneralPublic-3.0"),
            Entry(title: L("GNU Lesser General Public License 2.1"),
                  note: L("LGPL-2.1-or-later · mpv, FFmpeg, libplacebo, libbluray, GnuTLS, FriBidi"), file: "LesserGeneralPublic-2.1"),
            Entry(title: "mpv", note: L("LGPL-2.1-or-later in this build · mpv's copyright notice"), file: "mpv"),
            Entry(title: "FFmpeg", note: L("LGPL-2.1-or-later in this build · FFmpeg's licence notice"), file: "FFmpeg"),
            Entry(title: L("Apache License 2.0"), note: L("Apache-2.0 · MoltenVK, shaderc, OpenSSL"), file: "Apache-2.0"),
            Entry(title: "libass", note: "ISC", file: "libass"),
            Entry(title: "dav1d", note: "BSD-2-Clause", file: "dav1d"),
            Entry(title: "FreeType",
                  note: L("FTL, used under the FreeType License · Portions of this software are copyright © The FreeType Project (www.freetype.org). All rights reserved."),
                  file: "FreeType", source: "https://gitlab.freedesktop.org/freetype/freetype/-/blob/master/docs/FTL.TXT"),
            Entry(title: "HarfBuzz", note: "MIT", file: "HarfBuzz"),
            Entry(title: "Little CMS", note: "MIT", file: "LittleCMS"),
            Entry(title: "LuaJIT", note: "MIT", file: "LuaJIT"),
            Entry(title: "uchardet", note: "MPL-1.1", file: "uchardet"),
            Entry(title: "libunibreak", note: "Zlib", file: "libunibreak"),
            Entry(title: "libdovi", note: "MIT", source: "https://github.com/quietvoid/dovi_tool"),
            Entry(title: "uavs3d", note: L("Licence of the project"), source: "https://github.com/uavs3/uavs3d"),
            Entry(title: L("Mozilla CA certificates"),
                  note: L("MPL-2.0 · the root certificates mpv checks servers against on iOS and tvOS (curl's extract of Mozilla's certdata.txt); the licence text is Flick's, above"),
                  source: "https://curl.se/docs/caextract.html"),
        ] + SubtitleFonts.bundled.map { family in
            Entry(title: family, note: L("OFL-1.1 · subtitle font"), file: "Fonts/OFL-\(family.lowercased())")
        }
    }

    /// A bundled text, `nil` when missing.
    static func load(_ file: String) -> String? {
        let parts = file.split(separator: "/", maxSplits: 1).map(String.init)
        let (folder, name) = parts.count == 2 ? (parts[0], parts[1]) : ("Licenses", parts[0])
        let url = Bundle.module.url(forResource: name, withExtension: "txt", subdirectory: folder)
        return url.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    var body: some View {
        ForEach(Self.entries) { entry in
            SettingsGroup(entry.title) {
                if let file = entry.file {
                    let text = Self.load(file) ?? L("The licence text could not be loaded.")
                    #if os(tvOS)
                    // The remote only scrolls to what takes focus: one stop per paragraph.
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(text.components(separatedBy: "\n\n").enumerated()), id: \.offset) { _, paragraph in
                            Text(verbatim: paragraph)
                                .font(.flick(size: 12, design: .monospaced))
                                .lineSpacing(3)
                                .foregroundStyle(.white.opacity(0.85))
                                .readableLine()
                        }
                    }
                    .padding(16)
                    #else
                    Text(text)
                        .font(.flick(size: 12, design: .monospaced))
                        .lineSpacing(3)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .textSelection(.enabled)
                    #endif
                }
                if let source = entry.source {
                    InfoRow(entry.file == nil ? L("Licence text") : L("Full text"), value: source)
                        .readableLine()
                }
            } note: {
                Text(entry.note)
            }
        }
    }
}
