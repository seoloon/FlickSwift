import Foundation
import FlickCore

extension URL {
    /// Joins a relative API path to a server base URL that may itself carry a
    /// path prefix (reverse proxies: `https://host/jellyfin/`). Port of `join`.
    public func joining(_ path: String) -> URL {
        var base = self
        // `URL.path` drops a trailing slash, `URLComponents.path` keeps it.
        if var parts = URLComponents(url: base, resolvingAgainstBaseURL: false), !parts.path.hasSuffix("/") {
            parts.path += "/"
            base = parts.url ?? base
        }
        var relative = Substring(path)
        while relative.hasPrefix("/") { relative = relative.dropFirst() }
        if let joined = URL(string: String(relative), relativeTo: base)?.absoluteURL { return joined }
        return base.appending(path: String(relative))
    }
}
