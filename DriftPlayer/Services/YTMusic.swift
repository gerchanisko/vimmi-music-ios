import Foundation

/// Talks to YouTube Music's InnerTube API straight from the phone. A Swift
/// port of drift's `ytmusic.rs`, so results look the same as in the TUI.
enum YTMusic {
    enum Failure: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self {
            case .message(let m): return m
            }
        }
    }

    struct Page {
        var tracks: [Track]
        var next: String?
    }

    enum Kind { case album, playlist }

    private static let search = "https://music.youtube.com/youtubei/v1/search?prettyPrint=false"
    private static let browse = "https://music.youtube.com/youtubei/v1/browse?prettyPrint=false"
    private static let next = "https://music.youtube.com/youtubei/v1/next?prettyPrint=false"
    private static let songsFilter = "EgWKAQIIAWoMEA4QChADEAQQCRAF"
    private static let albumsFilter = "EgWKAQIYAWoMEA4QChADEAQQCRAF"
    private static let playlistsFilter = "Eg-KAQwIABAAGAAgACgBMABqChAEEAMQCRAFEAo%3D"
    private static let artistsFilter = "EgWKAQIgAWoMEA4QChADEAQQCRAF"
    private static let radioTarget = 50
    private static let radioPages = 4
    private static let userAgent = "Mozilla/5.0 (X11; Linux x86_64; rv:128.0) Gecko/20100101 Firefox/128.0"

    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()

    // MARK: catalogue

    static func searchSongs(_ query: String) async throws -> Page {
        let v = try await post(search, ["query": query, "params": songsFilter])
        return page(from: v)
    }

    static func searchMore(_ token: String) async throws -> Page {
        page(from: try await post(continuation(search, token), [:]))
    }

    static func searchCollections(_ query: String, kind: Kind) async throws -> [MediaCollection] {
        let params = kind == .album ? albumsFilter : playlistsFilter
        return parseCollections(try await post(search, ["query": query, "params": params]), kind: kind)
    }

    static func searchArtists(_ query: String) async throws -> [MediaCollection] {
        parseArtists(try await post(search, ["query": query, "params": artistsFilter]))
    }

    /// `MPREb_…` is an album, `VL…` a playlist (every page of it).
    static func browseTracks(_ browseId: String, album: String = "", artist: String = "") async throws -> [Track] {
        let playlist = browseId.hasPrefix("VL")
        let first = try await post(browse, ["browseId": browseId])
        var tracks = parseBrowse(first, playlist: playlist)
        var known = Set(tracks.map(\.id))
        var seen = Set<String>()
        var token = playlist ? findContinuation(first) : nil
        while let t = token {
            guard seen.insert(t).inserted else {
                throw Failure.message("YouTube Music poslal stejnou stránku playlistu dvakrát, nenačetly se všechny skladby.")
            }
            let page = try await post(continuation(browse, t), [:])
            tracks += parseBrowse(page, playlist: playlist).filter { known.insert($0.id).inserted }
            token = findContinuation(page)
        }
        if tracks.isEmpty { throw Failure.message("Nenašlo se nic k přehrání.") }
        if !playlist {
            for i in tracks.indices {
                if !album.isEmpty, tracks[i].album == nil { tracks[i].album = album }
                if !artist.isEmpty, tracks[i].artist == unknownArtist { tracks[i].artist = artist }
            }
        }
        return tracks
    }

    static func radio(_ seed: String) async throws -> [Track] {
        let body: [String: Any] = [
            "videoId": seed,
            "playlistId": "RDAMVM\(seed)",
            "params": "wAEB",
            "isAudioOnly": true,
            "enablePersistentPlaylistPanel": true,
            "tunerSettingValue": "AUTOMIX_SETTING_NORMAL",
        ]
        var url = next
        var tracks: [Track] = []
        for _ in 0..<radioPages {
            let v = try await post(url, body)
            let before = tracks.count
            for t in parseRadio(v) where !tracks.contains(where: { $0.id == t.id }) {
                tracks.append(t)
            }
            guard let tok = findContinuation(v), tracks.count < radioTarget, tracks.count > before else { break }
            url = continuation(next, tok)
        }
        if tracks.isEmpty { throw Failure.message("Nenašly se žádné podobné skladby.") }
        return tracks
    }

    static func artistTopSongs(_ name: String) async throws -> [Track] {
        let found = try await post(search, ["query": name, "params": artistsFilter])
        guard let id = pickArtistId(found, name: name) else { return [] }
        return parseSearch(try await post(browse, ["browseId": id]))
    }

    /// A YouTube / YouTube Music link: a playlist, an album or a single video.
    static func importURL(_ raw: String) async throws -> [Track] {
        guard let comps = URLComponents(string: raw), let host = comps.host?.lowercased(),
              host.hasSuffix("youtube.com") || host == "youtu.be" else {
            throw Failure.message("Vlož odkaz z youtube.com, music.youtube.com nebo youtu.be.")
        }
        let query = Dictionary(comps.queryItems?.compactMap { item in item.value.map { (item.name, $0) } } ?? [],
                               uniquingKeysWith: { a, _ in a })
        if let list = query["list"], !list.hasPrefix("RD") {
            return try await browseTracks(list.hasPrefix("VL") ? list : "VL" + list)
        }
        let parts = comps.path.split(separator: "/").map(String.init)
        if parts.first == "browse", parts.count > 1, parts[1].hasPrefix("MPRE") || parts[1].hasPrefix("VL") {
            return try await browseTracks(parts[1])
        }
        let video = host == "youtu.be" ? parts.first : (query["v"] ?? (parts.first == "shorts" ? parts.dropFirst().first : nil))
        guard let video, isValidId(video) else {
            throw Failure.message("V odkazu není playlist ani video.")
        }
        return [try await StreamResolver.shared.details(video)]
    }

    // MARK: HTTP

    private static func clientVersion() -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let d = cal.dateComponents([.year, .month, .day], from: Date().addingTimeInterval(-86_400))
        return String(format: "1.%04d%02d%02d.01.00", d.year ?? 2026, d.month ?? 1, d.day ?? 1)
    }

    private static func continuation(_ base: String, _ token: String) -> String {
        let t = token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+"))) ?? token
        return "\(base)&ctoken=\(t)&continuation=\(t)"
    }

    private static func post(_ url: String, _ body: [String: Any]) async throws -> Any {
        var body = body
        body["context"] = ["client": ["clientName": "WEB_REMIX", "clientVersion": clientVersion(), "hl": "en", "gl": "US"]]
        guard let u = URL(string: url) else { throw Failure.message("bad request URL") }
        var request = URLRequest(url: u)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")
        request.setValue("SOCS=CAI", forHTTPHeaderField: "Cookie")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.message("YouTube Music odpověděl chybou \(code).") }
        do {
            return try JSONSerialization.jsonObject(with: data)
        } catch {
            throw Failure.message("YouTube Music poslal neplatnou odpověď.")
        }
    }

    // MARK: parsing (mirrors ytmusic.rs)

    static let unknownArtist = "Unknown artist"

    static func isValidId(_ id: String) -> Bool {
        id.utf8.count == 11 && id.unicodeScalars.allSatisfy {
            ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "_" || $0 == "-"
        }
    }

    static func parseClock(_ raw: String) -> Int? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        while s.hasSuffix("s") { s.removeLast() }
        guard !s.isEmpty else { return nil }
        var total = 0.0
        for part in s.split(separator: ":", omittingEmptySubsequences: false) {
            guard let v = Double(part.trimmingCharacters(in: .whitespaces)), v.isFinite, v >= 0 else { return nil }
            total = total * 60 + v
        }
        return total.isFinite ? Int(total) : nil
    }

    /// Follows `path` (string keys and array indices) into decoded JSON.
    static func at(_ v: Any?, _ path: Any...) -> Any? {
        var cur = v
        for step in path {
            if let key = step as? String {
                cur = (cur as? [String: Any])?[key]
            } else if let i = step as? Int, let arr = cur as? [Any], arr.indices.contains(i) {
                cur = arr[i]
            } else {
                return nil
            }
        }
        return cur
    }

    /// Object keys in sorted order, like serde_json's BTreeMap, so walks are deterministic.
    private static func children(_ v: Any) -> [Any] {
        if let map = v as? [String: Any] { return map.keys.sorted().compactMap { map[$0] } }
        if let arr = v as? [Any] { return arr }
        return []
    }

    static func findContinuation(_ v: Any) -> String? {
        if let map = v as? [String: Any] {
            let token = (at(map, "nextContinuationData", "continuation")
                ?? at(map, "nextRadioContinuationData", "continuation")
                ?? at(map, "continuationCommand", "token")) as? String
            if let token { return token }
        }
        for c in children(v) {
            if let t = findContinuation(c) { return t }
        }
        return nil
    }

    private static func collectItems(_ v: Any, _ out: inout [[String: Any]]) {
        if let map = v as? [String: Any], let item = map["musicResponsiveListItemRenderer"] as? [String: Any] {
            out.append(item)
            return
        }
        for c in children(v) { collectItems(c, &out) }
    }

    private static func items(_ v: Any) -> [[String: Any]] {
        var out: [[String: Any]] = []
        collectItems(v, &out)
        return out
    }

    private static func findStr(_ v: Any, _ key: String) -> String? {
        if let map = v as? [String: Any], let s = map[key] as? String { return s }
        for c in children(v) {
            if let s = findStr(c, key) { return s }
        }
        return nil
    }

    private static func columnRuns(_ item: [String: Any], _ col: Int) -> [[String: Any]]? {
        at(item, "flexColumns", col, "musicResponsiveListItemFlexColumnRenderer", "text", "runs") as? [[String: Any]]
    }

    private static func runSegments(_ runs: [[String: Any]]?) -> [String] {
        var segments: [String] = []
        var cur = ""
        for run in runs ?? [] {
            guard let text = run["text"] as? String else { continue }
            if text.trimmingCharacters(in: .whitespaces) == "•" {
                segments.append(cur)
                cur = ""
            } else {
                cur += text
            }
        }
        segments.append(cur)
        return segments.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func columnSegments(_ item: [String: Any], _ col: Int) -> [String] {
        runSegments(columnRuns(item, col))
    }

    /// Artists are the runs linking to a `UC…` page, so names with "&" or "," stay whole.
    private static func artistNames(_ runs: [[String: Any]]?, credit: String) -> [String] {
        var names: [String] = []
        for run in runs ?? [] {
            guard let id = at(run, "navigationEndpoint", "browseEndpoint", "browseId") as? String,
                  let raw = run["text"] as? String else { continue }
            let text = raw.trimmingCharacters(in: .whitespaces)
            if id.hasPrefix("UC"), !text.isEmpty, credit.contains(text), !names.contains(text) {
                names.append(text)
            }
        }
        return names
    }

    private static func looksLikeDuration(_ s: String) -> Bool {
        s.contains(":") && s.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ":") }
    }

    private static func parseItem(_ item: [String: Any]) -> Track? {
        guard let id = (at(item, "playlistItemData", "videoId") as? String) ?? findStr(item, "videoId"),
              isValidId(id),
              let title = columnSegments(item, 0).first else { return nil }
        var meta = columnSegments(item, 1)
        if let first = meta.first, ["Song", "Video", "Episode"].contains(first) { meta.removeFirst() }
        var duration: Int?
        if let last = meta.last, looksLikeDuration(last) {
            duration = parseClock(last)
            meta.removeLast()
        }
        if duration == nil,
           let fixed = at(item, "fixedColumns", 0, "musicResponsiveListItemFixedColumnRenderer", "text", "runs", 0, "text") as? String {
            duration = parseClock(fixed)
        }
        let artist = meta.first ?? unknownArtist
        let album = meta.count > 1 && !meta[1].contains(" views") && !meta[1].contains(" plays") ? meta[1] : nil
        return Track(id: id, title: title, artist: artist,
                     artists: artistNames(columnRuns(item, 1), credit: artist),
                     album: album, duration: duration)
    }

    static func parseSearch(_ v: Any) -> [Track] {
        var seen = Set<String>()
        return items(v).compactMap(parseItem).filter { seen.insert($0.id).inserted }
    }

    private static func page(from v: Any) -> Page {
        Page(tracks: parseSearch(v), next: findContinuation(v))
    }

    private static func parseBrowse(_ v: Any, playlist: Bool) -> [Track] {
        var seen = Set<String>()
        return items(v).compactMap { item -> Track? in
            guard var t = parseItem(item) else { return nil }
            if playlist, t.album == nil { t.album = columnSegments(item, 2).first }
            return t
        }.filter { seen.insert($0.id).inserted }
    }

    private static func thumbnail(_ item: [String: Any]) -> String? {
        let thumbs = at(item, "thumbnail", "musicThumbnailRenderer", "thumbnail", "thumbnails") as? [[String: Any]]
        return thumbs?.compactMap { t -> (Int, String)? in
            guard let w = t["width"] as? Int, let url = t["url"] as? String else { return nil }
            return (w, url)
        }.max { $0.0 < $1.0 }?.1
    }

    static func parseCollections(_ v: Any, kind: Kind) -> [MediaCollection] {
        var seen = Set<String>()
        return items(v).compactMap { item -> MediaCollection? in
            guard let id = at(item, "navigationEndpoint", "browseEndpoint", "browseId") as? String,
                  kind == .album ? id.hasPrefix("MPRE") : id.hasPrefix("VL"),
                  let title = columnSegments(item, 0).first else { return nil }
            var meta = columnSegments(item, 1)
            if let first = meta.first, ["Album", "EP", "Single", "Playlist"].contains(first) { meta.removeFirst() }
            return MediaCollection(browseId: id, title: title, subtitle: meta.joined(separator: " · "),
                                   artist: kind == .album ? (meta.first ?? "") : "",
                                   thumbnail: thumbnail(item))
        }.filter { seen.insert($0.browseId).inserted }
    }

    static func parseArtists(_ v: Any) -> [MediaCollection] {
        var seen = Set<String>()
        return items(v).compactMap { item -> MediaCollection? in
            guard let id = at(item, "navigationEndpoint", "browseEndpoint", "browseId") as? String,
                  id.hasPrefix("UC"),
                  let title = columnSegments(item, 0).first else { return nil }
            var meta = columnSegments(item, 1)
            if meta.first == "Artist" { meta.removeFirst() }
            return MediaCollection(browseId: id, title: title, subtitle: meta.joined(separator: " · "),
                                   artist: title, thumbnail: thumbnail(item))
        }.filter { seen.insert($0.browseId).inserted }
    }

    private static func pickArtistId(_ v: Any, name: String) -> String? {
        let artists: [(String, String)] = items(v).compactMap { item in
            guard let id = at(item, "navigationEndpoint", "browseEndpoint", "browseId") as? String,
                  id.hasPrefix("UC"), let title = columnSegments(item, 0).first else { return nil }
            return (title, id)
        }
        let wanted = name.lowercased()
        return (artists.first { $0.0.lowercased() == wanted } ?? artists.first)?.1
    }

    private static func collectPanel(_ v: Any, _ out: inout [[String: Any]]) {
        if let map = v as? [String: Any] {
            if let wrapper = map["playlistPanelVideoWrapperRenderer"] {
                if let r = at(wrapper, "primaryRenderer", "playlistPanelVideoRenderer") as? [String: Any] { out.append(r) }
                return
            }
            if let r = map["playlistPanelVideoRenderer"] as? [String: Any] {
                out.append(r)
                return
            }
        }
        for c in children(v) { collectPanel(c, &out) }
    }

    private static func parsePanelItem(_ item: [String: Any]) -> Track? {
        guard let id = item["videoId"] as? String, isValidId(id),
              let runs = at(item, "title", "runs") as? [[String: Any]] else { return nil }
        let title = runs.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        let byline = at(item, "longBylineText", "runs") as? [[String: Any]]
        let meta = runSegments(byline)
        let artist = meta.first ?? unknownArtist
        var album: String?
        if meta.count > 1 {
            let a = meta[1]
            let isYear = a.count == 4 && a.allSatisfy { $0.isASCII && $0.isNumber }
            if !a.contains(" views"), !a.contains(" plays"), !isYear { album = a }
        }
        let length = (at(item, "lengthText", "runs", 0, "text") ?? at(item, "lengthText", "simpleText")) as? String
        return Track(id: id, title: title, artist: artist,
                     artists: artistNames(byline, credit: artist),
                     album: album, duration: length.flatMap(parseClock))
    }

    static func parseRadio(_ v: Any) -> [Track] {
        var out: [[String: Any]] = []
        collectPanel(v, &out)
        var seen = Set<String>()
        return out.compactMap(parsePanelItem).filter { seen.insert($0.id).inserted }
    }
}

/// Finds a playable AAC (`itag 140`) URL for a video, the way drift's
/// `visionos` yt-dlp client does: that client needs no JS player and no PO token.
actor StreamResolver {
    static let shared = StreamResolver()

    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    private static let endpoint = "https://www.youtube.com/youtubei/v1/player?prettyPrint=false"

    private struct Entry {
        let url: URL
        let expires: Date
    }

    private var cache: [String: Entry] = [:]
    private var inFlight: [String: Task<URL, Error>] = [:]
    /// YouTube's visitor id. Without it the player API answers "confirm
    /// you're not a bot" for music tracks (yt-dlp sends one too).
    private var visitor: String?

    /// A stream URL for `id`, cached until shortly before YouTube expires it.
    func url(for id: String) async throws -> URL {
        if let hit = cache[id], hit.expires > Date() { return hit.url }
        if let running = inFlight[id] { return try await running.value }
        let task = Task { () throws -> URL in
            try await self.playable(id)
        }
        inFlight[id] = task
        defer { inFlight[id] = nil }
        let url = try await task.value
        cache[id] = Entry(url: url, expires: Date().addingTimeInterval(Self.lifetime(url)))
        if cache.count > 200 { cache = cache.filter { $0.value.expires > Date() } }
        return url
    }

    /// A URL YouTube really serves. About a third of visitor ids are bad for good:
    /// they get a URL, but music tracks then answer 403. Only another id helps.
    private func playable(_ id: String) async throws -> URL {
        for _ in 0..<6 {
            let url = try Self.pickAudio(try await playerJSON(id))
            let used = visitor
            if await !Self.refused(url) { return url }
            if visitor == used { visitor = nil }
        }
        throw YTMusic.Failure.message("YouTube teď skladbu odmítá vydat, zkus to za chvíli.")
    }

    /// Asks for the whole file (a small range passes even with a bad id) and
    /// hangs up after the headers.
    private static func refused(_ url: URL) async -> Bool {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("bytes=0-", forHTTPHeaderField: "Range")
        guard let (bytes, response) = try? await YTMusic.session.bytes(for: request) else { return false }
        bytes.task.cancel()
        return (response as? HTTPURLResponse)?.statusCode == 403
    }

    func invalidate(_ id: String) {
        cache[id] = nil
    }

    /// Title, channel and length of a single video (used for imported links).
    func details(_ id: String) async throws -> Track {
        let json = try await playerJSON(id)
        guard let d = json["videoDetails"] as? [String: Any], let title = d["title"] as? String else {
            throw YTMusic.Failure.message("YouTube k videu neposlal údaje.")
        }
        var artist = (d["author"] as? String) ?? YTMusic.unknownArtist
        if artist.hasSuffix(" - Topic") { artist.removeLast(" - Topic".count) }
        return Track(id: id, title: title, artist: artist, artists: [], album: nil,
                     duration: (d["lengthSeconds"] as? String).flatMap { Int($0) })
    }

    /// The player response, with a fresh visitor id if YouTube refuses the old one.
    private func playerJSON(_ id: String) async throws -> [String: Any] {
        for attempt in 0..<5 {
            if attempt > 0 { try await Task.sleep(nanoseconds: UInt64(attempt) * 400_000_000) }
            if visitor == nil || attempt > 0 { visitor = try? await Self.fetchVisitor() }
            let json = try await Self.player(id, visitor: visitor)
            let status = YTMusic.at(json, "playabilityStatus", "status") as? String
            if status == "LOGIN_REQUIRED" { continue }
            guard status == "OK" else {
                let reason = YTMusic.at(json, "playabilityStatus", "reason") as? String
                throw YTMusic.Failure.message(reason ?? "Skladba se nedá přehrát (\(status ?? "neznámý stav")).")
            }
            return json
        }
        throw YTMusic.Failure.message("YouTube teď chce potvrdit, že nejsi robot. Zkus to za chvíli znovu.")
    }

    /// The visitor id YouTube hands out in `sw.js_data` (`)]}'` + JSON).
    private static func fetchVisitor() async throws -> String {
        var request = URLRequest(url: URL(string: "https://www.youtube.com/sw.js_data")!)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await YTMusic.session.data(for: request)
        let body = data.drop { $0 != UInt8(ascii: "[") }
        let json = try JSONSerialization.jsonObject(with: Data(body))
        guard let v = YTMusic.at(json, 0, 2, 0, 0, 13) as? String, !v.isEmpty else {
            throw YTMusic.Failure.message("no visitor id")
        }
        return v
    }

    private static func player(_ id: String, visitor: String?) async throws -> [String: Any] {
        var client: [String: Any] = [
            "clientName": "VISIONOS",
            "clientVersion": "1.02",
            "deviceMake": "Apple",
            "deviceModel": "RealityDevice17,1",
            "userAgent": userAgent,
            "osName": "visionOS",
            "osVersion": "26.5.23O471",
            "hl": "en",
            "gl": "US",
        ]
        if let visitor { client["visitorData"] = visitor }
        let body: [String: Any] = [
            "context": ["client": client],
            "videoId": id,
            "contentCheckOk": true,
            "racyCheckOk": true,
        ]
        var request = URLRequest(url: URL(string: endpoint)!)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("101", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue("1.02", forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        if let visitor { request.setValue(visitor, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        let (data, response) = try await YTMusic.session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200, let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw YTMusic.Failure.message("YouTube u skladby odpověděl chybou \(code).")
        }
        return json
    }

    private static func pickAudio(_ json: [String: Any]) throws -> URL {
        let formats = (YTMusic.at(json, "streamingData", "adaptiveFormats") as? [[String: Any]]) ?? []
        let aac = formats.filter {
            ($0["mimeType"] as? String)?.hasPrefix("audio/mp4") == true && $0["url"] is String
        }
        let best = aac.first { ($0["itag"] as? Int) == 140 }
            ?? aac.max { (($0["bitrate"] as? Int) ?? 0) < (($1["bitrate"] as? Int) ?? 0) }
        guard let s = best?["url"] as? String, let url = URL(string: s) else {
            throw YTMusic.Failure.message("YouTube ke skladbě nenabídl zvuk AAC.")
        }
        return url
    }

    /// googlevideo URLs carry the exact length as `dur=<seconds>`.
    static func length(_ url: URL) -> Double? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "dur" }?.value.flatMap(Double.init).flatMap { $0 > 1 ? $0 : nil }
    }

    /// googlevideo URLs carry `expire=<unix time>`; keep a 10 minute margin.
    private static func lifetime(_ url: URL) -> TimeInterval {
        let expire = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "expire" }?.value.flatMap(TimeInterval.init)
        guard let expire else { return 3 * 3600 }
        return max(60, expire - Date().timeIntervalSince1970 - 600)
    }
}
