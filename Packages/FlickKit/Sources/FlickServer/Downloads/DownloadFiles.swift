#if !os(tvOS)
import Foundation

/// File names and the partial file. Port of `DESK/crates/flickdd/src/files.rs`.
public enum DownloadFiles {
    /// A name that is safe on every OS: no path separators, no characters
    /// Windows refuses, no reserved device names, never empty.
    public static func sanitize(_ name: String) -> String {
        let refused: Set<Unicode.Scalar> = ["<", ">", ":", "\"", "/", "\\", "|", "?", "*"]
        var cleaned = String.UnicodeScalarView()
        for c in name.unicodeScalars {
            cleaned.append(c.properties.generalCategory == .control || refused.contains(c) ? "_" : c)
        }
        let trimmed = String(cleaned)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // 150 characters as Rust counts them (Unicode scalars).
        var out = String(String.UnicodeScalarView(trimmed.unicodeScalars.prefix(150)))
        if out.isEmpty { out = "download" }
        let stem = out.utf8.prefix { $0 != UInt8(ascii: ".") }.map { (0x61...0x7A).contains($0) ? $0 - 0x20 : $0 }
        let upper = String(decoding: stem, as: UTF8.self)
        let reserved = ["CON", "PRN", "AUX", "NUL"].contains(upper)
            || (stem.count == 4 && (upper.hasPrefix("COM") || upper.hasPrefix("LPT")) && (0x30...0x39).contains(stem[3]))
        return reserved ? "_\(out)" : out
    }

    /// Containers a downloaded file may keep. The name comes from the server and the
    /// finished file is opened by the system: anything else must never keep its extension.
    public static let mediaExtensions: Set<String> = ["mkv", "mp4", "m4v", "avi", "mov", "webm", "ts", "m2ts", "wmv", "flv", "mpg", "mpeg"]

    public static func isMediaExtension(_ name: String) -> Bool {
        // Like Rust's `Path::extension`: a leading dot alone is not an extension.
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        return mediaExtensions.contains(name[name.index(after: dot)...].lowercased())
    }

    /// A safe name for a downloaded video: sanitized, and ending in a known video
    /// container (`.mkv` is appended when the server's extension is missing or not one).
    public static func mediaFilename(_ name: String) -> String {
        let name = sanitize(name)
        return isMediaExtension(name) ? name : "\(name).mkv"
    }

    /// `dir/name`, or `dir/name (2).ext`, `(3)`…: the first one that does not exist.
    public static func uniqueURL(in dir: URL, name: String) -> URL {
        let name = sanitize(name)
        let first = dir.appending(component: name)
        guard exists(first) else { return first }
        let (stem, ext): (Substring, Substring)
        if let dot = name.lastIndex(of: "."), dot != name.startIndex {
            (stem, ext) = (name[..<dot], name[dot...])
        } else {
            (stem, ext) = (name[...], "")
        }
        var n = 2
        while true {
            let next = dir.appending(component: "\(stem) (\(n))\(ext)")
            if !exists(next) { return next }
            n += 1
        }
    }

    /// Opens the partial file positioned at `offset`, dropping whatever lies beyond:
    /// bytes past the saved offset were never accounted for.
    public static func open(_ url: URL, at offset: UInt64) throws -> FileHandle {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // `createFile` replaces an existing file: only when there is none.
        if !exists(url), !FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: nil) {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url])
        }
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: offset)
        try handle.seek(toOffset: offset)
        return handle
    }

    /// Size of a file, 0 when it does not exist.
    public static func size(of url: URL) -> UInt64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
        return (attributes?[.size] as? NSNumber)?.uint64Value ?? 0
    }

    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }
}
#endif
