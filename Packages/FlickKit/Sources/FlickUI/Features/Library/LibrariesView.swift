import SwiftUI
import FlickCore
import FlickCatalog

extension LibraryKind {
    /// The desktop's `kindLabel`.
    var label: String {
        switch self {
        case .movies: L("Movies")
        case .shows: L("TV Shows")
        case .music: L("Music")
        case .photos: L("Photos")
        case .musicVideos: L("Music Videos")
        case .homeVideos: L("Home Videos")
        case .mixed: L("Mixed")
        case .liveTV: L("Live TV")
        case .other: L("Other")
        }
    }

    /// The titles a library of this kind holds, for the grid's query.
    var itemKinds: [ItemKind] {
        switch self {
        case .movies: [.movie]
        case .shows: [.series]
        default: []
        }
    }
}

/// Libraries grouped by server, optionally only Movies or TV Shows. Port of
/// `Libraries.tsx`. With one matching library, that library's grid is shown
/// straight away (the desktop redirects to it).
struct LibrariesView: View {
    var kind: LibraryKind?
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @State private var result: Aggregated<[ServerLibraries]>?

    /// Debug sample: shown without any server.
    private let demo: Bool

    init(kind: LibraryKind?, demo: Aggregated<[ServerLibraries]>? = nil) {
        self.kind = kind
        self._result = State(initialValue: demo)
        self.demo = demo != nil
    }

    /// Servers that have a library of `kind` (all of them when `nil`), with only those libraries.
    nonisolated static func groups(_ all: [ServerLibraries], kind: LibraryKind?) -> [ServerLibraries] {
        all.map { ServerLibraries(server: $0.server, libraries: $0.libraries.filter { kind == nil || $0.kind == kind }) }
            .filter { !$0.libraries.isEmpty }
    }

    private var title: String { kind?.label ?? L("Libraries") }

    var body: some View {
        let groups = result.map { Self.groups($0.data, kind: kind) } ?? []
        Group {
            if kind != nil, groups.count == 1, groups[0].libraries.count == 1, let only = groups[0].libraries.first {
                LibraryRoute(library: only, demo: demo).id(only.id)
            } else {
                page(groups)
            }
        }
        .task(id: app.librariesKey) {
            guard !demo, app.ready else { return }
            let found = await app.catalog.libraries()
            if !Task.isCancelled { result = found }
        }
    }

    @Environment(\.metrics) private var metrics

    private func page(_ groups: [ServerLibraries]) -> some View {
        Page {
            PageHeader(title)
            if let result {
                if !result.issues.isEmpty {
                    Notice(tone: .warn) { Text(result.issues.map { "\($0.name): \($0.error)" }.joined(separator: " · ")) }
                }
                if groups.isEmpty {
                    Text(L("No libraries yet. Connect a server in Servers.")).foregroundStyle(Theme.mutedForeground)
                }
                ForEach(groups, id: \.server.id) { group in
                    VStack(alignment: .leading, spacing: 16) {
                        if groups.count > 1 || kind == nil {
                            Text(group.server.name).font(.flick(size: 21, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 304.ui), spacing: metrics.cardGap)], spacing: metrics.cardGap) {
                            ForEach(group.libraries, id: \.id) { lib in
                                LibraryTile(library: lib) { router.go(.library(lib.id)) }
                            }
                        }
                    }
                }
            } else {
                CenteredSpinner()
            }
        }
    }
}

/// One library: artwork (or a quiet glyph on glass) under a gradient, its name and kind.
private struct LibraryTile: View {
    var library: Library
    var open: () -> Void
    @Environment(\.metrics) private var metrics

    var body: some View {
        Button(action: open) {
            FlickFocusHover { focused, hovering in
                face(lifted: (focused || hovering) && CardFocusTV.drawn)
                    .tvCardFocus(focused: focused, shape: RoundedRectangle(cornerRadius: metrics.radius2XL, style: .continuous))
                    .scaleEffect(CardFocusTV.drawn ? (focused ? 1.07 : hovering ? 1.03 : 1) : 1)
                    .flickAnimation(Motion.focus, value: focused || hovering)
            }
        }
        .buttonStyle(FlickPressStyle(pressedScale: 0.97))
        .flickFocusable(activate: open)
        .remembersRemoteFocus()
        .accessibilityLabel(Text(verbatim: "\(library.name), \(library.kind.label)"))
    }

    private func face(lifted: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: metrics.radius2XL, style: .continuous)
        return Color.clear
            .aspectRatio(16.0 / 9, contentMode: .fit)
            .overlay {
                if let image = library.image {
                    ArtworkImage(image, size: .large)
                } else {
                    Color.clear.flickGlass(in: shape).overlay {
                        Image(systemName: library.kind == .movies ? "movieclapper" : library.kind == .shows ? "tv" : "square.grid.2x2")
                            .font(.flick(size: 52, weight: .light)).foregroundStyle(.white.opacity(0.25)).offset(y: -16)
                    }
                }
            }
            .overlay { LinearGradient(stops: [.init(color: .black.opacity(0.75), location: 0), .init(color: .black.opacity(0.1), location: 0.6)],
                                      startPoint: .bottom, endPoint: .top) }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(library.name).font(.flick(size: 20, weight: .bold)).tracking(-0.3)
                    Text(library.kind.label + (library.itemCount.map { " · " + L("\($0) titles") } ?? ""))
                        .font(.flick(size: 14)).foregroundStyle(.white.opacity(0.7))
                }
                .lineLimit(1)
                .foregroundStyle(.white)
                .padding(.horizontal, 20).padding(.bottom, 16)
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white.opacity(lifted ? 0.85 : 0.06), lineWidth: lifted ? 2.ui : 1) }
            .shadow(color: .black.opacity(lifted ? 0.85 : 0.6), radius: lifted ? 30 : 15, y: lifted ? 20 : 8)
            .contentShape(shape)
    }
}

/// Finds a library by id: among those already known, else by asking the
/// servers. `nil` only when no server has it.
enum LibraryResolver {
    enum Outcome: Equatable {
        case found(Library)
        /// The servers answered and none has it.
        case missing
        /// Servers failed and the library is not among the ones that answered.
        case unreachable(String)
    }

    static func resolve(_ id: ItemRef, known: [ServerLibraries], catalog: Catalog) async -> Outcome {
        if let found = find(id, in: known) { return .found(found) }
        let answer = await catalog.libraries()
        if let found = find(id, in: answer.data) { return .found(found) }
        if answer.issues.isEmpty { return .missing }
        return .unreachable(answer.issues.map { "\($0.name): \($0.error)" }.joined(separator: " · "))
    }

    static func find(_ id: ItemRef, in all: [ServerLibraries]) -> Library? {
        all.lazy.flatMap(\.libraries).first { $0.id == id }
    }
}

/// The grid of the library a route (or a lone Movies / TV Shows library) opens.
struct LibraryRoute: View {
    var library: Library
    var demo = false
    @Environment(AppModel.self) private var app

    var body: some View {
        #if DEBUG
        if demo {
            LibraryDemoGrid(library: library)
        } else {
            live
        }
        #else
        live
        #endif
    }

    private var live: some View {
        LibraryGridView(model: LibraryGridModel(catalog: app.catalog, library: library.id, kinds: library.kind.itemKinds), name: library.name)
    }
}
