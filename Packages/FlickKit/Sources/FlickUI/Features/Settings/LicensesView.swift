import SwiftUI

/// The licences Flick ships under and with: its own (MPL-2.0) and GRDB's (MIT),
/// bundled as text files of FlickUI.
struct LicensesView: View {
    private static let entries: [(title: String, note: String, file: String)] = [
        ("Flick", "Mozilla Public License 2.0", "MPL-2.0"),
        ("GRDB.swift", L("MIT licence"), "GRDB-MIT"),
    ]

    static func text(_ file: String) -> String {
        let url = Bundle.module.url(forResource: file, withExtension: "txt", subdirectory: "Licenses")
            ?? Bundle.module.url(forResource: file, withExtension: "txt")
        return url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? L("The licence text could not be loaded.")
    }

    var body: some View {
        ForEach(Self.entries, id: \.file) { entry in
            SettingsGroup(entry.title) {
                Text(Self.text(entry.file))
                    .font(.system(size: 12, design: .monospaced))
                    .lineSpacing(3)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    #if !os(tvOS)
                    .textSelection(.enabled)
                    #endif
            } note: {
                Text(entry.note)
            }
        }
    }
}
