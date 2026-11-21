#if DEBUG
import SwiftUI
import FlickCore
import FlickCatalog
import FlickProviders
import FlickStorage

/// A sample person for debug builds started with `-FlickDemo`
/// (`-FlickDemoPerson` opens it; a cast member of the sample film opens it too).
/// TMDB's pictures are generated and put in the image cache.
enum PersonDemo {
    static let photoPath = "/demo-photo.jpg"

    static let credits: [KnownFor] = [
        KnownFor(kind: .movie, title: "Enchanted", year: 2007, role: "Giselle", poster: "/k0.jpg", tmdbID: "1", voteCount: 9000),
        KnownFor(kind: .movie, title: "Julie & Julia", year: 2009, role: "Julie Powell", poster: "/k1.jpg", tmdbID: "2", voteCount: 4000),
        KnownFor(kind: .movie, title: "American Hustle", year: 2013, role: "Sydney Prosser", poster: "/k2.jpg", tmdbID: "3", voteCount: 8000),
        KnownFor(kind: .movie, title: "Doubt", year: 2008, role: "Sister James", poster: "/k3.jpg", tmdbID: "4", voteCount: 3000),
        KnownFor(kind: .series, title: "Sharp Objects", year: 2018, role: "Camille Preaker", poster: "/k4.jpg", tmdbID: "5", voteCount: 2500),
        KnownFor(kind: .movie, title: "The Fighter", year: 2010, role: "Charlene Fleming", poster: nil, tmdbID: "6", voteCount: 1500),
    ]

    /// Titles of the sample the person is in.
    static var items: [MediaItem] {
        let movies = [0, 6, 7].map { HomeDemo.movie($0) }
        let shows = [4, 5].map { i -> MediaItem in
            var s = HomeDemo.movie(i); s.kind = .series; s.id = HomeDemo.ref(200 + i); s.images = HomeDemo.images(i); return s
        }
        return movies + shows
    }

    static let biography = "Amy Lou Adams (born August 20, 1974) is an American actress. Known for both her comedic and dramatic roles, she has received numerous accolades including two Golden Globe Awards and nominations for six Academy Awards, five BAFTA Awards and a Primetime Emmy Award.\nBorn in Vicenza, Italy, to American parents, Adams was raised in Castle Rock, Colorado. She began her career as a dancer in dinner theatre before moving to Los Angeles, where her first screen roles followed in the late 1990s."

    static var tmdb: PersonDetails {
        PersonDetails(name: "Amy Adams", department: "Acting", biography: biography,
                      birth: CalendarDate("1974-08-20"), birthplace: "Vicenza, Veneto, Italy",
                      photo: .tmdb(path: photoPath), knownFor: credits, tmdb: .used)
    }

    static let source = PersonSource(
        server: { _, name in PersonDetails(name: name, tmdb: .unavailable) },
        details: { _, _, _, _ in tmdb },
        // `-FlickDemoKnownFor`: nothing on the servers, so the "Also known for" shelf sits high.
        items: { _, _ in Aggregated(data: ProcessInfo.processInfo.arguments.contains("-FlickDemoKnownFor") ? [] : items, issues: []) })

    /// Generated pictures for TMDB's photo and posters.
    static func seed(_ cache: ImageCache) async {
        for (i, rest) in (["h632", "w185"].map { "\($0)\(photoPath)" } + credits.compactMap(\.poster).map { "w342\($0)" }).enumerated() {
            guard let url = TMDB.imageURL(rest), let data = HomeDemo.png(width: i >= 2 && i % 2 == 1 ? 540 : 360, height: i >= 2 && i % 2 == 1 ? 300 : 540, hue: Double(i * 47 % 360) / 360, salt: i) else { continue }
            try? await cache.put(tmdbCacheKey(url), data: data)
        }
    }
}

/// `PersonView` over the sample, shown once its pictures are in the cache.
struct PersonDemoScreen: View {
    var id: ItemRef
    var name: String
    var from: ItemRef?
    @Environment(AppModel.self) private var app
    @State private var ready = false

    var body: some View {
        Group {
            if ready { PersonView(model: PersonModel(person: id, name: name, from: from, source: PersonDemo.source)) } else { Color.clear }
        }
        .task {
            await HomeDemo.seed(app.imageCache, items: PersonDemo.items)
            await PersonDemo.seed(app.imageCache)
            ready = true
        }
    }
}
#endif
