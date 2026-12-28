import Foundation
import CryptoKit

enum NavidromeError: LocalizedError {
    case invalidURL
    case httpStatus(Int)
    case serverError(String)
    case decodingError
    case notAuthenticated

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid server URL."
        case .httpStatus(let code): return "Navidrome returned HTTP \(code)."
        case .serverError(let msg): return msg
        case .decodingError: return "Could not read response from Navidrome."
        case .notAuthenticated: return "Please sign in to your Navidrome server."
        }
    }
}

final class NavidromeClient: ObservableObject {
    @Published private(set) var credentials: ServerCredentials?

    private let session: URLSession
    private let apiVersion = "1.16.1"
    private let clientName = "LemonWire"
    private let stateLock = NSLock()
    private var lockedCredentials: ServerCredentials?
    private var cachedAuthSalt: String = ""
    private var cachedAuthToken: String = ""
    private var cachedAuthKey: String = ""

    private static let pathSegmentAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/?#%")
        return set
    }()

    init(credentials: ServerCredentials? = nil) {
        self.credentials = credentials
        self.lockedCredentials = credentials
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 60
        self.session = URLSession(configuration: config)
        if let credentials {
            refreshStableAuth(for: credentials)
        }
    }

    func updateCredentials(_ creds: ServerCredentials?) {
        stateLock.lock()
        lockedCredentials = creds
        if let creds {
            refreshStableAuthLocked(for: creds)
        } else {
            cachedAuthSalt = ""
            cachedAuthToken = ""
            cachedAuthKey = ""
        }
        stateLock.unlock()
        if Thread.isMainThread {
            self.credentials = creds
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.credentials = creds
            }
        }
    }

    private func refreshStableAuth(for creds: ServerCredentials) {
        stateLock.lock()
        refreshStableAuthLocked(for: creds)
        stateLock.unlock()
    }

    private func refreshStableAuthLocked(for creds: ServerCredentials) {
        let key = "\(creds.username)|\(creds.password)"
        guard key != cachedAuthKey || cachedAuthSalt.isEmpty else { return }
        let salt = String((0..<12).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
        let digest = Insecure.MD5.hash(data: Data((creds.password + salt).utf8))
        cachedAuthSalt = salt
        cachedAuthToken = digest.map { String(format: "%02x", $0) }.joined()
        cachedAuthKey = key
    }

    // MARK: - Auth & URLs

    private func authItems(for creds: ServerCredentials) -> [URLQueryItem] {
        let key = "\(creds.username)|\(creds.password)"
        let salt: String
        let token: String
        stateLock.lock()
        if key == cachedAuthKey && !cachedAuthSalt.isEmpty {
            salt = cachedAuthSalt
            token = cachedAuthToken
        } else {
            let s = String((0..<12).map { _ in "abcdefghijklmnopqrstuvwxyz0123456789".randomElement()! })
            let digest = Insecure.MD5.hash(data: Data((creds.password + s).utf8))
            salt = s
            token = digest.map { String(format: "%02x", $0) }.joined()
        }
        stateLock.unlock()
        return [
            URLQueryItem(name: "u", value: creds.username),
            URLQueryItem(name: "t", value: token),
            URLQueryItem(name: "s", value: salt),
            URLQueryItem(name: "v", value: apiVersion),
            URLQueryItem(name: "c", value: clientName),
            URLQueryItem(name: "f", value: "json")
        ]
    }

    static func encodePlusInQuery(_ percentEncodedQuery: String?) -> String? {
        percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    }

    static func encodeLyricsPathSegment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? ""
    }

    private func currentCredentials() -> ServerCredentials? {
        stateLock.lock()
        let creds = lockedCredentials
        stateLock.unlock()
        return creds
    }

    private func buildURL(endpoint: String, extra: [URLQueryItem] = [], overrideCreds: ServerCredentials? = nil) throws -> URL {
        guard let creds = overrideCreds ?? currentCredentials() else { throw NavidromeError.notAuthenticated }
        let base = creds.navidromeURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard var components = URLComponents(string: "\(base)/rest/\(endpoint)") else {
            throw NavidromeError.invalidURL
        }
        components.queryItems = authItems(for: creds) + extra
        components.percentEncodedQuery = Self.encodePlusInQuery(components.percentEncodedQuery)
        guard let url = components.url else { throw NavidromeError.invalidURL }
        return url
    }

    func coverArtURL(id: String?, size: Int = 500) -> URL? {
        guard let id, !id.isEmpty else { return nil }
        return try? buildURL(endpoint: "getCoverArt", extra: [
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "size", value: String(size))
        ])
    }

    func streamURL(songId: String) -> URL? {
        try? buildURL(endpoint: "stream", extra: [
            URLQueryItem(name: "id", value: songId),
            URLQueryItem(name: "format", value: "raw")
        ])
    }

    private func requestJSON(endpoint: String, extra: [URLQueryItem] = [], overrideCreds: ServerCredentials? = nil) async throws -> [String: Any] {
        let url = try buildURL(endpoint: endpoint, extra: extra, overrideCreds: overrideCreds)
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NavidromeError.httpStatus(http.statusCode)
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sub = root["subsonic-response"] as? [String: Any] else {
            throw NavidromeError.decodingError
        }
        if let status = sub["status"] as? String, status != "ok" {
            let errObj = sub["error"] as? [String: Any]
            let msg = errObj?["message"] as? String ?? "Navidrome rejected the request."
            throw NavidromeError.serverError(msg)
        }
        return sub
    }

    // MARK: - API Calls

    func ping(credentials testCreds: ServerCredentials) async throws {
        _ = try await requestJSON(endpoint: "ping", overrideCreds: testCreds)
    }

    func fetchAlbumList(type: String, size: Int = 80, offset: Int = 0) async throws -> [Album] {
        let sub = try await requestJSON(endpoint: "getAlbumList2", extra: [
            URLQueryItem(name: "type", value: type),
            URLQueryItem(name: "size", value: String(size)),
            URLQueryItem(name: "offset", value: String(offset))
        ])
        let container = sub["albumList2"] as? [String: Any]
        let list = container?["album"] as? [[String: Any]] ?? []
        return list.compactMap(parseAlbum)
    }

    func fetchLibraryAudiobooks() async -> [Album] {
        var found: [Album] = []
        var seen: Set<String> = []
        for genre in ["Audiobook", "Audiobooks", "Books", "Spoken Word"] {
            if let list = try? await fetchAlbumsByGenre(genre: genre, size: 100) {
                for a in list where seen.insert(a.id).inserted {
                    found.append(a)
                }
            }
        }
        if found.isEmpty, let all = try? await fetchAlbumList(type: "alphabeticalByName", size: 500) {
            for a in all {
                let g = (a.genre ?? "").lowercased()
                if (g.contains("audiobook") || g.contains("spoken") || g.contains("books")), seen.insert(a.id).inserted {
                    found.append(a)
                }
            }
        }
        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func fetchAlbumsByGenre(genre: String, size: Int = 100) async throws -> [Album] {
        let sub = try await requestJSON(endpoint: "getAlbumList2", extra: [
            URLQueryItem(name: "type", value: "byGenre"),
            URLQueryItem(name: "genre", value: genre),
            URLQueryItem(name: "size", value: String(size))
        ])
        let container = sub["albumList2"] as? [String: Any]
        let list = container?["album"] as? [[String: Any]] ?? []
        return list.compactMap(parseAlbum)
    }

    func fetchSimilarSongs(songId: String, count: Int = 20) async throws -> [Song] {
        let sub = try await requestJSON(endpoint: "getSimilarSongs2", extra: [
            URLQueryItem(name: "id", value: songId),
            URLQueryItem(name: "count", value: String(count))
        ])
        let container = sub["similarSongs2"] as? [String: Any]
        let list = container?["song"] as? [[String: Any]] ?? []
        return list.compactMap(parseSong)
    }

    func fetchAlbumSongs(albumId: String) async throws -> (Album?, [Song]) {
        let sub = try await requestJSON(endpoint: "getAlbum", extra: [
            URLQueryItem(name: "id", value: albumId)
        ])
        guard let albumObj = sub["album"] as? [String: Any] else { return (nil, []) }
        let album = parseAlbum(albumObj)
        let songs = (albumObj["song"] as? [[String: Any]] ?? []).compactMap(parseSong)
        return (album, songs)
    }

    func fetchArtists() async throws -> [Artist] {
        let sub = try await requestJSON(endpoint: "getArtists")
        let container = sub["artists"] as? [String: Any]
        let indices = container?["index"] as? [[String: Any]] ?? []
        var result: [Artist] = []
        for idx in indices {
            let artists = idx["artist"] as? [[String: Any]] ?? []
            result.append(contentsOf: artists.compactMap(parseArtist))
        }
        return result
    }

    func fetchArtistAlbums(artistId: String) async throws -> [Album] {
        let sub = try await requestJSON(endpoint: "getArtist", extra: [
            URLQueryItem(name: "id", value: artistId)
        ])
        let artistObj = sub["artist"] as? [String: Any]
        let albums = artistObj?["album"] as? [[String: Any]] ?? []
        return albums.compactMap(parseAlbum)
    }

    func fetchPlaylists() async throws -> [Playlist] {
        let sub = try await requestJSON(endpoint: "getPlaylists")
        let container = sub["playlists"] as? [String: Any]
        let list = container?["playlist"] as? [[String: Any]] ?? []
        return list.compactMap(parsePlaylist)
    }

    func fetchPlaylistSongs(playlistId: String) async throws -> [Song] {
        let sub = try await requestJSON(endpoint: "getPlaylist", extra: [
            URLQueryItem(name: "id", value: playlistId)
        ])
        let obj = sub["playlist"] as? [String: Any]
        let entries = obj?["entry"] as? [[String: Any]] ?? []
        return entries.compactMap(parseSong)
    }

    @discardableResult
    func createPlaylist(name: String, songIds: [String] = []) async throws -> Playlist? {
        var items = [URLQueryItem(name: "name", value: name)]
        for sid in songIds {
            items.append(URLQueryItem(name: "songId", value: sid))
        }
        let sub = try await requestJSON(endpoint: "createPlaylist", extra: items)
        return (sub["playlist"] as? [String: Any]).flatMap(parsePlaylist)
    }

    func addSongsToPlaylist(playlistId: String, songIds: [String]) async throws {
        var items = [URLQueryItem(name: "playlistId", value: playlistId)]
        for sid in songIds {
            items.append(URLQueryItem(name: "songIdToAdd", value: sid))
        }
        _ = try await requestJSON(endpoint: "updatePlaylist", extra: items)
    }

    func removeSongFromPlaylist(playlistId: String, songIndex: Int) async throws {
        _ = try await requestJSON(endpoint: "updatePlaylist", extra: [
            URLQueryItem(name: "playlistId", value: playlistId),
            URLQueryItem(name: "songIndexToRemove", value: String(songIndex))
        ])
    }

    /// Fetches all songs in the Navidrome library using paginated OpenSubsonic search3 empty-query support, falling back to getRandomSongs.
    func fetchAllLibrarySongs(limit: Int = 25_000) async throws -> [Song] {
        let pageSize = 2500
        var offset = 0
        var all: [Song] = []
        var seenIds: Set<String> = []
        while offset < limit {
            let count = min(pageSize, limit - offset)
            guard let sub = try? await requestJSON(endpoint: "search3", extra: [
                URLQueryItem(name: "query", value: ""),
                URLQueryItem(name: "songCount", value: String(count)),
                URLQueryItem(name: "songOffset", value: String(offset)),
                URLQueryItem(name: "albumCount", value: "0"),
                URLQueryItem(name: "artistCount", value: "0")
            ]) else {
                break
            }
            let container = sub["searchResult3"] as? [String: Any]
            let page = (container?["song"] as? [[String: Any]] ?? []).compactMap(parseSong)
            if page.isEmpty { break }
            var addedThisPage = 0
            for song in page where seenIds.insert(song.id).inserted {
                all.append(song)
                addedThisPage += 1
            }
            if page.count < count || addedThisPage == 0 { break }
            offset += page.count
        }
        if !all.isEmpty {
            return all.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
        let fallback = try await fetchRandomSongs(size: 500)
        return fallback.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private func isSpokenAudio(_ song: Song) -> Bool {
        let g = (song.genre ?? "").lowercased()
        return g.contains("audiobook") || g.contains("podcast") || g.contains("spoken") || g.contains("books")
    }

    func fetchRandomSongs(size: Int = 120) async throws -> [Song] {
        let sub = try await requestJSON(endpoint: "getRandomSongs", extra: [
            URLQueryItem(name: "size", value: String(size))
        ])
        let container = sub["randomSongs"] as? [String: Any]
        let list = container?["song"] as? [[String: Any]] ?? []
        return list.compactMap(parseSong).filter { !isSpokenAudio($0) }
    }

    func fetchStarred() async throws -> (songs: [Song], albums: [Album], artists: [Artist]) {
        let sub = try await requestJSON(endpoint: "getStarred2")
        let container = sub["starred2"] as? [String: Any]
        let songs = (container?["song"] as? [[String: Any]] ?? []).compactMap(parseSong)
        let albums = (container?["album"] as? [[String: Any]] ?? []).compactMap(parseAlbum)
        let artists = (container?["artist"] as? [[String: Any]] ?? []).compactMap(parseArtist)
        return (songs, albums, artists)
    }

    func setStarred(id: String, isAlbum: Bool = false, starred: Bool) async throws {
        let endpoint = starred ? "star" : "unstar"
        let param = isAlbum ? "albumId" : "id"
        _ = try await requestJSON(endpoint: endpoint, extra: [
            URLQueryItem(name: param, value: id)
        ])
    }

    func searchLibrary(query: String) async throws -> (songs: [Song], albums: [Album], artists: [Artist]) {
        let sub = try await requestJSON(endpoint: "search3", extra: [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "songCount", value: "40"),
            URLQueryItem(name: "albumCount", value: "16"),
            URLQueryItem(name: "artistCount", value: "12")
        ])
        let container = sub["searchResult3"] as? [String: Any]
        let songs = (container?["song"] as? [[String: Any]] ?? []).compactMap(parseSong)
        let albums = (container?["album"] as? [[String: Any]] ?? []).compactMap(parseAlbum)
        let artists = (container?["artist"] as? [[String: Any]] ?? []).compactMap(parseArtist)
        return (songs, albums, artists)
    }

    /// Fetches interactive time-synced lyrics (OpenSubsonic getLyricsBySongId -> lrclib.net -> plain getLyrics).
    func fetchSyncedLyrics(for song: Song) async -> [LyricLine] {
        var fallbackPlain: [LyricLine]? = nil

        // 1. Try OpenSubsonic getLyricsBySongId (prefer synced LRC entries; keep plain as fallback)
        if let sub = try? await requestJSON(endpoint: "getLyricsBySongId", extra: [
            URLQueryItem(name: "id", value: song.id)
        ]),
           let list = (sub["lyricsList"] as? [String: Any])?["structuredLyrics"] as? [[String: Any]] {
            for item in list {
                guard let lines = item["line"] as? [[String: Any]], !lines.isEmpty else { continue }
                let parsed: [LyricLine] = lines.compactMap { entry in
                    guard let text = entry["value"] as? String else { return nil }
                    let startMs = entry["start"] as? Double ?? (entry["start"] as? Int).map(Double.init)
                    return LyricLine(time: startMs.map { $0 / 1000.0 }, text: text)
                }
                if parsed.contains(where: { $0.time != nil }) {
                    return parsed
                }
                if fallbackPlain == nil && !parsed.isEmpty {
                    fallbackPlain = parsed
                }
            }
        }

        // 2. Try free public lrclib.net for Apple Music-style synced timestamped lyrics
        if var comps = URLComponents(string: "https://lrclib.net/api/get") {
            comps.queryItems = [
                URLQueryItem(name: "artist_name", value: song.artist),
                URLQueryItem(name: "track_name", value: song.title),
                URLQueryItem(name: "album_name", value: song.album),
                URLQueryItem(name: "duration", value: String(song.duration))
            ]
            if let url = comps.url,
               let (data, _) = try? await session.data(from: url),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let synced = obj["syncedLyrics"] as? String, !synced.isEmpty {
                    let parsed = parseLRC(synced)
                    if !parsed.isEmpty { return parsed }
                }
                if fallbackPlain == nil, let plain = obj["plainLyrics"] as? String, !plain.isEmpty {
                    let lines = plain.components(separatedBy: .newlines)
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                        .map { LyricLine(time: nil, text: $0) }
                    if !lines.isEmpty { fallbackPlain = lines }
                }
            }
        }

        // 3. Fallback to Navidrome getLyrics (check for embedded LRC timestamps first)
        if let sub = try? await requestJSON(endpoint: "getLyrics", extra: [
            URLQueryItem(name: "artist", value: song.artist),
            URLQueryItem(name: "title", value: song.title)
        ]),
           let text = (sub["lyrics"] as? [String: Any])?["value"] as? String,
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lrc = parseLRC(text)
            if !lrc.isEmpty { return lrc }
            if fallbackPlain == nil {
                let plain = text.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .map { LyricLine(time: nil, text: $0) }
                if !plain.isEmpty { fallbackPlain = plain }
            }
        }

        // 4. Backup source: lrclib.net fuzzy search (scan all matching candidates for synced first)
        let cleanTitle = CollectionTrack.stripNoise(song.title)
        let primaryArtist = CollectionTrack.primaryArtist(song.artist)
        if var comps = URLComponents(string: "https://lrclib.net/api/search") {
            comps.queryItems = [
                URLQueryItem(name: "q", value: "\(cleanTitle) \(primaryArtist)")
            ]
            if let url = comps.url,
               let (data, _) = try? await session.data(from: url),
               let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
                for obj in arr {
                    let candTitle = (obj["trackName"] as? String) ?? ""
                    let candArtist = (obj["artistName"] as? String) ?? ""
                    guard TrackMatcher.matches(titleA: cleanTitle, artistA: primaryArtist, titleB: candTitle, artistB: candArtist) else { continue }
                    if let synced = obj["syncedLyrics"] as? String, !synced.isEmpty {
                        let parsed = parseLRC(synced)
                        if !parsed.isEmpty { return parsed }
                    }
                    if fallbackPlain == nil, let plain = obj["plainLyrics"] as? String, !plain.isEmpty {
                        let lines = plain.components(separatedBy: .newlines)
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                            .map { LyricLine(time: nil, text: $0) }
                        if !lines.isEmpty { fallbackPlain = lines }
                    }
                }
            }
        }

        if let fallbackPlain, !fallbackPlain.isEmpty {
            return fallbackPlain
        }

        // 5. Secondary backup source: lyrics.ovh public plain-lyrics API
        let artistEnc = Self.encodeLyricsPathSegment(primaryArtist)
        let titleEnc = Self.encodeLyricsPathSegment(cleanTitle)
        if !artistEnc.isEmpty, !titleEnc.isEmpty,
           let url = URL(string: "https://api.lyrics.ovh/v1/\(artistEnc)/\(titleEnc)"),
           let (data, resp) = try? await session.data(from: url),
           (resp as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) ?? false,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let raw = obj["lyrics"] as? String,
           !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return raw.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .map { LyricLine(time: nil, text: $0) }
        }

        return []
    }

    static func parseLRC(_ raw: String) -> [LyricLine] {
        var result: [LyricLine] = []
        let tagPattern = #"\[(\d{1,3}):(\d{2}(?:\.\d{1,3})?)\]"#
        guard let regex = try? NSRegularExpression(pattern: tagPattern) else { return [] }
        for line in raw.components(separatedBy: .newlines) {
            let ns = line as NSString
            let matches = regex.matches(in: line, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { continue }
            var timestamps: [Double] = []
            var cursor = 0
            for match in matches {
                // Only treat contiguous leading timestamps as cues for this lyric line.
                let prefixRange = NSRange(location: cursor, length: match.range.location - cursor)
                if prefixRange.length > 0 && !ns.substring(with: prefixRange).trimmingCharacters(in: .whitespaces).isEmpty {
                    break
                }
                if let mins = Double(ns.substring(with: match.range(at: 1))),
                   let secs = Double(ns.substring(with: match.range(at: 2))) {
                    timestamps.append(mins * 60.0 + secs)
                }
                cursor = match.range.location + match.range.length
            }
            guard !timestamps.isEmpty else { continue }
            let text = ns.substring(from: cursor).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            for time in timestamps {
                result.append(LyricLine(time: time, text: text))
            }
        }
        return result.sorted { ($0.time ?? 0) < ($1.time ?? 0) }
    }

    private func parseLRC(_ raw: String) -> [LyricLine] {
        Self.parseLRC(raw)
    }

    func scrobble(songId: String, submission: Bool = true) async {
        _ = try? await requestJSON(endpoint: "scrobble", extra: [
            URLQueryItem(name: "id", value: songId),
            URLQueryItem(name: "submission", value: submission ? "true" : "false")
        ])
    }

    // MARK: - OpenSubsonic Bookmarks (Cross-Device Audiobook Position Sync)

    struct RemoteBookmark {
        let positionSeconds: Double
        let comment: String?
    }

    func saveRemoteBookmark(songId: String, positionMs: Int64, comment: String? = nil) async {
        var params = [
            URLQueryItem(name: "id", value: songId),
            URLQueryItem(name: "position", value: String(max(0, positionMs)))
        ]
        if let comment, !comment.isEmpty {
            params.append(URLQueryItem(name: "comment", value: comment))
        }
        _ = try? await requestJSON(endpoint: "createBookmark", extra: params)
    }

    func deleteRemoteBookmark(songId: String) async {
        _ = try? await requestJSON(endpoint: "deleteBookmark", extra: [
            URLQueryItem(name: "id", value: songId)
        ])
    }

    func fetchRemoteBookmarks() async -> [String: RemoteBookmark] {
        guard let sub = try? await requestJSON(endpoint: "getBookmarks"),
              let container = sub["bookmarks"] as? [String: Any],
              let list = container["bookmark"] as? [[String: Any]] else {
            return [:]
        }
        var out: [String: RemoteBookmark] = [:]
        for item in list {
            guard let entry = item["entry"] as? [String: Any],
                  let id = entry["id"] as? String else { continue }
            let posMs: Double
            if let d = item["position"] as? Double {
                posMs = d
            } else if let n = item["position"] as? Int {
                posMs = Double(n)
            } else if let n = item["position"] as? Int64 {
                posMs = Double(n)
            } else {
                continue
            }
            out[id] = RemoteBookmark(
                positionSeconds: max(0, posMs / 1000.0),
                comment: item["comment"] as? String
            )
        }
        return out
    }

    // MARK: - Parsers

    private func parseSong(_ d: [String: Any]) -> Song? {
        guard let id = d["id"] as? String, let title = d["title"] as? String else { return nil }
        return Song(
            id: id,
            title: title,
            artist: (d["artist"] as? String) ?? "Unknown Artist",
            album: (d["album"] as? String) ?? "Unknown Album",
            albumId: d["albumId"] as? String,
            artistId: d["artistId"] as? String,
            coverArt: d["coverArt"] as? String,
            duration: (d["duration"] as? Int) ?? 0,
            track: d["track"] as? Int,
            year: d["year"] as? Int,
            genre: d["genre"] as? String,
            suffix: d["suffix"] as? String,
            starred: d["starred"] != nil
        )
    }

    private func parseAlbum(_ d: [String: Any]) -> Album? {
        guard let id = d["id"] as? String, let name = d["name"] as? String else { return nil }
        return Album(
            id: id,
            name: name,
            artist: (d["artist"] as? String) ?? "Unknown Artist",
            artistId: d["artistId"] as? String,
            coverArt: d["coverArt"] as? String,
            songCount: (d["songCount"] as? Int) ?? 0,
            duration: (d["duration"] as? Int) ?? 0,
            year: d["year"] as? Int,
            genre: d["genre"] as? String,
            starred: d["starred"] != nil
        )
    }

    private func parseArtist(_ d: [String: Any]) -> Artist? {
        guard let id = d["id"] as? String, let name = d["name"] as? String else { return nil }
        return Artist(
            id: id,
            name: name,
            albumCount: (d["albumCount"] as? Int) ?? 0,
            coverArt: d["coverArt"] as? String,
            starred: d["starred"] != nil
        )
    }

    private func parsePlaylist(_ d: [String: Any]) -> Playlist? {
        guard let id = d["id"] as? String, let name = d["name"] as? String else { return nil }
        return Playlist(
            id: id,
            name: name,
            songCount: (d["songCount"] as? Int) ?? 0,
            duration: (d["duration"] as? Int) ?? 0,
            coverArt: d["coverArt"] as? String,
            comment: d["comment"] as? String
        )
    }
}
