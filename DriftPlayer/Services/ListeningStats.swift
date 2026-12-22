import SwiftUI

/// What was listened to in one year. Stays on the phone (stats.json).
struct YearStats: Codable {
    var seconds: Double = 0
    var plays = 0
    var tracks: [String: TrackStat] = [:]
    var artists: [String: ArtistStat] = [:]
    /// Seconds per day, keyed "MM-dd".
    var days: [String: Double] = [:]
    /// Seconds per hour of the day, 0...23.
    var hours: [Double] = Array(repeating: 0, count: 24)
    /// First day anything was counted, "yyyy-MM-dd".
    var first: String?
}

struct TrackStat: Codable {
    var title: String
    var artist: String
    var artists: [String]
    var album: String?
    var duration: Int?
    var plays = 0
    var seconds: Double = 0

    func track(_ id: String) -> Track {
        Track(id: id, title: title, artist: artist, artists: artists, album: album, duration: duration)
    }
}

struct ArtistStat: Codable {
    var plays = 0
    var seconds: Double = 0
}

/// Counts what plays: seconds really listened (not skipped over) and a play
/// once a song ran for 30 s (or half of a short one).
@MainActor
final class ListeningStats: ObservableObject {
    @Published private(set) var years: [Int: YearStats] = [:]

    private let file: URL
    private var item: UUID?
    private var itemSeconds: Double = 0
    private var itemCounted = false
    private var dirty = false
    private var lastSave = Date.distantPast

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("stats.json")
        if let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([String: YearStats].self, from: data) {
            years = Dictionary(uniqueKeysWithValues: saved.compactMap { k, v in Int(k).map { ($0, v) } })
        }
    }

    /// `seconds` of `track` just played (from the player's clock).
    func listened(_ track: Track, item: UUID, seconds: Double, duration: Double, at date: Date = .now) {
        guard seconds > 0, seconds < 3 else { return }
        if item != self.item {
            self.item = item
            itemSeconds = 0
            itemCounted = false
        }
        let cal = Calendar.current
        let year = cal.component(.year, from: date)
        var y = years[year] ?? YearStats()
        y.seconds += seconds
        y.hours[cal.component(.hour, from: date)] += seconds
        let day = String(format: "%02d-%02d", cal.component(.month, from: date), cal.component(.day, from: date))
        y.days[day, default: 0] += seconds
        if y.first == nil { y.first = String(format: "%04d-", year) + day }

        var t = y.tracks[track.id] ?? TrackStat(title: track.title, artist: track.artist, artists: track.artists,
                                                album: track.album, duration: track.duration)
        t.seconds += seconds
        let names = Self.artists(of: track)
        for name in names { y.artists[name, default: ArtistStat()].seconds += seconds }

        itemSeconds += seconds
        let needed = duration > 0 ? min(30, max(duration * 0.5, 10)) : 30
        if !itemCounted, itemSeconds >= needed {
            itemCounted = true
            y.plays += 1
            t.plays += 1
            for name in names { y.artists[name, default: ArtistStat()].plays += 1 }
        }
        y.tracks[track.id] = t
        years[year] = y
        dirty = true
        if date.timeIntervalSince(lastSave) > 20 { save() }
    }

    /// The same song starts over and may count again.
    func restart() { item = nil }

    func save() {
        guard dirty else { return }
        let out = Dictionary(uniqueKeysWithValues: years.map { (String($0.key), $0.value) })
        if let data = try? JSONEncoder().encode(out) {
            try? data.write(to: file, options: .atomic)
        }
        dirty = false
        lastSave = .now
    }

    /// The saved file as it is, for Admin.
    func exportData() throws -> Data {
        save()
        let out = Dictionary(uniqueKeysWithValues: years.map { (String($0.key), $0.value) })
        return try JSONEncoder().encode(out)
    }

    /// When this phone got Vimmi Music: the app's Documents folder is made
    /// on the first launch. The first counted day if that is earlier.
    var installDate: Date {
        var date = Date.now
        if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
           let made = (try? FileManager.default.attributesOfItem(atPath: docs.path))?[.creationDate] as? Date {
            date = min(date, made)
        }
        for (year, y) in years {
            if let first = y.first, let d = Self.dayFormatter.date(from: first) ?? DateComponents(calendar: .current, year: year, month: 1, day: 1).date {
                date = min(date, d)
            }
        }
        return date
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// A made-up year on these songs, to preview the screens (Admin). Sized to
    /// the time the app has really been on this phone, about 40 min a day.
    func demo(from tracks: [Track], year: Int) -> Recap? {
        var seen = Set<String>()
        let picked = Array(tracks.filter { seen.insert($0.id).inserted }.prefix(12))
        guard !picked.isEmpty else { return nil }
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let yearStart = DateComponents(calendar: cal, year: year, month: 1, day: 1).date ?? today
        let since = max(cal.startOfDay(for: installDate), yearStart)
        let days = max((cal.dateComponents([.day], from: since, to: today).day ?? 0) + 1, 1)
        let minutes = days * 41
        let plays = max(minutes * 10 / 36, picked.count)

        // the top song gets about a tenth of the plays, the rest less and less
        let top = max(plays / 10, 3)
        let songs = picked.enumerated().map { i, t -> Recap.Song in
            let n = max(top - i * max(top / 8, 1), 1)
            return Recap.Song(track: t, plays: n, minutes: n * 7 / 2)
        }
        var byArtist: [String: (plays: Int, minutes: Int)] = [:]
        for song in songs {
            for name in Self.artists(of: song.track) {
                byArtist[name, default: (0, 0)].plays += song.plays
                byArtist[name, default: (0, 0)].minutes += song.minutes
            }
        }
        let artists = byArtist.sorted { $0.value.minutes > $1.value.minutes }.prefix(5).map { name, v in
            Recap.Artist(name: name, plays: v.plays, minutes: v.minutes,
                         cover: songs.first { ListeningStats.artists(of: $0.track).contains(name) }?.id)
        }
        // evenings heavy, a bump at lunch, quiet nights
        let hours = (0..<24).map { h -> Double in
            exp(-pow(Double(h) - 21, 2) / 6) * 5400 + exp(-pow(Double(h) - 12.5, 2) / 3) * 2200 + 120
        }
        let topDay = cal.date(byAdding: .day, value: days * 2 / 3, to: since) ?? today
        return Recap(year: year,
                     minutes: minutes,
                     plays: plays,
                     songs: min(plays, max(picked.count, plays / 3)),
                     artistCount: max(byArtist.count, 1),
                     days: days,
                     songsTop: Array(songs.prefix(5)),
                     allTop: picked,
                     artistsTop: Array(artists),
                     peakHour: 21,
                     hours: hours,
                     topDay: min(topDay, today),
                     topDayMinutes: days == 1 ? minutes : 41 * 5 / 2,
                     isDemo: true)
    }

    func clear() {
        years = [:]
        dirty = true
        save()
    }

    /// Names a song is credited to ("Unknown artist" left out).
    static func artists(of track: Track) -> [String] {
        let names = track.artists.isEmpty ? [track.artist] : track.artists
        return Array(Set(names.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "Unknown artist" })).sorted()
    }

    // MARK: the year in review

    /// The year the review is about: last year in early January, else this year.
    static var recapYear: Int {
        let cal = Calendar.current
        let now = Date.now
        let year = cal.component(.year, from: now)
        return cal.component(.month, from: now) == 1 && cal.component(.day, from: now) <= 15 ? year - 1 : year
    }

    /// The review is pushed on Home from 1 December to 15 January.
    static var recapSeason: Bool {
        let cal = Calendar.current
        let now = Date.now
        let month = cal.component(.month, from: now)
        return month == 12 || (month == 1 && cal.component(.day, from: now) <= 15)
    }

    func recap(_ year: Int) -> Recap? {
        guard let y = years[year], y.plays > 0 else { return nil }
        let tracks = y.tracks.map { id, t in Recap.Song(track: t.track(id), plays: t.plays, minutes: Int(t.seconds / 60)) }
        .filter { $0.plays > 0 }
        .sorted { ($0.plays, $0.minutes) > ($1.plays, $1.minutes) }

        let ranked: [Recap.Artist] = y.artists
            .filter { $0.value.plays > 0 }
            .map { Recap.Artist(name: $0.key, plays: $0.value.plays, minutes: Int($0.value.seconds / 60), cover: nil) }
            .sorted { $0.minutes != $1.minutes ? $0.minutes > $1.minutes : $0.plays > $1.plays }
        var artists = Array(ranked.prefix(5))
        for i in artists.indices {
            let name = artists[i].name
            artists[i].cover = tracks.first { ListeningStats.artists(of: $0.track).contains(name) }?.track.id
        }

        let peak = y.hours.indices.max { y.hours[$0] < y.hours[$1] } ?? 20
        var topDay: (Date, Int)?
        if let (key, secs) = y.days.max(by: { $0.value < $1.value }),
           let date = DateComponents(calendar: .current, year: year,
                                     month: Int(key.prefix(2)), day: Int(key.suffix(2))).date {
            topDay = (date, Int(secs / 60))
        }
        return Recap(year: year,
                     minutes: Int(y.seconds / 60),
                     plays: y.plays,
                     songs: tracks.count,
                     artistCount: y.artists.values.filter { $0.plays > 0 }.count,
                     days: y.days.count,
                     songsTop: Array(tracks.prefix(5)),
                     allTop: tracks.prefix(50).map(\.track),
                     artistsTop: artists,
                     peakHour: peak,
                     hours: y.hours,
                     topDay: topDay?.0,
                     topDayMinutes: topDay?.1 ?? 0)
    }
}

/// Everything the year-in-review screens show.
struct Recap {
    struct Song: Identifiable {
        let track: Track
        let plays: Int
        let minutes: Int
        var id: String { track.id }
    }

    struct Artist: Identifiable {
        let name: String
        let plays: Int
        let minutes: Int
        var cover: String?
        var id: String { name }
    }

    let year: Int
    let minutes: Int
    let plays: Int
    let songs: Int
    let artistCount: Int
    let days: Int
    let songsTop: [Song]
    /// Up to 50 most played songs, for the playlist.
    let allTop: [Track]
    let artistsTop: [Artist]
    let peakHour: Int
    let hours: [Double]
    let topDay: Date?
    let topDayMinutes: Int
    /// Made-up numbers from Admin, marked on every screen.
    var isDemo = false

    /// What kind of listener the busiest hour makes you.
    var persona: (title: String, line: String) {
        switch peakHour {
        case 5..<11: return ("Ranní ptáče", "Nejvíc hraješ ráno, nejčastěji kolem \(peakHour):00.")
        case 11..<17: return ("Odpolední směna", "Hudba ti nejvíc jede přes den, hlavně kolem \(peakHour):00.")
        case 17..<23: return ("Večerní rozjezd", "Večer je tvůj čas, nejvíc kolem \(peakHour):00.")
        default: return ("Noční sova", "Když ostatní spí, ty posloucháš. Nejvíc kolem \(peakHour):00.")
        }
    }
}

/// "1 minuta", "3 minuty", "12 minut".
func minuteCount(_ n: Int) -> String {
    let word: String
    switch n {
    case 1: word = "minuta"
    case 2...4: word = "minuty"
    default: word = "minut"
    }
    return "\(n.formatted()) \(word)"
}

/// "1 přehrání", "3 přehrání" (same in every number).
func playCount(_ n: Int) -> String { "\(n.formatted())× přehráno" }
