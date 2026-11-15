/// Mapping between provider stream indexes and mpv track ids. Port of
/// `DESK/crates/player/src/tracks.rs`.
///
/// Providers identify streams by container index (ffprobe order); mpv numbers
/// tracks per type from 1 and exposes the container index as `ff-index`.
/// External subtitles are matched by the URL they were added with.
public enum MPVTracks {
    /// Tracks of mpv's `track-list`. Entries of an unknown type, or without an
    /// id, are skipped.
    public static func parse(_ node: MPVNode) -> [Track] {
        (node.asArray ?? []).compactMap { t -> Track? in
            guard let kind = t["type"]?.asString.flatMap(TrackType.init(rawValue:)), let id = t["id"]?.asInt else {
                return nil
            }
            let external = t["external"]?.asBool ?? false
            func flag(_ k: String) -> Bool { t[k]?.asBool ?? false }
            func text(_ k: String) -> String? { t[k]?.asString }
            return Track(
                kind: kind,
                engineID: id,
                streamIndex: external ? nil : t["ff-index"]?.asInt,
                externalURL: external ? text("external-filename") : nil,
                title: text("title"),
                language: text("lang"),
                codec: text("codec"),
                channels: t["demux-channel-count"]?.asInt,
                default: flag("default"),
                forced: flag("forced"),
                selected: flag("selected"),
                width: t["demux-w"]?.asInt,
                height: t["demux-h"]?.asInt
            )
        }
    }

    /// The mpv id for a provider stream index (embedded) or an external URL
    /// (which wins when both are given).
    public static func engineID(in tracks: [Track], kind: TrackType, streamIndex: Int?, externalURL: String?) -> Int? {
        tracks.first { t in
            guard t.kind == kind else { return false }
            if let externalURL { return t.externalURL == externalURL }
            if let streamIndex { return t.streamIndex == streamIndex }
            return false
        }?.engineID
    }
}
