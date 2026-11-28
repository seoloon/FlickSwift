import SwiftUI
import FlickCore

/// Loads one picture for views that show it at its own size or with their
/// own effects (hero, logo). `nil` until loaded, or when there is none.
private struct LoadedArtwork<Content: View>: View {
    var ref: ImageRef?
    var size: ImageSize
    @ViewBuilder var content: (_ image: CGImage?, _ settled: Bool) -> Content
    @Environment(\.imageLoader) private var loader
    @State private var image: CGImage?
    @State private var settled = false

    var body: some View {
        content(image, settled)
            .task(id: ref) {
                image = nil
                settled = false
                if let ref, let loader { image = await ArtworkImage.fetch(ref, size: size, loader: loader) }
                guard !Task.isCancelled else { return }
                settled = true
            }
    }
}

/// Sharp artwork behind a hero, bleeding under the sidebar. It melts into
/// the ambient backdrop at the bottom through a progressive blur, so the
/// shelves below sit on the blurred ambience rather than on a hard edge.
struct HeroBackdrop: View {
    var image: ImageRef?
    @Environment(\.metrics) private var metrics

    var body: some View {
        LoadedArtwork(ref: image, size: .hero) { cg, _ in
            GeometryReader { geo in
                ZStack {
                    if let cg {
                        HeroImage(image: cg, size: geo.size)
                            .id(image)
                            .transition(.opacity.combined(with: .scale(scale: 1.04)))
                    }
                    // Legibility for the title block (bottom-left).
                    LinearGradient(stops: [.init(color: .black.opacity(0.7), location: 0),
                                           .init(color: .black.opacity(0.3), location: 0.38),
                                           .init(color: .clear, location: 0.65)],
                                   startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.clear, .black.opacity(0.4)], startPoint: .center, endPoint: .bottom)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .animation(.timingCurve(0.32, 0.72, 0, 1, duration: 0.9), value: cg.map { ObjectIdentifier($0) })
            }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.55), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
        }
        // Clip to the widened frame first: the padding then moves it under the sidebar.
        .clipped()
        .padding(.leading, -metrics.contentLeft)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// `object-cover` at `center 20%`, with the bottom 40 % blurred
    /// progressively (a blurred copy faded in by a gradient).
    private struct HeroImage: View {
        var image: CGImage
        var size: CGSize

        var body: some View {
            let iw = CGFloat(image.width), ih = CGFloat(image.height)
            let scale = max(size.width / max(iw, 1), size.height / max(ih, 1))
            let (sw, sh) = (iw * scale, ih * scale)
            let picture = Image(decorative: image, scale: 1).resizable()
                .frame(width: sw, height: sh)
                .position(x: size.width / 2, y: (size.height - sh) * 0.2 + sh / 2)
                .frame(width: size.width, height: size.height)
                .clipped()
            picture.overlay {
                picture.blur(radius: 28, opaque: true)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0.6), .init(color: .black, location: 0.95)],
                                         startPoint: .top, endPoint: .bottom))
            }
        }
    }
}

/// Title treatment: the artwork's logo when the server has one, else the
/// title in large type.
struct TitleArt: View {
    var item: MediaItem
    private var title: String { item.episode?.seriesTitle ?? item.title }

    var body: some View {
        if let logo = item.images.logo {
            LoadedArtwork(ref: logo, size: .large) { cg, settled in
                if let cg {
                    GeometryReader { geo in
                        Image(decorative: cg, scale: 1).resizable().aspectRatio(contentMode: .fit)
                            .frame(maxWidth: min(544.ui, geo.size.width * 0.7), maxHeight: 160.ui, alignment: .bottomLeading)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                            .shadow(color: .black.opacity(0.5), radius: 12, y: 6)
                    }
                    .frame(height: 160.ui)
                    .accessibilityElement()
                    .accessibilityLabel(title)
                    .accessibilityAddTraits(.isHeader)
                } else {
                    // Reserve the title's place while the logo loads; it
                    // shows if the logo cannot be had.
                    TitleText(title: title).opacity(settled ? 1 : 0)
                }
            }
        } else {
            TitleText(title: title)
        }
    }

    private struct TitleText: View {
        var title: String
        var body: some View {
            Text(title)
                .font(.flick(size: 56, weight: .bold))
                .tracking(-1.2)
                .lineLimit(3)
                .frame(maxWidth: 768.ui, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// The facts line under a hero title: episode, genres, year, runtime, end
/// time, rating.
struct MetaLine<Extra: View>: View {
    var item: MediaItem
    var now: Date
    var extra: Extra

    init(item: MediaItem, now: Date = Date(), @ViewBuilder extra: () -> Extra = { EmptyView() }) {
        self.item = item
        self.now = now
        self.extra = extra()
    }

    static func parts(_ item: MediaItem, now: Date) -> [String] {
        var parts: [String] = []
        if item.episode != nil { parts.append("\(Format.episodeLabel(item)) · \(item.title)") }
        if !item.genres.isEmpty { parts.append(item.genres.prefix(2).joined(separator: ", ")) }
        if let year = item.year { parts.append(String(year)) }
        if let runtime = item.runtimeMs, runtime > 0 {
            parts.append(Format.runtime(ms: runtime))
            // Resuming ends sooner than starting over: the Play button resumes.
            if item.kind == .movie || item.kind == .episode {
                parts.append(L("Ends at \(Format.endTime(leftMs: runtime - item.user.positionMs, now: now))"))
            }
        }
        return parts
    }

    var body: some View {
        // The layout drops a separator that would start or end a line.
        FactsLayout(spacing: 10, lineSpacing: 8) {
            let parts = Self.parts(item, now: now)
            ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                if i > 0 {
                    Text(verbatim: "·").foregroundStyle(.white.opacity(0.35))
                        .accessibilityHidden(true)
                        .layoutValue(key: IsSeparator.self, value: true)
                }
                Text(part)
            }
            if let rating = item.officialRating { Pill(rating) }
            extra
        }
        .font(.flick(size: 15, weight: .medium))
        .foregroundStyle(.white.opacity(0.8))
    }
}

private struct IsSeparator: LayoutValueKey { static let defaultValue = false }

/// A flow of facts: a child marked `IsSeparator` is placed only between the
/// fact before it and the one after it on the same line, so a line never
/// starts or ends with one.
struct FactsLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    private struct Arranged {
        var items: [(index: Int, x: CGFloat, line: Int)] = []
        var dropped: [Int] = []
        var lineHeights: [CGFloat] = []
        var width: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> Arranged {
        var out = Arranged(lineHeights: [0])
        var x: CGFloat = 0
        var pending: Int?
        func newLine() { out.lineHeights.append(0); x = 0 }
        for (i, view) in subviews.enumerated() {
            if view[IsSeparator.self] { pending = i; continue }
            let w = view.sizeThatFits(.unspecified).width
            let h = view.sizeThatFits(.unspecified).height
            let first = x == 0
            if let sep = pending, !first {
                let sepW = subviews[sep].sizeThatFits(.unspecified).width
                if x + spacing + sepW + spacing + w <= width {
                    out.items.append((sep, x + spacing, out.lineHeights.count - 1))
                    x += spacing + sepW
                } else {
                    out.dropped.append(sep)
                    newLine()
                }
            } else if let sep = pending { out.dropped.append(sep) }
            else if !first, x + spacing + w > width { newLine() }
            pending = nil
            let at = x == 0 ? 0 : x + spacing
            out.items.append((i, at, out.lineHeights.count - 1))
            x = at + w
            out.width = max(out.width, x)
            out.lineHeights[out.lineHeights.count - 1] = max(out.lineHeights[out.lineHeights.count - 1], h)
        }
        if let sep = pending { out.dropped.append(sep) }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let a = arrange(subviews, width: proposal.width ?? .infinity)
        let height = a.lineHeights.reduce(0, +) + lineSpacing * CGFloat(max(0, a.lineHeights.count - 1))
        return CGSize(width: proposal.width ?? a.width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let a = arrange(subviews, width: bounds.width)
        var tops: [CGFloat] = []
        var y = bounds.minY
        for h in a.lineHeights { tops.append(y); y += h + lineSpacing }
        for item in a.items {
            let size = subviews[item.index].sizeThatFits(.unspecified)
            let h = a.lineHeights[item.line]
            subviews[item.index].place(at: CGPoint(x: bounds.minX + item.x, y: tops[item.line] + (h - size.height) / 2), proposal: ProposedViewSize(size))
        }
        // A separator with no place stays out of sight.
        for i in a.dropped { subviews[i].place(at: CGPoint(x: -100_000, y: -100_000), proposal: .zero) }
    }
}

/// Wraps its children like inline text (`flex-wrap`), vertically centred per line.
struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat
    /// Each line centred (`justify-center`) instead of starting on the left.
    var centered = false

    /// A child at its own size; one wider than a whole line (a long lead
    /// text) gets the line's width and wraps inside it instead of overflowing.
    private func size(_ view: LayoutSubview, width: CGFloat) -> CGSize {
        let ideal = view.sizeThatFits(.unspecified)
        guard width.isFinite, ideal.width > width else { return ideal }
        return view.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    private func lines(_ subviews: Subviews, width: CGFloat) -> [(range: Range<Int>, height: CGFloat, width: CGFloat)] {
        var out: [(Range<Int>, CGFloat, CGFloat)] = []
        var start = 0, x: CGFloat = 0, height: CGFloat = 0
        for (i, view) in subviews.enumerated() {
            let size = size(view, width: width)
            if i > start, x + spacing + size.width > width {
                out.append((start..<i, height, x))
                start = i
                x = 0
                height = 0
            }
            x += (i > start ? spacing : 0) + size.width
            height = max(height, size.height)
        }
        if start < subviews.count { out.append((start..<subviews.count, height, x)) }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let lines = lines(subviews, width: width)
        let height = lines.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, lines.count - 1))
        return CGSize(width: proposal.width ?? lines.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews, width: bounds.width) {
            var x = bounds.minX + (centered ? max(0, (bounds.width - line.width) / 2) : 0)
            for i in line.range {
                let size = size(subviews[i], width: bounds.width)
                subviews[i].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + lineSpacing
        }
    }
}

#Preview {
    let item = MediaItem(id: ItemRef(server: ServerID(), key: "1"), kind: .movie, title: "Dune: Part Two", year: 2024,
                         runtimeMs: 166 * 60_000, officialRating: "PG-13", genres: ["Science Fiction", "Adventure", "Drama"],
                         user: UserState(positionMs: 40 * 60_000))
    ZStack(alignment: .bottomLeading) {
        HeroBackdrop(image: nil)
        VStack(alignment: .leading, spacing: 16) {
            TitleArt(item: item)
            MetaLine(item: item) { Pill("4K", tone: .strong) }
        }
        .padding(56)
    }
    .frame(width: 1100, height: 620)
    .foregroundStyle(.white)
    .background(Theme.background)
}
