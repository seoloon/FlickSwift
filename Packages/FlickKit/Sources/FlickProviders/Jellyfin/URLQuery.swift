import Foundation

extension URL {
    /// This URL with `pairs` appended to its query, percent-encoded so that
    /// `&`, `+`, `=` and spaces in a value stay in the value.
    func appendingQuery(_ pairs: [(String, String)]) -> URL {
        guard !pairs.isEmpty, var parts = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        let added = pairs.map { "\(Self.encode($0.0))=\(Self.encode($0.1))" }.joined(separator: "&")
        parts.percentEncodedQuery = [parts.percentEncodedQuery, added].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "&")
        return parts.url ?? self
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789*-._")

    private static func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? s
    }
}
