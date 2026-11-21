import Foundation

/// TMDB v3 JSON (only the fields Flick uses; the decoder ignores the rest).
/// Port of `DESK/crates/providers/tmdb/src/dto.rs`.
enum TMDBDTO {
    struct Person: Decodable {
        var id: Int
        var name: String
        var biography: String?
        var birthday: String?
        var deathday: String?
        var placeOfBirth: String?
        var knownForDepartment: String?
        var profilePath: String?
        var combinedCredits: Credits?

        enum CodingKeys: String, CodingKey {
            case id, name, biography, birthday, deathday
            case placeOfBirth = "place_of_birth"
            case knownForDepartment = "known_for_department"
            case profilePath = "profile_path"
            case combinedCredits = "combined_credits"
        }
    }

    struct Credits: Decodable {
        var cast: [Credit]
        var crew: [Credit]

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            cast = try c.decodeIfPresent([Credit].self, forKey: .cast) ?? []
            crew = try c.decodeIfPresent([Credit].self, forKey: .crew) ?? []
        }

        enum CodingKeys: String, CodingKey { case cast, crew }
    }

    struct Credit: Decodable {
        var id: Int
        var mediaType: String?
        var title: String?
        var name: String?
        var releaseDate: String?
        var firstAirDate: String?
        var character: String?
        var job: String?
        var posterPath: String?
        var voteCount: Int

        enum CodingKeys: String, CodingKey {
            case id, title, name, character, job
            case mediaType = "media_type"
            case releaseDate = "release_date"
            case firstAirDate = "first_air_date"
            case posterPath = "poster_path"
            case voteCount = "vote_count"
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(Int.self, forKey: .id)
            mediaType = try c.decodeIfPresent(String.self, forKey: .mediaType)
            title = try c.decodeIfPresent(String.self, forKey: .title)
            name = try c.decodeIfPresent(String.self, forKey: .name)
            releaseDate = try c.decodeIfPresent(String.self, forKey: .releaseDate)
            firstAirDate = try c.decodeIfPresent(String.self, forKey: .firstAirDate)
            character = try c.decodeIfPresent(String.self, forKey: .character)
            job = try c.decodeIfPresent(String.self, forKey: .job)
            posterPath = try c.decodeIfPresent(String.self, forKey: .posterPath)
            voteCount = try c.decodeIfPresent(Int.self, forKey: .voteCount) ?? 0
        }
    }

    struct Cast: Decodable {
        var cast: [PersonHit]
        var crew: [PersonHit]

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            cast = try c.decodeIfPresent([PersonHit].self, forKey: .cast) ?? []
            crew = try c.decodeIfPresent([PersonHit].self, forKey: .crew) ?? []
        }

        enum CodingKeys: String, CodingKey { case cast, crew }
    }

    struct Search: Decodable {
        var results: [PersonHit]

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            results = try c.decodeIfPresent([PersonHit].self, forKey: .results) ?? []
        }

        enum CodingKeys: String, CodingKey { case results }
    }

    struct PersonHit: Decodable {
        var id: Int
        var name: String
        var popularity: Double

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(Int.self, forKey: .id)
            name = try c.decode(String.self, forKey: .name)
            popularity = try c.decodeIfPresent(Double.self, forKey: .popularity) ?? 0
        }

        enum CodingKeys: String, CodingKey { case id, name, popularity }
    }
}
