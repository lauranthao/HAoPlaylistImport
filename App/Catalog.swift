import Foundation

/// Public catalog data for 推荐歌单 and 搜索: Apple
/// Marketing Tools charts (real most-played lists per
/// storefront) and the public iTunes search/lookup for
/// songs, albums and artists. Playlist search is not
/// offered by the public interface and MusicKit catalog
/// search needs a developer token a self-signed install
/// does not have, so the UI says that instead of faking
/// playlist results.
struct CatalogAlbum: Identifiable {
    var id: String
    var title: String
    var artist: String
    var coverURL: URL?
    var year: Int = 0
}

struct CatalogArtist: Identifiable {
    var id: String
    var name: String
    var genre: String
}

enum Catalog {
    static let regions: [(code: String, name: String)] = [
        ("US", "美区"), ("TW", "台区"), ("HK", "港区"),
        ("CN", "国区"), ("JP", "日区"), ("SG", "新加坡"),
    ]

    /// Most-played songs chart for a storefront.
    static func chartSongs(country: String) async throws -> [LibrarySong] {
        let items = try await chart(country: country, kind: "songs")
        return items.compactMap { item in
            let id = Net.str(item["id"])
            guard !id.isEmpty else { return nil }
            return LibrarySong(
                id: "chart-\(id)", title: Net.str(item["name"]),
                artist: Net.str(item["artistName"]), album: "",
                duration: 0, storeID: id,
                coverURL: cover(Net.str(item["artworkUrl100"])))
        }
    }

    /// Most-played albums chart for a storefront.
    static func chartAlbums(country: String) async throws -> [CatalogAlbum] {
        let items = try await chart(country: country, kind: "albums")
        return items.compactMap { item in
            let id = Net.str(item["id"])
            guard !id.isEmpty else { return nil }
            return CatalogAlbum(
                id: id, title: Net.str(item["name"]),
                artist: Net.str(item["artistName"]),
                coverURL: cover(Net.str(item["artworkUrl100"])),
                year: Int(Net.str(item["releaseDate"]).prefix(4)) ?? 0)
        }
    }

    private static func chart(country: String,
                              kind: String) async throws -> [[String: Any]] {
        let url = URL(string:
            "https://rss.applemarketingtools.com/api/v2/\(country.lowercased())/music/most-played/50/\(kind).json")!
        let data = try await Net.data(url)
        guard let root = (try? JSONSerialization.jsonObject(with: data))
                as? [String: Any],
              let feed = root["feed"] as? [String: Any]
        else { throw ImportError.message("榜单暂时读不到，稍后再试") }
        return Net.list(feed["results"])
    }

    static func searchAlbums(_ term: String,
                             country: String) async throws -> [CatalogAlbum] {
        let results = try await search(term, entity: "album", country: country)
        return results.compactMap { item in
            let id = Net.str(item["collectionId"])
            guard !id.isEmpty else { return nil }
            return CatalogAlbum(
                id: id, title: Net.str(item["collectionName"]),
                artist: Net.str(item["artistName"]),
                coverURL: cover(Net.str(item["artworkUrl100"])),
                year: Int(Net.str(item["releaseDate"]).prefix(4)) ?? 0)
        }
    }

    static func searchArtists(_ term: String,
                              country: String) async throws -> [CatalogArtist] {
        let results = try await search(term, entity: "musicArtist",
                                       country: country)
        return results.compactMap { item in
            let id = Net.str(item["artistId"])
            guard !id.isEmpty else { return nil }
            return CatalogArtist(
                id: id, name: Net.str(item["artistName"]),
                genre: Net.str(item["primaryGenreName"]))
        }
    }

    /// Tracks of an album (lookup by collection id).
    static func albumTracks(_ album: CatalogAlbum,
                            country: String) async throws -> [LibrarySong] {
        let results = try await lookup(id: album.id, entity: "song",
                                       country: country)
        return results.compactMap { song(from: $0) }
    }

    /// Top songs of an artist (lookup by artist id).
    static func artistSongs(_ artist: CatalogArtist,
                            country: String) async throws -> [LibrarySong] {
        let results = try await lookup(id: artist.id, entity: "song",
                                       country: country, limit: 50)
        return results.compactMap { song(from: $0) }
    }

    static func artistAlbums(_ artist: CatalogArtist,
                             country: String) async throws -> [CatalogAlbum] {
        let results = try await lookup(id: artist.id, entity: "album",
                                       country: country, limit: 50)
        return results.compactMap { item in
            let id = Net.str(item["collectionId"])
            guard !id.isEmpty, Net.str(item["wrapperType"]) == "collection"
            else { return nil }
            return CatalogAlbum(
                id: id, title: Net.str(item["collectionName"]),
                artist: Net.str(item["artistName"]),
                coverURL: cover(Net.str(item["artworkUrl100"])),
                year: Int(Net.str(item["releaseDate"]).prefix(4)) ?? 0)
        }
    }

    private static func song(from item: [String: Any]) -> LibrarySong? {
        let id = Net.str(item["trackId"])
        guard !id.isEmpty, Net.str(item["kind"]) == "song" else { return nil }
        return LibrarySong(
            id: "cat-\(id)", title: Net.str(item["trackName"]),
            artist: Net.str(item["artistName"]),
            album: Net.str(item["collectionName"]),
            duration: TimeInterval(Net.int(item["trackTimeMillis"])) / 1000,
            storeID: id,
            coverURL: cover(Net.str(item["artworkUrl100"])),
            genre: Net.str(item["primaryGenreName"]),
            year: Int(Net.str(item["releaseDate"]).prefix(4)) ?? 0)
    }

    private static func search(_ term: String, entity: String,
                               country: String) async throws -> [[String: Any]] {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: "50"),
            URLQueryItem(name: "country", value: country),
        ]
        let data = try await Net.data(components.url!)
        guard let root = (try? JSONSerialization.jsonObject(with: data))
                as? [String: Any] else { return [] }
        return Net.list(root["results"])
    }

    private static func lookup(id: String, entity: String,
                               country: String,
                               limit: Int = 200) async throws -> [[String: Any]] {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "entity", value: entity),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "country", value: country),
        ]
        let data = try await Net.data(components.url!)
        guard let root = (try? JSONSerialization.jsonObject(with: data))
                as? [String: Any] else { return [] }
        return Net.list(root["results"])
    }

    /// 100px artwork URL -> 600px.
    static func cover(_ raw: String) -> URL? {
        guard !raw.isEmpty else { return nil }
        return URL(string: raw.replacingOccurrences(
            of: "100x100", with: "600x600"))
    }
}
