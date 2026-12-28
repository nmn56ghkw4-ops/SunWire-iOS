import Foundation
import UIKit

@MainActor
final class OfflineDownloadStore: ObservableObject {
    @Published private(set) var downloadedSongs: [Song] = []
    @Published private(set) var downloadedSongIds: Set<String> = []
    @Published private(set) var activeDownloads: Set<String> = []
    @Published private(set) var totalDownloadedBytes: Int64 = 0

    // Whole-library offline download & asset sync state
    @Published private(set) var isDownloadingLibrary: Bool = false
    @Published private(set) var libraryCompletedCount: Int = 0
    @Published private(set) var libraryFailedSongs: [Song] = []
    @Published private(set) var libraryTotalCount: Int = 0
    @Published private(set) var downloadStatusText: String = ""
    @Published private(set) var isBackfillingAssets: Bool = false

    // Offline metadata caches (for browsing Playlists / Favorites with zero connection)
    @Published private(set) var cachedPlaylists: [Playlist] = []
    @Published private(set) var cachedStarredSongIds: Set<String> = []

    private var libraryTask: Task<Void, Never>? = nil
    private var backfillTask: Task<Void, Never>? = nil
    private var bytesRefreshTask: Task<Void, Never>? = nil
    private var checkedLyricsSongIds: Set<String> = []
    private let knownExtensions = ["mp3", "m4a", "flac", "wav", "aac", "ogg", "opus", "alac"]
    private let downloadSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 300
        return URLSession(configuration: cfg)
    }()

    private var baseDir: URL {
        let fm = FileManager.default
        let root = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = root.appendingPathComponent("LemonWireOffline", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var manifestURL: URL {
        baseDir.appendingPathComponent("manifest.json")
    }

    private var artworkDir: URL {
        let dir = baseDir.appendingPathComponent("artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var lyricsDir: URL {
        let dir = baseDir.appendingPathComponent("lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var playlistTracksDir: URL {
        let dir = baseDir.appendingPathComponent("playlists", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var playlistsManifestURL: URL {
        baseDir.appendingPathComponent("playlists.json")
    }

    private var starredIdsURL: URL {
        baseDir.appendingPathComponent("starred_ids.json")
    }

    private var lyricsCheckedURL: URL {
        baseDir.appendingPathComponent("lyrics_checked.json")
    }

    init() {
        loadManifest()
        loadMetadataCaches()
        refreshDownloadedBytes()
    }

    var formattedDownloadedSize: String {
        ByteCountFormatter.string(fromByteCount: totalDownloadedBytes, countStyle: .file)
    }

    func refreshDownloadedBytes() {
        let targetDir = baseDir
        bytesRefreshTask?.cancel()
        bytesRefreshTask = Task { [weak self] in
            let total: Int64 = await Task.detached(priority: .utility) {
                var sum: Int64 = 0
                let fm = FileManager.default
                if let enumerator = fm.enumerator(
                    at: targetDir,
                    includingPropertiesForKeys: [.fileSizeKey],
                    options: [],
                    errorHandler: nil
                ) {
                    for case let fileURL as URL in enumerator {
                        if Task.isCancelled { break }
                        if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
                           let size = values.fileSize {
                            sum += Int64(size)
                        }
                    }
                }
                return sum
            }.value
            guard !Task.isCancelled, let self else { return }
            self.totalDownloadedBytes = total
        }
    }

    func availableDeviceBytes() -> Int64? {
        guard let values = try? baseDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]) else {
            return nil
        }
        return values.volumeAvailableCapacityForImportantUsage
    }

    var hasLowDiskSpaceForLibraryDownload: Bool {
        guard let avail = availableDeviceBytes() else { return false }
        return avail < 500_000_000
    }

    func isDownloaded(_ songId: String) -> Bool {
        downloadedSongIds.contains(songId)
    }

    /// Returns the playable local file URL with its real audio extension (.mp3, .flac, .m4a, etc.)
    /// so AVPlayer recognizes the audio container format immediately.
    func localFileURL(for songId: String) -> URL? {
        let safe = safeName(songId)
        if let song = downloadedSongs.first(where: { $0.id == songId }) {
            let ext = normalizedExtension(song.suffix)
            let direct = baseDir.appendingPathComponent("\(safe).\(ext)")
            if FileManager.default.fileExists(atPath: direct.path) {
                return direct
            }
        }
        for ext in knownExtensions {
            let candidate = baseDir.appendingPathComponent("\(safe).\(ext)")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        // Migrate any legacy .audio file from an earlier build to its real audio extension
        let legacy = baseDir.appendingPathComponent("\(safe).audio")
        if FileManager.default.fileExists(atPath: legacy.path) {
            let ext = detectExtension(at: legacy) ?? normalizedExtension(downloadedSongs.first(where: { $0.id == songId })?.suffix)
            let migrated = baseDir.appendingPathComponent("\(safe).\(ext)")
            try? FileManager.default.moveItem(at: legacy, to: migrated)
            if FileManager.default.fileExists(atPath: migrated.path) {
                return migrated
            }
        }
        return nil
    }

    private func safeName(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "..", with: "_")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
    }

    // MARK: - Offline Artwork & Lyrics

    func localArtworkURL(for coverArtId: String?) -> URL? {
        guard let coverArtId, !coverArtId.isEmpty else { return nil }
        let direct = artworkDir.appendingPathComponent("\(safeName(coverArtId)).img")
        if FileManager.default.fileExists(atPath: direct.path) {
            return direct
        }
        // Fallback: Navidrome album coverArt IDs ("al-<id>") can map to any downloaded song on that album
        if coverArtId.hasPrefix("al-") {
            let albumId = String(coverArtId.dropFirst(3))
            if let match = downloadedSongs.first(where: { $0.albumId == albumId }),
               let songArtId = match.coverArt, !songArtId.isEmpty {
                let fallback = artworkDir.appendingPathComponent("\(safeName(songArtId)).img")
                if FileManager.default.fileExists(atPath: fallback.path) {
                    return fallback
                }
            }
        }
        return nil
    }

    func localArtworkImage(for coverArtId: String?) -> UIImage? {
        guard let url = localArtworkURL(for: coverArtId),
              let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    func saveArtworkData(_ data: Data, for coverArtId: String) {
        guard !coverArtId.isEmpty, !data.isEmpty else { return }
        let file = artworkDir.appendingPathComponent("\(safeName(coverArtId)).img")
        try? data.write(to: file, options: .atomic)
    }

    func localLyrics(for songId: String) -> [LyricLine]? {
        let file = lyricsDir.appendingPathComponent("\(safeName(songId)).json")
        guard FileManager.default.fileExists(atPath: file.path),
              let data = try? Data(contentsOf: file),
              let decoded = try? JSONDecoder().decode([LyricLine].self, from: data) else {
            return nil
        }
        return decoded
    }

    func saveLyrics(_ lines: [LyricLine], for songId: String) {
        let file = lyricsDir.appendingPathComponent("\(safeName(songId)).json")
        if let data = try? JSONEncoder().encode(lines) {
            try? data.write(to: file, options: .atomic)
        }
        checkedLyricsSongIds.insert(songId)
        saveLyricsChecked()
    }

    func needsOfflineAssets(for song: Song) -> Bool {
        let missingArt: Bool = {
            guard let artId = song.coverArt, !artId.isEmpty else { return false }
            return localArtworkURL(for: artId) == nil
        }()
        let missingLyrics = localLyrics(for: song.id) == nil && !checkedLyricsSongIds.contains(song.id)
        return missingArt || missingLyrics
    }

    func downloadArtworkIfMissing(coverArtId: String?, using client: NavidromeClient) async {
        guard let artId = coverArtId, !artId.isEmpty,
              localArtworkURL(for: artId) == nil,
              let artURL = client.coverArtURL(id: artId, size: 600) else { return }
        if let (data, resp) = try? await URLSession.shared.data(from: artURL),
           (resp as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) ?? true,
           UIImage(data: data) != nil {
            saveArtworkData(data, for: artId)
        }
    }

    func downloadAssets(for song: Song, using client: NavidromeClient, forceLyricsRetry: Bool = false) async {
        // 1. Download & cache album artwork if missing locally
        if let artId = song.coverArt, !artId.isEmpty {
            if localArtworkURL(for: artId) == nil,
               let artURL = client.coverArtURL(id: artId, size: 600),
               let (data, resp) = try? await URLSession.shared.data(from: artURL),
               (resp as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) ?? true,
               UIImage(data: data) != nil {
                saveArtworkData(data, for: artId)
                // Also alias under album's coverArt ID so Albums / Artist views load offline immediately
                if let albumId = song.albumId, !albumId.isEmpty {
                    let albumArtId = "al-\(albumId)"
                    if localArtworkURL(for: albumArtId) == nil {
                        saveArtworkData(data, for: albumArtId)
                    }
                }
            } else if let albumId = song.albumId, !albumId.isEmpty {
                let albumArtId = "al-\(albumId)"
                if localArtworkURL(for: albumArtId) == nil,
                   let existingURL = localArtworkURL(for: artId),
                   let data = try? Data(contentsOf: existingURL) {
                    saveArtworkData(data, for: albumArtId)
                }
            }
        }

        // 2. Download & cache synced/plain lyrics if missing locally
        if localLyrics(for: song.id) == nil && (forceLyricsRetry || !checkedLyricsSongIds.contains(song.id)) {
            let fetched = await client.fetchSyncedLyrics(for: song)
            if !fetched.isEmpty {
                saveLyrics(fetched, for: song.id)
            } else {
                checkedLyricsSongIds.insert(song.id)
                saveLyricsChecked()
            }
        }
    }

    /// Quietly downloads missing album art and lyrics for any already-downloaded tracks (4 at a time).
    func backfillOfflineAssets(using client: NavidromeClient, forceLyricsRetry: Bool = false) {
        guard !isBackfillingAssets, !isDownloadingLibrary else { return }
        let targets = downloadedSongs.filter { forceLyricsRetry ? true : needsOfflineAssets(for: $0) }
        guard !targets.isEmpty else { return }

        isBackfillingAssets = true
        backfillTask = Task {
            defer {
                isBackfillingAssets = false
                backfillTask = nil
            }
            await downloadAssetsBatch(targets, using: client, forceLyricsRetry: forceLyricsRetry, reportProgress: false)
        }
    }

    private func downloadAssetsBatch(
        _ songs: [Song],
        using client: NavidromeClient,
        forceLyricsRetry: Bool,
        reportProgress: Bool
    ) async {
        guard !songs.isEmpty else { return }
        let batchSize = 4
        var completed = 0
        if reportProgress {
            libraryTotalCount = songs.count
            libraryCompletedCount = 0
            downloadStatusText = "Saving art & lyrics 0 of \(songs.count)…"
        }

        var idx = 0
        while idx < songs.count {
            if Task.isCancelled { break }
            let end = min(idx + batchSize, songs.count)
            let slice = Array(songs[idx..<end])
            await withTaskGroup(of: Void.self) { group in
                for song in slice {
                    group.addTask {
                        await self.downloadAssets(for: song, using: client, forceLyricsRetry: forceLyricsRetry)
                    }
                }
            }
            completed += slice.count
            if reportProgress {
                libraryCompletedCount = completed
                downloadStatusText = "Saving art & lyrics \(completed) of \(songs.count)…"
            }
            idx = end
        }
    }

    // MARK: - Offline Metadata Cache (Playlists, Favorites, Albums, Artists)

    func saveCachedPlaylists(_ playlists: [Playlist]) {
        cachedPlaylists = playlists
        if let data = try? JSONEncoder().encode(playlists) {
            try? data.write(to: playlistsManifestURL, options: .atomic)
        }
    }

    func saveCachedPlaylistSongs(_ songs: [Song], playlistId: String) {
        let file = playlistTracksDir.appendingPathComponent("\(safeName(playlistId)).json")
        if let data = try? JSONEncoder().encode(songs) {
            try? data.write(to: file, options: .atomic)
        }
    }

    func loadCachedPlaylistSongs(playlistId: String) -> [Song] {
        let file = playlistTracksDir.appendingPathComponent("\(safeName(playlistId)).json")
        guard let data = try? Data(contentsOf: file),
              let songs = try? JSONDecoder().decode([Song].self, from: data) else {
            return []
        }
        return songs
    }

    func saveStarredSongIds(_ ids: Set<String>) {
        cachedStarredSongIds = ids
        if let data = try? JSONEncoder().encode(Array(ids)) {
            try? data.write(to: starredIdsURL, options: .atomic)
        }
        // Keep downloadedSongs starred flags in sync for offline Favorites
        var changed = false
        for i in downloadedSongs.indices {
            let isStar = ids.contains(downloadedSongs[i].id)
            if downloadedSongs[i].starred != isStar {
                downloadedSongs[i].starred = isStar
                changed = true
            }
        }
        if changed {
            saveManifest()
        }
    }

    func updateStarredState(songId: String, starred: Bool) {
        if starred {
            cachedStarredSongIds.insert(songId)
        } else {
            cachedStarredSongIds.remove(songId)
        }
        if let data = try? JSONEncoder().encode(Array(cachedStarredSongIds)) {
            try? data.write(to: starredIdsURL, options: .atomic)
        }
        if let idx = downloadedSongs.firstIndex(where: { $0.id == songId }) {
            downloadedSongs[idx].starred = starred
            saveManifest()
        }
    }

    func syncOfflineMetadata(using client: NavidromeClient) async {
        // 1. Cache playlists, their track lists, and their cover art
        if let playlists = try? await client.fetchPlaylists() {
            saveCachedPlaylists(playlists)
            for pl in playlists {
                if Task.isCancelled { break }
                await downloadArtworkIfMissing(coverArtId: pl.coverArt, using: client)
                if let tracks = try? await client.fetchPlaylistSongs(playlistId: pl.id) {
                    saveCachedPlaylistSongs(tracks, playlistId: pl.id)
                }
            }
        }
        // 2. Cache starred / Favorites IDs
        if let starred = try? await client.fetchStarred() {
            saveStarredSongIds(Set(starred.songs.map(\.id)))
        }
    }

    // MARK: - Offline Library Queries (fallbacks when Navidrome is unreachable)

    func offlineAllSongs(excluding deletedIds: Set<String>) -> [Song] {
        downloadedSongs
            .filter { !deletedIds.contains($0.id) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    func offlineFavoriteSongs(excluding deletedIds: Set<String>) -> [Song] {
        downloadedSongs
            .filter { !deletedIds.contains($0.id) && ($0.starred || cachedStarredSongIds.contains($0.id)) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    func offlineAlbums(excluding deletedIds: Set<String>) -> [Album] {
        let songs = downloadedSongs.filter { !deletedIds.contains($0.id) }
        let grouped = Dictionary(grouping: songs) { song -> String in
            if let aid = song.albumId, !aid.isEmpty { return aid }
            return "\(song.album.lowercased())|\(song.artist.lowercased())"
        }
        return grouped.compactMap { key, items -> Album? in
            guard let first = items.first else { return nil }
            let albumId = first.albumId ?? key
            let totalDuration = items.reduce(0) { $0 + $1.duration }
            let cover = first.albumId.map { "al-\($0)" } ?? first.coverArt
            let resolvedCover = localArtworkURL(for: cover) != nil ? cover : first.coverArt
            return Album(
                id: albumId,
                name: first.album,
                artist: first.artist,
                artistId: first.artistId,
                coverArt: resolvedCover,
                songCount: items.count,
                duration: totalDuration,
                year: first.year,
                genre: first.genre,
                starred: false
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func offlineSongs(forAlbum album: Album, excluding deletedIds: Set<String>) -> [Song] {
        downloadedSongs
            .filter { song in
                guard !deletedIds.contains(song.id) else { return false }
                if let aid = song.albumId, !aid.isEmpty, aid == album.id {
                    return true
                }
                return song.album.caseInsensitiveCompare(album.name) == .orderedSame &&
                       song.artist.caseInsensitiveCompare(album.artist) == .orderedSame
            }
            .sorted { a, b in
                let ta = a.track ?? Int.max
                let tb = b.track ?? Int.max
                if ta != tb { return ta < tb }
                return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            }
    }

    func offlineArtists(excluding deletedIds: Set<String>) -> [Artist] {
        let albums = offlineAlbums(excluding: deletedIds)
        let grouped = Dictionary(grouping: albums) { album -> String in
            if let aid = album.artistId, !aid.isEmpty { return aid }
            return album.artist.lowercased()
        }
        return grouped.compactMap { key, artistAlbums -> Artist? in
            guard let first = artistAlbums.first else { return nil }
            return Artist(
                id: first.artistId ?? key,
                name: first.artist,
                albumCount: artistAlbums.count,
                coverArt: first.coverArt,
                starred: false
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func offlineAlbums(forArtist artist: Artist, excluding deletedIds: Set<String>) -> [Album] {
        offlineAlbums(excluding: deletedIds).filter { album in
            if let aid = album.artistId, !aid.isEmpty, aid == artist.id {
                return true
            }
            return album.artist.caseInsensitiveCompare(artist.name) == .orderedSame
        }
    }

    // MARK: - Audio File Download

    private func normalizedExtension(_ raw: String?) -> String {
        let cleaned = (raw ?? "")
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if knownExtensions.contains(cleaned) {
            return cleaned
        }
        return "mp3"
    }

    private func detectExtension(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url),
              let header = try? handle.read(upToCount: 12) else { return nil }
        try? handle.close()
        let bytes = [UInt8](header)
        if bytes.count >= 4 {
            if bytes[0] == 0x66 && bytes[1] == 0x4C && bytes[2] == 0x61 && bytes[3] == 0x43 { return "flac" } // fLaC
            if bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33 { return "mp3" } // ID3
            if bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0 { return "mp3" } // MPEG sync
            if bytes[0] == 0x4F && bytes[1] == 0x67 && bytes[2] == 0x67 && bytes[3] == 0x53 { return "ogg" } // OggS
            if bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 { return "wav" } // RIFF
        }
        if bytes.count >= 8 && bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79 && bytes[7] == 0x70 {
            return "m4a" // ftyp
        }
        return nil
    }

    @discardableResult
    func download(song: Song, using client: NavidromeClient) async -> Bool {
        if isDownloaded(song.id) { return true }
        guard !activeDownloads.contains(song.id) else { return false }
        guard let url = client.streamURL(songId: song.id) else { return false }

        activeDownloads.insert(song.id)

        // Attempt 1
        if await performDownloadOnce(song: song, url: url) {
            await downloadAssets(for: song, using: client)
            activeDownloads.remove(song.id)
            return true
        }

        // Retry 1: immediately
        if await performDownloadOnce(song: song, url: url) {
            await downloadAssets(for: song, using: client)
            activeDownloads.remove(song.id)
            return true
        }

        activeDownloads.remove(song.id)

        // Retry 2: automatically a while later (20 seconds) in the background
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard let self, !self.isDownloaded(song.id), !self.activeDownloads.contains(song.id) else { return }
            self.activeDownloads.insert(song.id)
            if await self.performDownloadOnce(song: song, url: url) {
                await self.downloadAssets(for: song, using: client)
            }
            self.activeDownloads.remove(song.id)
        }
        return false
    }

    private func performDownloadOnce(song: Song, url: URL) async -> Bool {
        do {
            let (tempURL, response) = try await downloadSession.download(from: url)
            defer { try? FileManager.default.removeItem(at: tempURL) }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return false
            }
            let fileSize = (try? tempURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard fileSize > 0 else { return false }
            if response.expectedContentLength > 0 && Int64(fileSize) != response.expectedContentLength {
                return false
            }
            let ext = detectExtension(at: tempURL) ?? normalizedExtension(song.suffix)
            let dest = baseDir.appendingPathComponent("\(safeName(song.id)).\(ext)")
            if FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.moveItem(at: tempURL, to: dest)
            if !downloadedSongs.contains(where: { $0.id == song.id }) {
                downloadedSongs.insert(song, at: 0)
                downloadedSongIds.insert(song.id)
                saveManifest()
            }
            if !isDownloadingLibrary {
                refreshDownloadedBytes()
            }
            return true
        } catch {
            print("Download attempt failed for \(song.title): \(error)")
            return false
        }
    }

    func downloadEntireLibrary(using client: NavidromeClient, forceRefreshAssets: Bool = false) {
        guard !isDownloadingLibrary else { return }
        backfillTask?.cancel()
        backfillTask = nil
        isBackfillingAssets = false

        isDownloadingLibrary = true
        libraryCompletedCount = 0
        libraryFailedSongs = []
        libraryTotalCount = 0
        downloadStatusText = "Loading library…"

        libraryTask = Task {
            defer {
                isDownloadingLibrary = false
                downloadStatusText = ""
                libraryTask = nil
                refreshDownloadedBytes()
            }
            guard let allSongs = try? await client.fetchAllLibrarySongs(limit: 10000) else { return }
            let remaining = allSongs.filter { !isDownloaded($0.id) }
            libraryTotalCount = allSongs.count
            libraryCompletedCount = allSongs.count - remaining.count

            // Phase 1: Download missing audio tracks (plus their art & lyrics)
            for song in remaining {
                if Task.isCancelled { break }
                downloadStatusText = "Downloading \(libraryCompletedCount + libraryFailedSongs.count + 1) of \(libraryTotalCount) songs…"
                let ok = await download(song: song, using: client)
                if ok {
                    libraryCompletedCount += 1
                } else {
                    libraryFailedSongs.append(song)
                }
            }

            // Phase 2: Ensure album art & lyrics are saved for every downloaded song (with visible progress)
            if !Task.isCancelled {
                let assetTargets = downloadedSongs.filter { forceRefreshAssets ? true : needsOfflineAssets(for: $0) }
                if !assetTargets.isEmpty {
                    await downloadAssetsBatch(assetTargets, using: client, forceLyricsRetry: forceRefreshAssets, reportProgress: true)
                }
            }

            // Phase 3: Cache playlists, playlist track lists, and Favorites for offline browsing
            if !Task.isCancelled {
                downloadStatusText = "Saving playlists & favorites offline…"
                await syncOfflineMetadata(using: client)
            }
        }
    }

    func retryFailedLibraryDownloads(using client: NavidromeClient) {
        guard !isDownloadingLibrary, !libraryFailedSongs.isEmpty else { return }
        backfillTask?.cancel()
        backfillTask = nil
        isBackfillingAssets = false
        isDownloadingLibrary = true

        let targets = libraryFailedSongs
        libraryFailedSongs = []
        libraryTotalCount = targets.count
        libraryCompletedCount = 0
        downloadStatusText = "Retrying \(targets.count) failed tracks…"

        libraryTask = Task {
            defer {
                isDownloadingLibrary = false
                downloadStatusText = ""
                libraryTask = nil
                refreshDownloadedBytes()
            }
            for song in targets {
                if Task.isCancelled { break }
                downloadStatusText = "Retrying \(libraryCompletedCount + libraryFailedSongs.count + 1) of \(libraryTotalCount) failed tracks…"
                let ok = await download(song: song, using: client)
                if ok {
                    libraryCompletedCount += 1
                } else {
                    libraryFailedSongs.append(song)
                }
            }
        }
    }

    /// Wipes all downloaded audio, album art, lyrics, and cached metadata, then re-downloads the entire library fresh.
    func resetAndRedownloadEntireLibrary(using client: NavidromeClient) {
        clearAll()
        downloadEntireLibrary(using: client, forceRefreshAssets: true)
    }

    func cancelLibraryDownload() {
        libraryTask?.cancel()
        libraryTask = nil
        backfillTask?.cancel()
        backfillTask = nil
        isDownloadingLibrary = false
        isBackfillingAssets = false
        downloadStatusText = ""
    }

    func removeDownload(songId: String) {
        let removedSong = downloadedSongs.first { $0.id == songId }
        let safe = safeName(songId)
        for ext in knownExtensions + ["audio"] {
            let url = baseDir.appendingPathComponent("\(safe).\(ext)")
            if FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        let lyricsFile = lyricsDir.appendingPathComponent("\(safe).json")
        if FileManager.default.fileExists(atPath: lyricsFile.path) {
            try? FileManager.default.removeItem(at: lyricsFile)
        }
        checkedLyricsSongIds.remove(songId)
        downloadedSongs.removeAll { $0.id == songId }
        downloadedSongIds.remove(songId)
        // Remove cached cover art only if no other downloaded song shares it
        if let artId = removedSong?.coverArt, !artId.isEmpty,
           !downloadedSongs.contains(where: { $0.coverArt == artId }) {
            let artFile = artworkDir.appendingPathComponent("\(safeName(artId)).img")
            if FileManager.default.fileExists(atPath: artFile.path) {
                try? FileManager.default.removeItem(at: artFile)
            }
        }
        if let albumId = removedSong?.albumId, !albumId.isEmpty,
           !downloadedSongs.contains(where: { $0.albumId == albumId }) {
            let albumArtFile = artworkDir.appendingPathComponent("\(safeName("al-\(albumId)")).img")
            if FileManager.default.fileExists(atPath: albumArtFile.path) {
                try? FileManager.default.removeItem(at: albumArtFile)
            }
        }
        saveManifest()
        saveLyricsChecked()
        refreshDownloadedBytes()
    }

    func clearAll() {
        cancelLibraryDownload()
        bytesRefreshTask?.cancel()
        bytesRefreshTask = nil
        let fm = FileManager.default
        for song in downloadedSongs {
            let safe = safeName(song.id)
            for ext in knownExtensions + ["audio"] {
                let url = baseDir.appendingPathComponent("\(safe).\(ext)")
                try? fm.removeItem(at: url)
            }
        }
        // Clean out artwork, lyrics, and metadata directories completely
        for dir in [artworkDir, lyricsDir, playlistTracksDir] {
            if let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for file in files {
                    try? fm.removeItem(at: file)
                }
            }
        }
        try? fm.removeItem(at: lyricsCheckedURL)
        try? fm.removeItem(at: playlistsManifestURL)
        try? fm.removeItem(at: starredIdsURL)

        downloadedSongs = []
        downloadedSongIds = []
        libraryFailedSongs = []
        checkedLyricsSongIds = []
        cachedPlaylists = []
        cachedStarredSongIds = []
        totalDownloadedBytes = 0
        saveManifest()
    }

    private func loadManifest() {
        guard let data = try? Data(contentsOf: manifestURL),
              let songs = try? JSONDecoder().decode([Song].self, from: data) else { return }
        downloadedSongs = songs
        // Trigger migration of any legacy .audio files and drop missing files
        downloadedSongs = songs.filter { localFileURL(for: $0.id) != nil }
        downloadedSongIds = Set(downloadedSongs.map(\.id))
        saveManifest()
    }

    private func loadMetadataCaches() {
        if let data = try? Data(contentsOf: playlistsManifestURL),
           let decoded = try? JSONDecoder().decode([Playlist].self, from: data) {
            cachedPlaylists = decoded
        }
        if let data = try? Data(contentsOf: starredIdsURL),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            cachedStarredSongIds = Set(decoded)
        }
        if let data = try? Data(contentsOf: lyricsCheckedURL),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            checkedLyricsSongIds = Set(decoded)
        }
    }

    private func saveManifest() {
        if let data = try? JSONEncoder().encode(downloadedSongs) {
            try? data.write(to: manifestURL, options: .atomic)
        }
    }

    private func saveLyricsChecked() {
        if let data = try? JSONEncoder().encode(Array(checkedLyricsSongIds)) {
            try? data.write(to: lyricsCheckedURL, options: .atomic)
        }
    }
}
