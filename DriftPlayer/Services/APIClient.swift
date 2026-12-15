import Foundation

extension Error {
    /// Cancelled requests (a newer search replaced this one) are not worth showing.
    var isCancellation: Bool {
        if self is CancellationError { return true }
        return (self as? URLError)?.code == .cancelled
    }
}

/// Everything the screens need: the catalogue straight from YouTube Music
/// and the library stored on this phone. No server involved.
@MainActor
final class APIClient: ObservableObject {
    let library = LocalLibrary()

    // MARK: catalogue

    func search(_ query: String, kind: SearchKind) async throws -> SearchResponse {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return SearchResponse(tracks: [], items: [], next: nil) }
        switch kind {
        case .songs:
            let page = try await YTMusic.searchSongs(q)
            return SearchResponse(tracks: page.tracks, items: [], next: page.next)
        case .albums:
            return SearchResponse(tracks: [], items: try await YTMusic.searchCollections(q, kind: .album), next: nil)
        case .playlists:
            return SearchResponse(tracks: [], items: try await YTMusic.searchCollections(q, kind: .playlist), next: nil)
        case .artists:
            return SearchResponse(tracks: [], items: try await YTMusic.searchArtists(q), next: nil)
        }
    }

    func searchMore(_ token: String) async throws -> SearchResponse {
        let page = try await YTMusic.searchMore(token)
        return SearchResponse(tracks: page.tracks, items: [], next: page.next)
    }

    func browse(_ item: MediaCollection) async throws -> [Track] {
        item.isAlbum
            ? try await YTMusic.browseTracks(item.browseId, album: item.title, artist: item.artist)
            : try await YTMusic.browseTracks(item.browseId)
    }

    func radio(_ videoId: String) async throws -> [Track] {
        try await YTMusic.radio(videoId)
    }

    func artistTop(_ name: String) async throws -> [Track] {
        try await YTMusic.artistTopSongs(name)
    }

    func importURL(_ url: String) async throws -> [Track] {
        try await YTMusic.importURL(url)
    }

    // MARK: library

    func playlists() async throws -> [PlaylistSummary] {
        library.summaries()
    }

    func playlist(_ name: String) async throws -> PlaylistDetail {
        try library.playlist(name)
    }

    @discardableResult
    func createPlaylist(_ name: String, tracks: [Track] = []) async throws -> PlaylistDetail {
        try library.create(name, tracks: tracks)
    }

    @discardableResult
    func updatePlaylist(_ name: String, rename: String? = nil, tracks: [Track]? = nil) async throws -> PlaylistDetail {
        try library.update(name, rename: rename, tracks: tracks)
    }

    func deletePlaylist(_ name: String) async throws {
        try library.delete(name)
    }

    @discardableResult
    func addTracks(_ tracks: [Track], to name: String) async throws -> PlaylistDetail {
        try library.add(tracks, to: name)
    }

    func removeTrack(_ id: String, from name: String) async throws {
        try library.remove(id, from: name)
    }

    func like(_ track: Track) async throws {
        try library.like(track)
    }

    func unlike(_ id: String) async throws {
        try library.unlike(id)
    }
}
