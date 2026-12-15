import Foundation

/// Playlists and Liked Songs, kept on the phone in the same format as
/// drift's `playlists.json` (`{"playlists": {"name": [track, …]}}`), so the
/// file can be imported from and exported to the TUI.
@MainActor
final class LocalLibrary {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private struct File: Codable {
        var playlists: [String: [Track]]
    }

    private var playlists: [String: [Track]] = [:]
    private let path: URL

    init() {
        let dir = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        path = dir.appendingPathComponent("playlists.json")
        if let data = try? Data(contentsOf: path), let file = try? JSONDecoder().decode(File.self, from: data) {
            playlists = file.playlists
        }
    }

    // MARK: reading

    /// Liked Songs first, then the rest by name (drift's order).
    var names: [String] {
        let sorted = playlists.keys.sorted()
        return sorted.contains(likedSongsName) ? [likedSongsName] + sorted.filter { $0 != likedSongsName } : sorted
    }

    func summaries() -> [PlaylistSummary] {
        names.map { name in
            let tracks = playlists[name] ?? []
            return PlaylistSummary(name: name, count: tracks.count, cover: tracks.first?.id)
        }
    }

    func playlist(_ name: String) throws -> PlaylistDetail {
        if name == likedSongsName, playlists[name] == nil {
            return PlaylistDetail(name: name, tracks: [])
        }
        let key = try existing(name)
        return PlaylistDetail(name: key, tracks: playlists[key] ?? [])
    }

    // MARK: writing

    @discardableResult
    func create(_ rawName: String, tracks: [Track]) throws -> PlaylistDetail {
        let name = try checkName(rawName)
        if let key = resolve(name) { throw Failure(message: "Playlist „\(key)“ už existuje.") }
        playlists[name] = dedup(tracks)
        try save()
        return PlaylistDetail(name: name, tracks: playlists[name] ?? [])
    }

    @discardableResult
    func update(_ name: String, rename: String?, tracks: [Track]?) throws -> PlaylistDetail {
        var key = try existing(name)
        if let tracks { playlists[key] = dedup(tracks) }
        if let rename {
            let new = try checkName(rename)
            if new != key {
                if let other = resolve(new), other != key {
                    throw Failure(message: "Playlist „\(other)“ už existuje.")
                }
                playlists[new] = playlists.removeValue(forKey: key) ?? []
                key = new
            }
        }
        try save()
        return PlaylistDetail(name: key, tracks: playlists[key] ?? [])
    }

    func delete(_ name: String) throws {
        playlists[try existing(name)] = nil
        try save()
    }

    @discardableResult
    func add(_ tracks: [Track], to name: String) throws -> PlaylistDetail {
        let key = try existing(name)
        var list = playlists[key] ?? []
        for t in tracks where !list.contains(where: { $0.id == t.id }) { list.append(t) }
        playlists[key] = list
        try save()
        return PlaylistDetail(name: key, tracks: list)
    }

    func remove(_ id: String, from name: String) throws {
        let key = try existing(name)
        playlists[key]?.removeAll { $0.id == id }
        try save()
    }

    func like(_ track: Track) throws {
        var list = playlists[likedSongsName] ?? []
        if !list.contains(where: { $0.id == track.id }) { list.append(track) }
        playlists[likedSongsName] = list
        try save()
    }

    func unlike(_ id: String) throws {
        playlists[likedSongsName]?.removeAll { $0.id == id }
        try save()
    }

    // MARK: drift playlists.json

    func exportData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(File(playlists: playlists))
    }

    /// Merges a drift `playlists.json`: new playlists are added, existing
    /// ones get the songs they don't have yet. Returns how many playlists changed.
    @discardableResult
    func importData(_ data: Data) throws -> Int {
        guard let file = try? JSONDecoder().decode(File.self, from: data) else {
            throw Failure(message: "Tohle není soubor playlists.json z driftu.")
        }
        var changed = 0
        for (name, tracks) in file.playlists {
            let valid = tracks.filter { YTMusic.isValidId($0.id) }
            let key = resolve(name) ?? name
            var list = playlists[key] ?? []
            let before = list.count
            for t in valid where !list.contains(where: { $0.id == t.id }) { list.append(t) }
            if list.count != before || playlists[key] == nil { changed += 1 }
            playlists[key] = list
        }
        try save()
        return changed
    }

    // MARK: helpers

    private func save() throws {
        do {
            try exportData().write(to: path, options: .atomic)
        } catch {
            throw Failure(message: "Playlisty se nepodařilo uložit: \(error.localizedDescription)")
        }
    }

    /// Exact name, else the one case-insensitive match.
    private func resolve(_ name: String) -> String? {
        if playlists[name] != nil { return name }
        let matches = playlists.keys.filter { $0.lowercased() == name.lowercased() }
        return matches.count == 1 ? matches[0] : nil
    }

    private func existing(_ name: String) throws -> String {
        guard let key = resolve(name) else { throw Failure(message: "Playlist „\(playlistTitle(name))“ neexistuje.") }
        return key
    }

    private func checkName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100,
              !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw Failure(message: "Název playlistu musí mít 1–100 běžných znaků.")
        }
        return name
    }

    private func dedup(_ tracks: [Track]) -> [Track] {
        var seen = Set<String>()
        return tracks.filter { YTMusic.isValidId($0.id) && seen.insert($0.id).inserted }
    }
}
