import SwiftUI
import FlickCore
import FlickCatalog

/// Home: the featured carousel, then the server's shelves, then what to
/// watch next. Port of `Home` in `Home.tsx`.
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @Environment(AmbientState.self) private var ambient
    @State private var model: HomeModel

    /// Debug sample: shown without any server.
    private let demo: Bool

    init(model: HomeModel, demo: Bool = false) {
        _model = State(initialValue: model)
        self.demo = demo
    }

    var body: some View {
        Group {
            if app.servers.isEmpty && !demo {
                ScreenScroll { noServers }
            } else if !model.loaded {
                HomeSkeleton()
            } else if model.rows.isEmpty && model.recommendations.isEmpty && !model.issues.isEmpty {
                ScreenScroll { loadFailed }
            } else {
                content
            }
        }
        // Reloads when the servers change and after a toggle (Home stays alive under a title's page).
        .task(id: app.homeKey) {
            guard app.ready else { return }
            #if os(tvOS)
            let generation = app.homeGeneration
            #endif
            await model.load()
            #if os(tvOS)
            // The sample never reaches the real Top Shelf.
            if !demo, !Task.isCancelled { await app.homeLoaded(model.rows, generation: generation) }
            #endif
        }
        #if os(iOS)
        // `refreshable` reaches the ScrollView inside `ScreenScroll` through the environment.
        .refreshable { await model.load() }
        #endif
        // Seed the ambience with the first featured title.
        .onChange(of: model.loaded, initial: true) { _, loaded in
            if loaded, let first = model.featured.first ?? model.rows.first?.items.first { ambient.show(first) }
        }
    }

    @ViewBuilder private var content: some View {
        #if os(tvOS)
        HomeTV(model: model, showIssues: app.settings.notifications.serverOffline)
        #else
        desktopContent
        #endif
    }

    private var desktopContent: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 0) {
                if model.featured.isEmpty {
                    Color.clear.frame(height: metrics.pageTop)
                } else {
                    Featured(items: model.featured)
                }
                if !model.issues.isEmpty, app.settings.notifications.serverOffline {
                    Notice(tone: .warn) { Text(model.issues.map { "\($0.name): \($0.error)" }.joined(separator: " · ")) }
                        .padding(.horizontal, metrics.gutter)
                        .padding(.bottom, 16)
                }
                if model.rows.isEmpty && model.recommendations.isEmpty { nothingYet }
                VStack(alignment: .leading, spacing: 8) {
                    let all = model.rows + model.recommendations
                    ForEach(Array(all.enumerated()), id: \.offset) { i, row in
                        Shelf(title: row.title, items: row.items, shape: Self.shape(of: row), index: i)
                    }
                }
            }
            .padding(.bottom, 96)
        }
        // The artwork bleeds under the status bar.
        .contentBleedsUnderTop(!model.featured.isEmpty)
    }

    @Environment(\.metrics) private var metrics

    /// Resume rows show what is playing as 16:9; the rest are posters.
    static func shape(of row: HomeRow) -> MediaCard.Shape {
        HomeModel.isResume(row) ? .thumb : .poster
    }

    private var noServers: some View {
        EmptyState(L("Connect a server to start"),
                   icon: { FlickMark().frame(height: 64).shadow(color: .white.opacity(0.18), radius: 20, y: 12) },
                   message: { Text(L("Flick plays your Jellyfin and Plex libraries. Add as many servers as you like; they appear here as one collection.")) },
                   actions: { FlickButton(L("Add a server"), icon: "plus", variant: .primary, size: .lg) { router.go(.settings(section: "servers")) } })
            .padding(.top, metrics.pageTop)
    }

    private var loadFailed: some View {
        EmptyState(L("Could not load Home"),
                   message: { Text(model.issues.map { "\($0.name): \($0.error)" }.joined(separator: " · ")) },
                   actions: { FlickButton(L("Try again"), icon: "arrow.clockwise", variant: .primary) { Task { await model.load() } } })
            .padding(.top, metrics.pageTop)
    }

    private var nothingYet: some View {
        EmptyState(L("Nothing here yet"),
                   message: { Text(L("Your servers have nothing to show on Home. Add something to a library and it appears here.")) })
    }
}

/// Placeholder while the first answer is on its way.
private struct HomeSkeleton: View {
    @Environment(\.metrics) private var metrics
    @Environment(\.animationIntensity) private var intensity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.onScreen) private var onScreen
    @State private var dim = false

    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            VStack(alignment: .leading, spacing: 20) {
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 24).frame(width: 384, height: 64)
                Capsule().frame(width: 288, height: 16)
                HStack(spacing: 12) {
                    Capsule().frame(width: 144, height: 52)
                    Capsule().frame(width: 128, height: 52).opacity(0.75)
                }
            }
            .padding(.horizontal, metrics.gutter)
            .padding(.bottom, 64)
            .frame(maxWidth: .infinity, minHeight: metrics.heroMinHeight, alignment: .leading)
            HStack(spacing: metrics.cardGap) {
                ForEach(0..<7, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: metrics.radiusXL, style: .continuous)
                        .aspectRatio(16.0 / 9, contentMode: .fit)
                        .frame(width: metrics.thumbWidth)
                }
            }
            .padding(.horizontal, metrics.gutter)
            // Overflows (clipped) instead of making the macOS window seven cards wide.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white.opacity(dim ? 0.04 : 0.08))
        .clipped()
        // Pulses only on a page that shows (`onScreen`), from the start each time.
        .task(id: onScreen) {
            guard onScreen, intensity > 0, !reduceMotion else { return withTransaction(Transaction(animation: nil)) { dim = false } }
            withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { dim = true }
        }
        .accessibilityElement()
        .accessibilityLabel(L("Loading"))
        .accessibilityAddTraits(.updatesFrequently)
    }
}
