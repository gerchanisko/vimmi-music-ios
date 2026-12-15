import Foundation

/// Name of the playlist drift keeps liked songs in (stays English in
/// playlists.json so the file works with drift; shown as `likedSongsTitle`).
let likedSongsName = "Liked Songs"
let likedSongsTitle = "Oblíbené skladby"

/// What the app shows for a library playlist name.
func playlistTitle(_ name: String) -> String {
    name == likedSongsName ? likedSongsTitle : name
}

/// "1 skladba", "3 skladby", "12 skladeb".
func songCount(_ n: Int) -> String {
    let word: String
    switch n {
    case 1: word = "skladba"
    case 2...4: word = "skladby"
    default: word = "skladeb"
    }
    return "\(n) \(word)"
}

/// A song (`id` is the YouTube video id). Same JSON shape as drift's playlists.json.
struct Track: Codable, Identifiable, Hashable {
    let id: String
    var title: String
    var artist: String
    var artists: [String]
    var album: String?
    var duration: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, artist, artists, album, duration
    }

    init(id: String, title: String, artist: String, artists: [String] = [], album: String? = nil, duration: Int? = nil) {
        self.id = id
        self.title = title
        self.artist = artist
        self.artists = artists
        self.album = album
        self.duration = duration
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        artist = try c.decodeIfPresent(String.self, forKey: .artist) ?? "Unknown artist"
        artists = try c.decodeIfPresent([String].self, forKey: .artists) ?? []
        album = try c.decodeIfPresent(String.self, forKey: .album)
        duration = try c.decodeIfPresent(Int.self, forKey: .duration)
    }

    /// "Artist · Album"
    var subtitle: String {
        [artist, album].compactMap { $0 }.joined(separator: " · ")
    }
}

/// An album (`MPRE…`), playlist (`VL…`) or artist (`UC…`) search result.
struct MediaCollection: Codable, Identifiable, Hashable {
    let browseId: String
    let title: String
    let subtitle: String
    let artist: String
    let thumbnail: String?

    var id: String { browseId }
    var isAlbum: Bool { browseId.hasPrefix("MPRE") }
    var isArtist: Bool { browseId.hasPrefix("UC") }

    var thumbnailURL: URL? { thumbnail.flatMap(URL.init(string:)) }

    /// Google's image CDN resizes on request: ask for a sharp 544px copy.
    var largeThumbnailURL: URL? {
        guard let t = thumbnail else { return nil }
        if t.contains("googleusercontent.com"), let eq = t.lastIndex(of: "=") {
            return URL(string: String(t[..<eq]) + "=w544-h544-l90-rj")
        }
        return URL(string: t)
    }
}

struct SearchResponse: Decodable {
    let tracks: [Track]
    let items: [MediaCollection]
    let next: String?
}

struct PlaylistSummary: Decodable, Identifiable, Hashable {
    let name: String
    let count: Int
    /// Video id of the first song, used as the playlist's cover.
    let cover: String?
    var id: String { name }
    var isLiked: Bool { name == likedSongsName }
}

struct PlaylistDetail: Decodable {
    let name: String
    let tracks: [Track]
}

enum SearchKind: String, CaseIterable, Identifiable {
    case songs, albums, artists, playlists
    var id: Self { self }
    var title: String {
        switch self {
        case .songs: return "Skladby"
        case .albums: return "Alba"
        case .artists: return "Interpreti"
        case .playlists: return "Playlisty"
        }
    }
}
