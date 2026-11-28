import SwiftUI
import FlickCore
import FlickCatalog

/// One connection in Settings › Servers (`ServerCard` of `Servers.tsx`).
struct ServerRow: View {
    var entry: ServerEntry
    var onToggle: @MainActor (Bool) -> Void
    var onRemove: () -> Void

    @Environment(\.metrics) private var metrics

    private var server: ServerDescriptor { entry.server }
    private var off: Bool { server.disabled }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 24) {
                identity
                Spacer(minLength: 0)
                controls
            }
            VStack(alignment: .leading, spacing: 16) {
                identity
                HStack(spacing: 16) {
                    status
                    Spacer(minLength: 0)
                    switchAndRemove
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .flickGlass(in: RoundedRectangle(cornerRadius: metrics.radius3XL, style: .continuous))
        // Its switch and Remove sit at the far right: down from the add buttons still reaches them.
        .tvFocusSection()
        .accessibilityElement(children: .contain)
    }

    private var identity: some View {
        HStack(spacing: 16) {
            ProviderLogo(kind: server.kind, size: 28.ui)
                .frame(width: 56.ui, height: 56.ui)
                .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: metrics.radius2XL * 0.7, style: .continuous))
                .opacity(off ? 0.45 : 1)
                .grayscale(off ? 1 : 0)
            VStack(alignment: .leading, spacing: 4) {
                Text(server.name).font(.flick(size: 20, weight: .semibold)).lineLimit(1)
                Text(subtitle).font(.flick(size: 14)).foregroundStyle(Theme.mutedForeground).lineLimit(2)
                Text(server.baseURL.absoluteString)
                    .font(.flick(size: 12, design: .monospaced)).foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1).truncationMode(.middle)
            }
            .opacity(off ? 0.5 : 1)
        }
        .animation(.easeInOut(duration: 0.35), value: off)
    }

    /// "Jellyfin 10.10.3 · signed in as kid (administrator)".
    private var subtitle: String {
        let kind = [server.kind.label, server.version].compactMap { $0 }.joined(separator: " ")
        return L("\(kind) · signed in as \(server.user.name)\(server.user.isAdmin ? " (administrator)" : "")")
    }

    private var controls: some View {
        HStack(spacing: 24) {
            status
            switchAndRemove
        }
    }

    private var switchAndRemove: some View {
        HStack(spacing: 16) {
            FlickSwitch(isOn: Binding(get: { !off }, set: onToggle), label: off ? L("Turn on \(server.name)") : L("Turn off \(server.name)"))
            FlickButton(L("Remove"), icon: "trash", variant: .danger, size: .sm, action: onRemove)
                .remembersRemoteFocus()
        }
    }

    @ViewBuilder private var status: some View {
        if off {
            Pill(L("Off"))
        } else if !entry.connected {
            Pill(L("Sign in again"), tone: .warn)
        } else {
            StatusPill(status: entry.status)
        }
    }
}

/// Online with its latency, or what to do about it.
struct StatusPill: View {
    var status: ServerStatus?

    var body: some View {
        switch status {
        case nil:
            Pill(L("Checking…"))
        case .online(let latency, _):
            HStack(spacing: 8) {
                Circle().fill(Color(.sRGB, red: 0.204, green: 0.827, blue: 0.6))
                    .frame(width: 8, height: 8)
                    .shadow(color: Color(.sRGB, red: 0.204, green: 0.827, blue: 0.6).opacity(0.8), radius: 5)
                Text(L("Online · \(latency) ms")).font(.flick(size: 14)).foregroundStyle(.white.opacity(0.8))
            }
            .fixedSize()
        case .unauthorized:
            Pill(L("Sign in again"), tone: .warn)
        case .unreachable:
            Pill(L("Unreachable"), tone: .warn)
        }
    }
}

#Preview {
    VStack(spacing: 16) {
        ServerRow(entry: ServerEntry(server: .preview(name: "Seoflix", kind: .jellyfin), connected: true, status: .online(latencyMs: 24, url: URL(string: "https://x.test")!)), onToggle: { _ in }, onRemove: {})
        ServerRow(entry: ServerEntry(server: .preview(name: "Living room", kind: .plex), connected: true, status: .unreachable(error: "timeout")), onToggle: { _ in }, onRemove: {})
    }
    .padding(40)
    .background(Theme.background)
}
