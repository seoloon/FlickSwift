#if DEBUG
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import FlickCore
import FlickStorage

/// Sample Home for debug builds started with `-FlickDemo`: no server needed.
/// Artwork is generated and written into the image cache, so the carousel,
/// the shelves and the ambience can be looked at as they would be live.
enum HomeDemo {
    static let server = ServerID()

    private static let titles: [(String, String, Int)] = [
        ("Arrival", "Louise Banks leads an elite team of investigators when gigantic spaceships touch down around the world.", 210),
        ("Dune: Part Two", "Paul Atreides unites with Chani and the Fremen while seeking revenge against the conspirators who destroyed his family.", 30),
        ("Her", "In a near future, a lonely writer develops an unlikely relationship with an operating system designed to meet his every need.", 330),
        ("Moon", "Astronaut Sam Bell has a quintessentially personal encounter toward the end of his three-year stint on the Moon.", 250),
        ("Sicario", "An idealistic FBI agent is enlisted by a government task force to aid in the escalating war against drugs at the border.", 15),
        ("Prisoners", "When Keller Dover's daughter and her friend go missing, he takes matters into his own hands as the police pursue multiple leads.", 280),
        ("Annihilation", "A biologist signs up for a dangerous, secret expedition into a mysterious zone where the laws of nature don't apply.", 130),
        ("Ex Machina", "A young programmer is selected to participate in a ground-breaking experiment in synthetic intelligence.", 170),
        ("Gravity", "Two astronauts work together to survive after an accident leaves them stranded in space.", 195),
        ("Blade Runner 2049", "Young Blade Runner K's discovery of a long-buried secret leads him to track down former Blade Runner Rick Deckard.", 25),
    ]

    /// A server's blurhash placeholder, square once decoded whatever the picture's shape.
    static let blurhash = "LEHV6nWB2yk8pyo0adR*.7kCMdnj"

    static func ref(_ i: Int) -> ItemRef { ItemRef(server: server, key: "\(i)") }

    static func images(_ i: Int) -> ImageSet {
        func make(_ kind: ImageKind) -> ImageRef { ImageRef(item: ref(i), kind: kind, tag: "demo", blurhash: Self.blurhash) }
        return ImageSet(poster: make(.poster), backdrop: make(.backdrop), thumb: make(.thumb))
    }

    static func movie(_ i: Int, played: Bool = false, position: Int = 0) -> MediaItem {
        let t = titles[i % titles.count]
        return MediaItem(id: ref(i), kind: .movie, title: t.0, overview: t.1, year: 2010 + i, runtimeMs: (100 + i * 7) * 60_000,
                         officialRating: "PG-13", genres: ["Science Fiction", "Drama"], images: images(i),
                         user: UserState(played: played, positionMs: position))
    }

    private static func episode(_ n: Int) -> MediaItem {
        let i = 100 + n
        return MediaItem(id: ref(i), kind: .episode, title: "Episode \(n)", year: 2022, runtimeMs: 52 * 60_000, genres: ["Drama"], images: images(i),
                         user: UserState(positionMs: n * 420_000),
                         episode: EpisodeInfo(seriesTitle: "Severance", seasonNumber: 2, episodeNumber: n))
    }

    static let rows: [HomeRow] = [
        HomeRow(kind: .continueWatching, title: "Continue Watching",
                items: [movie(3, position: 40 * 60_000)] + (1...5).map(episode)),
        HomeRow(kind: .nextUp, title: "Next Up", items: (6...9).map(episode)),
        HomeRow(kind: .recentlyAdded(library: nil), title: "Recently Added Movies", items: (0..<10).map { movie($0) }),
        HomeRow(kind: .popular, title: "Popular", items: (0..<10).reversed().map { movie($0, played: $0 % 4 == 0) }),
    ]

    static let recommendations: [HomeRow] = [
        HomeRow(kind: .recommended, title: "Because you watched Arrival", items: (4..<10).map { movie($0) }),
    ]

    /// Writes a generated picture for every artwork of the sample into the cache.
    static func seed(_ cache: ImageCache, items: [MediaItem]? = nil) async {
        var items = items
        if let showcase = ShowcaseCatalog.current {
            // `-FlickShowcase`: the catalogue's real artwork; what a screen still
            // shows of the sample (a person's page) keeps its generated pictures.
            await showcase.seed(cache)
            items = (items ?? []).filter { showcase.item($0.id.key) == nil }
        }
        let all = items ?? (rows + recommendations).flatMap(\.items)
        for item in all {
            let hue = Double(titles[(Int(item.id.key) ?? 0) % titles.count].2) / 360
            for ref in [item.images.poster, item.images.backdrop, item.images.thumb].compactMap({ $0 }) {
                // Servers send pictures that are not the card's shape (posters as
                // thumbs, stills as posters, small ones): odd keys do the same here.
                let odd = (Int(item.id.key) ?? 0) % 2 == 1
                let landscape = (ref.kind != .poster) != odd
                guard let data = png(width: landscape ? 960 : (odd ? 200 : 360), height: landscape ? 540 : (odd ? 310 : 540), hue: hue, salt: Int(item.id.key) ?? 0) else { continue }
                for size in ImageSize.allCases { try? await cache.put(cacheKey(ref, size: size), data: data) }
            }
        }
    }

    static func png(width: Int, height: Int, hue: Double, salt: Int) -> Data? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        func color(_ h: Double, _ s: Double, _ b: Double) -> CGColor {
            #if canImport(UIKit)
            UIColor(hue: h.truncatingRemainder(dividingBy: 1), saturation: s, brightness: b, alpha: 1).cgColor
            #else
            NSColor(hue: h.truncatingRemainder(dividingBy: 1), saturation: s, brightness: b, alpha: 1).cgColor
            #endif
        }
        let gradient = CGGradient(colorsSpace: nil, colors: [color(hue, 0.7, 0.95), color(hue + 0.12, 0.8, 0.45), color(hue + 0.3, 0.9, 0.12)] as CFArray, locations: [0, 0.5, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(height)), end: CGPoint(x: CGFloat(width), y: 0), options: [])
        // A few soft discs so the picture has some structure, like a still.
        for k in 0..<5 {
            let r = CGFloat(height) * (0.15 + 0.12 * CGFloat((k + salt) % 3))
            let cx = CGFloat(width) * CGFloat(((k * 37 + salt * 11) % 100)) / 100
            let cy = CGFloat(height) * CGFloat(((k * 53 + salt * 7) % 100)) / 100
            ctx.setFillColor(color(hue + 0.05 * Double(k), 0.5, 1).copy(alpha: 0.18)!)
            ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
        }
        guard let image = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}

/// `HomeView` over the sample, shown once its artwork is in the cache.
struct HomeDemoScreen: View {
    @Environment(AppModel.self) private var app
    @State private var ready = false
    @State private var model = ShowcaseCatalog.current.map { HomeModel(rows: $0.rows, featured: $0.featured, seed: 7) }
        ?? HomeModel(rows: HomeDemo.rows, recommendations: HomeDemo.recommendations, seed: 7)

    var body: some View {
        Group {
            if ready { HomeView(model: model, demo: true) } else { Color.clear }
        }
        .task {
            await HomeDemo.seed(app.imageCache)
            ready = true
        }
    }
}
#endif
