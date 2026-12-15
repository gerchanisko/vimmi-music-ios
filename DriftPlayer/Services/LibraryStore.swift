import Foundation

/// Playlists and likes stored on the phone, shared by every screen.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var playlists: [PlaylistSummary] = []
    @Published private(set) var likedIDs: Set<String> = []
    /// Bumped after every change so open playlist screens know to reload.
    @Published private(set) var version = 0
    @Published var lastError: String?

    private let api: APIClient

    init(api: APIClient) {
        self.api = api
    }

    /// Playlists the user made (Liked Songs is shown separately).
    var userPlaylists: [PlaylistSummary] { playlists.filter { !$0.isLiked } }

    func isLiked(_ id: String) -> Bool { likedIDs.contains(id) }

    func refresh() async {
        do {
            async let lists = api.playlists()
            async let liked = api.playlist(likedSongsName)
            playlists = try await lists
            likedIDs = Set(try await liked.tracks.map(\.id))
            version += 1
        } catch {
            if !error.isCancellation { lastError = error.localizedDescription }
        }
    }

    func toggleLike(_ track: Track) async {
        let liked = isLiked(track.id)
        // optimistic: flip now, undo if saving fails
        if liked { likedIDs.remove(track.id) } else { likedIDs.insert(track.id) }
        do {
            if liked { try await api.unlike(track.id) } else { try await api.like(track) }
            await refresh()
        } catch {
            if liked { likedIDs.insert(track.id) } else { likedIDs.remove(track.id) }
            lastError = error.localizedDescription
        }
    }

    @discardableResult
    func create(_ name: String, tracks: [Track] = []) async -> Bool {
        do {
            try await api.createPlaylist(name, tracks: tracks)
            await refresh()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func delete(_ name: String) async {
        do {
            try await api.deletePlaylist(name)
            await refresh()
        } catch {
            lastError = error.localizedDescription
        }
    }

    @discardableResult
    func add(_ tracks: [Track], to name: String) async -> Bool {
        do {
            if name == likedSongsName {
                for track in tracks where !isLiked(track.id) {
                    try await api.like(track)
                }
            } else {
                try await api.addTracks(tracks, to: name)
            }
            await refresh()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Call after editing a playlist directly through the API.
    func changed() async {
        await refresh()
    }
}

/// Songs played on this phone, newest first (feeds Home).
@MainActor
final class RecentsStore: ObservableObject {
    @Published private(set) var tracks: [Track] = []
    private static let key = "recentTracks"
    private static let limit = 30

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([Track].self, from: data) {
            tracks = saved
        }
    }

    func add(_ track: Track) {
        tracks.removeAll { $0.id == track.id }
        tracks.insert(track, at: 0)
        if tracks.count > Self.limit { tracks.removeLast(tracks.count - Self.limit) }
        if let data = try? JSONEncoder().encode(tracks) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
