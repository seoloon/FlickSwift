import Testing
import Foundation
@testable import FlickUI

/// FlickUI's text comes from its own String Catalog (`L`, docs/HANDOFF.md §4).
@Suite struct L10nTests {
    /// `L` reads FlickUI's own bundle (English source; the build emits a table
    /// per translated language only, so English falls back to the key).
    @Test func textComesFromThePackageCatalog() throws {
        #expect(Bundle.module.bundleIdentifier?.contains("FlickUI") == true)
        #expect(Bundle.module.developmentLocalization == "en")
        let catalog = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/FlickUI/Resources/Localizable.xcstrings")
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [String: Any])
        #expect(json["sourceLanguage"] as? String == "en")
        #expect((json["strings"] as? [String: Any])?["Try again"] != nil, "synced from the sources")
        #expect(L("Try again") == "Try again")
        #expect(L("Remove \("Seoflix")?") == "Remove Seoflix?", "interpolations are format arguments")
        #expect(L("Version \(2)") == "Version 2")
    }

    /// A literal handed straight to SwiftUI resolves against the app's bundle,
    /// never FlickUI's catalog: every one goes through `L` (or `verbatim:`).
    @Test func noBareLiteralReachesSwiftUI() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/FlickUI")
        let pattern = try Regex(#"(\bText|\bButton|\bLabel|\bToggle|\bSection|\.accessibilityLabel|\.accessibilityValue|\.accessibilityHint|\.help|\.navigationTitle)\(""#)
        var offenders: [String] = []
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" && !$0.lastPathComponent.hasSuffix("Demo.swift") } ?? []
        #expect(!files.isEmpty)
        for file in files {
            var text = try String(contentsOf: file, encoding: .utf8)
            // Previews and the DEBUG component sample are not shipped.
            if let preview = text.range(of: "\n#Preview") { text = String(text[..<preview.lowerBound]) }
            if file.lastPathComponent == "Shell.swift", let sample = text.range(of: "\n#if DEBUG") { text = String(text[..<sample.lowerBound]) }
            for (n, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            where line.contains(pattern) && !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                offenders.append("\(file.lastPathComponent):\(n + 1)")
            }
        }
        #expect(offenders.isEmpty, "use L(\"…\") or verbatim: \(offenders)")
    }
}
