import SwiftUI
import FlickCore
import FlickCatalog

/// A person (actor, director…): their TMDB biography, their titles on every
/// server, and what else they are known for. The server's data and TMDB's
/// arrive separately; each part shows as soon as it is ready. Port of
/// `PersonPage.tsx`.
struct PersonView: View {
    @Environment(AppModel.self) private var app
    @Environment(Router.self) private var router
    @Environment(AmbientState.self) private var ambient
    @Environment(\.metrics) private var metrics
    @State private var model: PersonModel

    init(model: PersonModel) { _model = State(initialValue: model) }

    private var language: String {
        PersonText.uiLanguage(app.settings.general.language, system: Locale.preferredLanguages.first)
    }

    var body: some View {
        ZStack {
            if model.ready {
                page
            } else {
                ScreenScroll {
                    VStack(alignment: .leading, spacing: 24) {
                        BackButton()
                        CenteredSpinner()
                    }
                    .padding(.horizontal, metrics.gutter)
                    .padding(.top, metrics.pageTop)
                }
            }
        }
        // The previous title's artwork must not linger; the photo lights the page.
        .onAppear { ambient.reset() }
        // TMDB answers in another language when the setting changes.
        .task(id: language) { await model.load(language: language) }
    }

    private var page: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 8) {
                header
                    .padding(.horizontal, metrics.gutter)
                    .padding(.top, metrics.pageTop)
                    .padding(.bottom, 16)
                if model.items == nil {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: metrics.cardGap) {
                            ForEach(0..<6, id: \.self) { _ in CardPlaceholder(shape: .poster) }
                        }
                        .padding(.top, 24)
                    }
                    .contentMargins(.horizontal, metrics.gutter, for: .scrollContent)
                    .scrollDisabled(true)
                    .scrollIndicators(.hidden)
                } else {
                    ForEach(Array(model.shelves.enumerated()), id: \.element.title) { index, shelf in
                        Shelf(title: shelf.title, items: shelf.items, shape: .poster, index: index)
                    }
                }
                knownFor
                if model.tmdbUsed { attribution }
            }
            .padding(.bottom, 96)
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 24) {
            BackButton()
            FlowLayout(spacing: 32, lineSpacing: 20) {
                PersonPhotoView(candidates: model.photos, name: model.shownName, size: photoSize) { ambient.show(photo: $0) }
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: model.shownName)
                        .font(.system(size: metrics.gutter > 40 ? 44 : 32, weight: .bold))
                        .tracking(-0.6)
                        .accessibilityAddTraits(.isHeader)
                    if let department = model.shown?.department, !department.isEmpty {
                        Text(verbatim: department).font(.system(size: 17)).foregroundStyle(.white.opacity(0.6))
                    }
                    if let line = model.shown.flatMap({ PersonText.lifeLine($0, today: PersonText.today()) }) {
                        Text(verbatim: line).font(.system(size: 15)).foregroundStyle(.white.opacity(0.7))
                    }
                }
                .frame(maxWidth: 768, alignment: .leading)
            }
            if let biography = model.shown?.biography, !biography.isEmpty {
                ClampedText(biography, lines: 5)
                    .font(.system(size: 17)).lineSpacing(5)
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(maxWidth: 768, alignment: .leading)
            }
            if model.needsKey {
                FlowLayout(spacing: 12, lineSpacing: 8) {
                    Text(L("Add a TMDB key in Settings › Metadata for biographies."))
                        .font(.system(size: 14)).foregroundStyle(.white.opacity(0.55))
                    FlickButton(L("Open Settings"), variant: .ghost, size: .sm) { router.go(.settings(section: "metadata")) }
                }
                .frame(maxWidth: 768, alignment: .leading)
            }
            if !model.issues.isEmpty {
                Notice(tone: .warn) { Text(L("Some servers did not answer: \(model.issues.map(\.name).joined(separator: ", "))")) }
                    .frame(maxWidth: 768, alignment: .leading)
            }
        }
    }

    private var photoSize: CGFloat { metrics.gutter > 40 ? 176 : 120 }

    // MARK: Also known for

    @ViewBuilder private var knownFor: some View {
        let known = model.known
        if !known.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(L("Also known for"))
                    .font(.system(size: 21, weight: .semibold))
                    .tracking(-0.4)
                    .padding(.horizontal, metrics.gutter)
                    .accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: metrics.cardGap) {
                        // TMDB numbers movies and series separately: the kind is part of the id.
                        ForEach(known, id: \.self) { KnownForCard(credit: $0) }
                    }
                    .padding(.top, 24)
                    .padding(.bottom, 40)
                }
                .contentMargins(.horizontal, metrics.gutter, for: .scrollContent)
                .scrollIndicators(.hidden)
                .scrollEdgeFade(.horizontal, size: metrics.gutter)
            }
        }
    }

    /// TMDB's terms ask for the logo and this sentence wherever its data shows.
    private var attribution: some View {
        VStack(alignment: .leading, spacing: 10) {
            TMDBLogo(height: 14)
            Text(L("This product uses the TMDB API but is not endorsed or certified by TMDB."))
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
        }
        .padding(.horizontal, metrics.gutter)
    }
}

/// The person's round portrait: the first photo that loads (TMDB's, then
/// the server's), else their initials. Reports the one shown, which lights
/// the page.
private struct PersonPhotoView: View {
    var candidates: [PersonPhoto]
    var name: String
    var size: CGFloat
    var onShown: (PersonPhoto) -> Void

    @Environment(\.imageLoader) private var loader
    @State private var loaded: CGImage?

    var body: some View {
        ZStack {
            Color.white.opacity(0.08)
            if let loaded {
                Image(decorative: loaded, scale: 1).resizable().aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                Text(verbatim: ProfileHelpers.initials(name))
                    .font(.system(size: size * 0.28, weight: .bold))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(.white.opacity(0.1), lineWidth: 1) }
        .shadow(color: .black.opacity(0.6), radius: 24, y: 18)
        .accessibilityHidden(true)
        .task(id: candidates) {
            for photo in candidates {
                let image: CGImage? = switch photo {
                case .tmdb(let path): await TMDBImage.load("h632\(path)", loader: loader)
                case .server(let ref):
                    if let loader { await ArtworkImage.fetch(ref, size: .large, loader: loader) } else { nil }
                }
                guard !Task.isCancelled else { return }
                if let image {
                    withAnimation(.easeIn(duration: 0.25)) { loaded = image }
                    onShown(photo)
                    return
                }
            }
        }
    }
}
