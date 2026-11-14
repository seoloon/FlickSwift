import Foundation

/// Text rules shared across modules.
public enum TextRules {
    /// Matching key for a person's name: case, accents and spacing ignored.
    public static func normalizeName(_ name: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in name.decomposedStringWithCompatibilityMapping.unicodeScalars where !isCombiningMark(scalar) {
            scalars.append(scalar)
        }
        return String(scalars).lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Any mark (General_Category M): what the desktop's `is_combining_mark` drops.
    private static func isCombiningMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: true
        default: false
        }
    }

    /// The server's own spelling of `wanted` among its `genres` (case, accents
    /// and spacing ignored), so "science fiction" finds "Science Fiction".
    public static func findGenre(_ wanted: String, in genres: [String]) -> String? {
        let key = normalizeName(wanted)
        return genres.first { normalizeName($0) == key }
    }

    /// The language a title was made in, as far as the server's own metadata
    /// tells: the script of its original title (kana → Japanese, hangul →
    /// Korean, …), else the language of its first production country. `nil`
    /// when that does not settle it (a Latin title from a multilingual country).
    public static func guessOriginalLanguage(_ originalTitle: String?, countries: [String]) -> String? {
        let firstCountry = countries.first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        func country(_ names: [String]) -> Bool {
            firstCountry.map(names.contains) ?? false
        }
        if let title = originalTitle {
            var han = false
            var other: String?
            for scalar in title.unicodeScalars {
                switch scalar.value {
                case 0x3040...0x30FF, 0x31F0...0x31FF: return "ja"
                case 0xAC00...0xD7AF, 0x1100...0x11FF: return "ko"
                case 0x3400...0x4DBF, 0x4E00...0x9FFF: han = true
                case 0x0400...0x04FF where other == nil: other = country(["ukraine"]) ? "uk" : "ru"
                case 0x0E00...0x0E7F: other = other ?? "th"
                case 0x0600...0x06FF: other = other ?? "ar"
                case 0x0590...0x05FF: other = other ?? "he"
                case 0x0370...0x03FF: other = other ?? "el"
                case 0x0900...0x097F: other = other ?? "hi"
                default: break
                }
            }
            if han {
                return country(["japan", "jp"]) ? "ja" : "zh"
            }
            if let other {
                return other
            }
        }
        return countryLanguages.first { country($0.names) }?.language
    }

    private static let countryLanguages: [(names: [String], language: String)] = [
        (["japan", "jp"], "ja"),
        (["south korea", "korea", "kr"], "ko"),
        (["china", "taiwan", "hong kong", "cn", "tw", "hk"], "zh"),
        (["united states of america", "united states", "usa", "us", "united kingdom", "uk", "gb", "australia", "new zealand", "ireland"], "en"),
        (["france", "fr"], "fr"),
        (["germany", "de"], "de"),
        (["spain", "mexico", "argentina", "es", "mx", "ar"], "es"),
        (["italy", "it"], "it"),
        (["russia", "ru"], "ru"),
        (["brazil", "portugal", "br", "pt"], "pt"),
        (["thailand", "th"], "th"),
        (["sweden", "se"], "sv"),
        (["denmark", "dk"], "da"),
        (["norway", "no"], "no"),
        (["finland", "fi"], "fi"),
        (["netherlands", "nl"], "nl"),
        (["poland", "pl"], "pl"),
        (["turkey", "tr"], "tr"),
        (["ukraine", "ua"], "uk"),
        (["greece", "gr"], "el"),
        (["israel", "il"], "he"),
        (["india", "in"], "hi"),
    ]
}
