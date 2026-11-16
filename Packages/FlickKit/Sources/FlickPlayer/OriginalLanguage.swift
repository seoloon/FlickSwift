import FlickCore

/// The language a title was made in, for the audio track choice. Port of
/// `original_language` in `DESK/crates/player/src/session.rs`.
public enum OriginalLanguage {
    /// An episode takes its series': the server rarely knows an episode's
    /// own original language. `nil` when the server does not say (or fails).
    public static func of(_ item: ItemRef, provider: any MediaProvider) async -> String? {
        guard let found = try? await provider.item(item) else { return nil }
        if let language = found.originalLanguage { return language }
        guard let series = found.episode?.series, series != item else { return nil }
        return try? await provider.item(series).originalLanguage
    }
}
