#if !os(tvOS)
import SwiftUI
import FlickCore
import FlickServer

/// "Clean" deletes everything, so it asks twice: the first press arms it, and it
/// disarms by itself after 4 s (`Storage` in `Downloads.tsx`).
struct ClearArming: Equatable {
    static let window: Duration = .seconds(4)
    private(set) var armed = false

    /// A press of the button: true when it is the second one (delete now).
    mutating func press() -> Bool {
        if armed {
            armed = false
            return true
        }
        armed = true
        return false
    }

    mutating func disarm() { armed = false }
}

/// Settings › Flick Server › Downloads (`Downloads.tsx`): the queue, the storage and
/// what is on this device. Downloads go through the Flick Server, the one of Watch Together.
struct DownloadsRows: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        DownloadsGroups(service: app.downloads)
    }
}

private struct DownloadsGroups: View {
    var service: DownloadsService?
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var arming = ClearArming()

    private var demo: Bool {
        #if DEBUG
        DownloadsDemo.isOn
        #else
        false
        #endif
    }

    private var items: [DownloadItem] {
        #if DEBUG
        if DownloadsDemo.isOn { return DownloadFormat.sorted(DownloadsDemo.items) }
        #endif
        return DownloadFormat.sorted(service.map { Array($0.items.values) } ?? [])
    }

    var body: some View {
        #if os(iOS)
        @Bindable var app = app
        #endif
        let all = items
        let queue = all.filter { $0.state != .done }
        let library = all.filter { $0.state == .done }
        let used = all.reduce(UInt64(0)) { $0 + ($1.state == .done ? ($1.size ?? 0) : $1.offset) }
        if !(service?.configured ?? demo) {
            Notice(tone: .warn) { Text(L("Downloads go through your Flick Server. Add its invitation link in the Connection tab first.")) }
        } else if service?.forbidden == true {
            Notice(tone: .warn) { Text(DownloadManager.forbidden) }
        }
        SettingsGroup(L("FlickDD · Queue")) {
            if let left = DownloadFormat.totalRemaining(queue) {
                InfoRow(L("Time left for everything"), value: DownloadFormat.eta(left))
            }
            if queue.isEmpty {
                Text(L("Nothing is downloading."))
                    .font(.flick(size: 15))
                    .foregroundStyle(Theme.mutedForeground)
                    .padding(16)
            } else {
                ForEach(queue) { d in
                    QueueRow(d: d,
                             pause: { Task { await service?.pause(d.id) } },
                             resume: { Task { await service?.resume(d.id) } },
                             remove: { Task { await service?.remove(d.id) } })
                }
            }
        } note: {
            Text(L("Files are fetched through your Flick Server, a piece at a time, and resume by themselves after a network drop or a restart. Open a title and use its download button; for a series, every episode is added."))
        }
        if service != nil || demo { storage(used: used) }
        #if os(iOS)
        SettingsGroup {
            ToggleRow(L("Download over cellular"),
                      hint: L("Wi-Fi only by default. A change applies the next time Flick opens."),
                      isOn: $app.settings.downloads.cellular)
        }
        #endif
        SettingsGroup(libraryTitle) {
            if library.isEmpty {
                Text(L("No downloaded titles yet."))
                    .font(.flick(size: 15))
                    .foregroundStyle(Theme.mutedForeground)
                    .padding(16)
            } else {
                ForEach(library) { d in
                    LibraryRow(d: d,
                               play: { router.play(PlayIntent(item: ItemRef(server: LocalLibrary.serverID, key: d.id), lookForPrerolls: false)) },
                               remove: { Task { await service?.remove(d.id) } })
                }
            }
        }
    }

    private var libraryTitle: String {
        #if os(macOS)
        L("Downloaded on this computer")
        #else
        // Adapted: an iPhone or iPad is not a computer.
        L("Downloaded on this device")
        #endif
    }

    private func storage(used: UInt64) -> some View {
        SettingsGroup(L("Storage")) {
            #if os(macOS)
            InfoRow(L("Folder"), value: service?.directory.path(percentEncoded: false) ?? "")
            #endif
            InfoRow(L("Used"), value: DownloadFormat.bytes(used))
            HStack(spacing: 8) {
                #if os(macOS)
                FlickButton(L("Open folder"), icon: "folder", size: .sm) {
                    do { try service?.openFolder() } catch { app.show(errorText(error)) }
                }
                #endif
                FlickButton(arming.armed ? L("Delete everything?") : L("Clean"), icon: "trash", variant: .danger, size: .sm,
                            label: L("Delete all downloads")) {
                    if arming.press() { Task { await service?.clear() } }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .tvFocusSection()
        } note: {
            Text(L("Downloads are kept in Flick's own data folder. Deleting a download frees its space at once."))
        }
        // Cancelled when the button is pressed again (the state changes), like the desktop's effect cleanup.
        .task(id: arming.armed) {
            guard arming.armed else { return }
            try? await Task.sleep(for: ClearArming.window)
            guard !Task.isCancelled else { return }
            arming.disarm()
        }
    }
}

/// A queued, running, paused or failed download.
private struct QueueRow: View {
    var d: DownloadItem
    var pause: () -> Void
    var resume: () -> Void
    var remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.title).font(.flick(size: 15)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                    if let subtitle = d.subtitle {
                        Text(subtitle).font(.flick(size: 14)).foregroundStyle(Theme.mutedForeground).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    if d.state == .active || d.state == .queued {
                        FlickButton(icon: "pause", size: .iconSmall, label: L("Pause"), action: pause)
                    }
                    if d.state == .paused || d.state == .failed {
                        FlickButton(icon: "play", size: .iconSmall, label: d.state == .failed ? L("Try again") : L("Resume"), action: resume)
                    }
                    FlickButton(icon: "xmark", variant: .danger, size: .iconSmall, label: L("Cancel and delete"), action: remove)
                }
                .tvFocusSection()
            }
            ProgressBar(title: d.title, percent: DownloadFormat.percent(d), failed: d.state == .failed)
            Text(DownloadFormat.state(d))
                .font(.flick(size: 14))
                .foregroundStyle(d.state == .failed ? Theme.errorText : Theme.mutedForeground)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}

private struct ProgressBar: View {
    var title: String
    var percent: Int
    var failed: Bool

    var body: some View {
        let value = "\(percent) %"
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule().fill(failed ? Theme.errorText : Color.white)
                    .frame(width: geo.size.width * Double(percent) / 100)
            }
        }
        .frame(height: 6)
        .flickAnimation(.easeOut(duration: 0.3), value: percent)
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

/// A finished download: cover, name, size, play and delete.
private struct LibraryRow: View {
    var d: DownloadItem
    var play: () -> Void
    var remove: () -> Void

    private var line: String {
        [d.subtitle, (d.size ?? 0) > 0 ? DownloadFormat.bytes(d.size ?? 0) : nil]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 16) {
            ArtworkImage(ImageRef(item: ItemRef(server: LocalLibrary.serverID, key: d.id), kind: .poster, tag: "poster"), size: .card)
                .frame(width: 48.ui, height: 72.ui)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(d.title).font(.flick(size: 15)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                Text(line).font(.flick(size: 14)).foregroundStyle(Theme.mutedForeground).lineLimit(1)
                if d.missing {
                    Text(L("The file is no longer there")).font(.flick(size: 14)).foregroundStyle(Theme.errorText)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if !d.missing {
                    FlickButton(L("Play"), icon: "play", iconFilled: true, size: .sm, action: play)
                }
                FlickButton(icon: "trash", variant: .danger, size: .iconSmall, label: L("Delete"), action: remove)
            }
            .tvFocusSection()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

#if DEBUG
/// `-FlickDemoDownloads`: a queue and a library without a server (captures).
enum DownloadsDemo {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-FlickDemoDownloads") }

    static let items: [DownloadItem] = {
        // `-FlickShowcase`: the catalogue's titles, as a download names them, in the sample's states.
        let shown = ShowcaseCatalog.current?.downloadable ?? []
        func make(_ n: Int, _ title: String, _ subtitle: String?, _ state: DownloadState, _ edit: (inout DownloadItem) -> Void = { _ in }) -> DownloadItem {
            let new = n <= shown.count ? DownloadsService.newDownload(shown[n - 1], backend: .jellyfin)
                : NewDownload(backend: .jellyfin, itemID: "demo\(n)", itemRef: "demo:demo\(n)", title: title, subtitle: subtitle, kind: .movie)
            var d = DownloadItem(new, nowMs: Int64(n))
            d.state = state
            edit(&d)
            return d
        }
        let gb: UInt64 = 1 << 30
        return [
            make(1, "The Long Night", "2019", .active) { $0.offset = gb * 18 / 10; $0.size = gb * 9 / 2; $0.speed = 12 << 20 },
            make(2, "Northern Lights", "S01E02 · The Crossing", .queued) { $0.size = gb },
            make(3, "Paper Moon", "1973", .paused) { $0.offset = gb / 2; $0.size = gb },
            make(4, "Blue Hour", "2021", .failed) { $0.error = DownloadManager.forbidden },
            make(5, "Amy's Reel", "2016", .done) { $0.size = gb * 21 / 10 },
            make(6, "Harbour Lights", "2008", .done) { $0.size = gb; $0.missing = true },
        ]
    }()
}
#endif
#endif
