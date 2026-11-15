import Foundation

/// Removes credentials from URLs and strings before they are logged or shown.
/// Port of `redact` in `DESK/crates/net/src/lib.rs`; PINs are credentials too.
public enum Redact {
    private static let tokenKeys = ["api_key=", "X-Plex-Token=", "ApiKey=", "token=", "pin="]
    private static let pinKeys = ["pin="]
    private static let stops: Set<Character> = ["&", " ", "\"", "'"]

    /// Every credential: API keys, Plex tokens and PINs.
    public static func tokens(_ s: String) -> String {
        replacing(keys: tokenKeys, in: s)
    }

    /// PINs only.
    public static func pins(_ s: String) -> String {
        replacing(keys: pinKeys, in: s)
    }

    private static func replacing(keys: [String], in s: String) -> String {
        var out = s
        for key in keys {
            var from = 0
            while from <= out.count {
                let searchStart = out.index(out.startIndex, offsetBy: from)
                // Any casing (`ApiKey=`, `APIKEY=`, `x-plex-token=`): servers and
                // providers do not agree on one; the key's text is kept as written.
                guard let found = out.range(of: key, options: [.literal, .caseInsensitive], range: searchStart..<out.endIndex) else { break }
                let start = found.upperBound
                let end = out[start...].firstIndex(where: { stops.contains($0) }) ?? out.endIndex
                let startOffset = out.distance(from: out.startIndex, to: start)
                out.replaceSubrange(start..<end, with: "***")
                from = startOffset + 3
            }
        }
        return out
    }
}
