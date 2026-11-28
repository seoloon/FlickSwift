import SwiftUI
import FlickCore
import FlickCatalog
import FlickServer

/// Which server an item comes from (port of `lib/servers.ts`). Playback
/// always uses the item's own reference, so its server is the source;
/// `alternates` are the same title on other servers.
enum ServerSources {
    /// The servers of `refs`, in order and without repeats, or nothing when
    /// fewer than two servers are connected and enabled: the source is only
    /// worth showing when there is a choice.
    static func resolve(_ refs: [ItemRef], entries: [ServerEntry]) -> [ServerDescriptor] {
        resolve(refs, servers: entries.filter { $0.connected && !$0.server.disabled }.map(\.server))
    }

    /// `resolve` over the servers that are connected and enabled.
    static func resolve(_ refs: [ItemRef], servers: [ServerDescriptor]) -> [ServerDescriptor] {
        guard servers.count >= 2 else { return [] }
        var out: [ServerDescriptor] = []
        for ref in refs {
            if let s = servers.first(where: { $0.id == ref.server }), !out.contains(where: { $0.id == s.id }) { out.append(s) }
        }
        return out
    }
}

/// Where a title comes from: the provider's logo in its brand colours (a
/// channel badge: content, not chrome) and the server's name. `quiet` for
/// secondary mentions ("Also on").
struct ServerBadge: View {
    var server: ServerDescriptor
    var quiet: Bool = false
    /// Text size; the logo follows it (1.05 em).
    var fontSize: CGFloat = 15

    var body: some View {
        HStack(spacing: 6) {
            ProviderLogo(kind: server.kind, size: (fontSize * 1.05).ui)
            Text(server.name).font(.flick(size: fontSize, weight: .medium)).lineLimit(1).truncationMode(.tail)
        }
        .foregroundStyle(.white.opacity(quiet ? 0.6 : 0.9))
        .help(Text(verbatim: "\(server.name) · \(server.kind.label)"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(server.name), \(server.kind.label)"))
    }
}

/// A title played from the files downloaded on this device (`LocalBadge`).
struct LocalBadge: View {
    var quiet: Bool = false
    var fontSize: CGFloat = 15

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "internaldrive").font(.flick(size: fontSize * 1.05)).accessibilityHidden(true)
            Text(L("Local")).font(.flick(size: fontSize, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(.white.opacity(quiet ? 0.6 : 0.9))
        .help(Text(tooltip))
        .accessibilityElement(children: .combine)
    }

    private var tooltip: String {
        #if os(macOS)
        L("Downloaded on this computer")
        #else
        L("Downloaded on this device")
        #endif
    }
}

extension ItemRef {
    /// The title is one of the downloads (`LocalLibrary`); never on tvOS, which has none.
    var isLocal: Bool {
        #if os(tvOS)
        false
        #else
        server == LocalLibrary.serverID
        #endif
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 16) {
        ServerBadge(server: .preview(name: "Seoflix", kind: .jellyfin))
        ServerBadge(server: .preview(name: "Living room", kind: .plex), quiet: true)
        ServerBadge(server: .preview(name: "Seoflix", kind: .jellyfin), fontSize: 11)
            .padding(.horizontal, 8).padding(.vertical, 2).flickGlass()
    }
    .padding(40)
    .background(Theme.background)
}

extension ServerDescriptor {
    /// Sample server for previews and the demo gallery.
    static func preview(name: String, kind: ProviderKind) -> ServerDescriptor {
        ServerDescriptor(id: ServerID(), kind: kind, name: name, remoteID: name,
                         baseURL: URL(string: "https://example.invalid")!, user: UserProfile(id: "u", name: "Viewer"))
    }
}
