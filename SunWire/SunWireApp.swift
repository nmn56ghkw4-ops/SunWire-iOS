import SwiftUI
import Combine

@MainActor
final class AppState: ObservableObject {
    @Published var isSignedIn: Bool = false
    @Published var isDarkMode: Bool {
        didSet { UserDefaults.standard.set(isDarkMode, forKey: "lemonwire_dark_mode") }
    }
    @Published var isWheelMode: Bool = false
    @Published var wheelStartInNowPlaying: Bool = false
    @Published var playlists: [Playlist] = []
    @Published var homeBooks: [Album] = []
    @Published var recentlyAddedAlbums: [Album] = []
    @Published var toastMessage: String? = nil
    @Published var hiddenDeletedSongIds: Set<String> = []
    @Published var newMusicEntries: [NewMusicEntry] = []
    @Published var pendingPlaylistAdditions: [PendingPlaylistAddition] = []
    @Published var isServerReachable: Bool = true
    @Published var isCheckingReachability: Bool = false
    @Published var autoDownloadNewSongs: Bool {
        didSet { UserDefaults.standard.set(autoDownloadNewSongs, forKey: "lemonwire_auto_offline_new") }
    }
    @Published var newMusicRetentionDays: Int {
        didSet {
            UserDefaults.standard.set(newMusicRetentionDays, forKey: "lemonwire_new_music_days")
            pruneExpiredNewMusic()
        }
    }

    let client = NavidromeClient()
    let lemonWire = LemonWireRequestClient()
    let player = AudioPlayerEngine()
    let discoverCache = DiscoverCacheStore()
    let offlineStore = OfflineDownloadStore()
    let podcastStore = PodcastStore()
    let podcastRecommendations = PodcastRecommendationEngine()

    private let deletedIdsKey = "lemonwire_deleted_song_ids_v1"
    private let newMusicKey = "lemonwire_new_music_entries_v1"
    private let pendingPlaylistKey = "lemonwire_pending_playlist_adds_v1"
    private var cancellables: Set<AnyCancellable> = []
    private var offlineSyncTask: Task<Void, Never>? = nil
    private var toastId: UUID = UUID()

    var palette: RetroPalette {
        isDarkMode ? .dark : .cream
    }

    init() {
        if UserDefaults.standard.object(forKey: "lemonwire_dark_mode") == nil {
            self.isDarkMode = true
        } else {
            self.isDarkMode = UserDefaults.standard.bool(forKey: "lemonwire_dark_mode")
        }

        let savedDays = UserDefaults.standard.integer(forKey: "lemonwire_new_music_days")
        self.newMusicRetentionDays = (savedDays == 60) ? 60 : 30

        if UserDefaults.standard.object(forKey: "lemonwire_auto_offline_new") == nil {
            self.autoDownloadNewSongs = true
        } else {
            self.autoDownloadNewSongs = UserDefaults.standard.bool(forKey: "lemonwire_auto_offline_new")
        }

        if let savedDeleted = UserDefaults.standard.stringArray(forKey: deletedIdsKey) {
            self.hiddenDeletedSongIds = Set(savedDeleted)
        }

        if let nmData = UserDefaults.standard.data(forKey: newMusicKey),
           let decoded = try? JSONDecoder().decode([NewMusicEntry].self, from: nmData) {
            self.newMusicEntries = decoded
            pruneExpiredNewMusic()
        }

        if let pendingData = UserDefaults.standard.data(forKey: pendingPlaylistKey),
           let decoded = try? JSONDecoder().decode([PendingPlaylistAddition].self, from: pendingData) {
            self.pendingPlaylistAdditions = decoded
        }

        player.attach(client: client, offlineStore: offlineStore, podcastStore: podcastStore)
        player.restorePlaybackStateIfNeeded()
        self.playlists = offlineStore.cachedPlaylists

        // Forward nested ObservableObject changes so the bottom Now Playing pill & all views update live!
        player.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        discoverCache.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        offlineStore.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        podcastStore.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        if let saved = ServerCredentials.load() {
            client.updateCredentials(saved)
            isSignedIn = true
        }
    }

    func signIn(with creds: ServerCredentials) async throws {
        try await client.ping(credentials: creds)
        client.updateCredentials(creds)
        ServerCredentials.save(creds)
        isSignedIn = true
        isServerReachable = true
        await bootstrapLibrary()
    }

    func signOut() {
        player.stopSample()
        player.clearPlaybackState()
        offlineSyncTask?.cancel()
        offlineSyncTask = nil
        ServerCredentials.clear()
        client.updateCredentials(nil)
        discoverCache.clearCache()
        offlineStore.saveCachedPlaylists([])
        newMusicEntries = []
        UserDefaults.standard.removeObject(forKey: newMusicKey)
        pendingPlaylistAdditions = []
        UserDefaults.standard.removeObject(forKey: pendingPlaylistKey)
        hiddenDeletedSongIds = []
        UserDefaults.standard.removeObject(forKey: deletedIdsKey)
        playlists = []
        homeBooks = []
        recentlyAddedAlbums = []
        isWheelMode = false
        isSignedIn = false
        isServerReachable = true
        isCheckingReachability = false
    }

    func checkServerReachability() async {
        guard isSignedIn, let creds = client.credentials else { return }
        isCheckingReachability = true
        defer { isCheckingReachability = false }
        do {
            try await client.ping(credentials: creds)
            isServerReachable = true
        } catch {
            isServerReachable = false
        }
    }

    func bootstrapLibrary() async {
        await checkServerReachability()
        await refreshPlaylists()
        if isServerReachable {
            await reconcilePendingPlaylistAdditions()
            await refreshHomeShelves()
            offlineStore.backfillOfflineAssets(using: client)
            Task {
                await offlineStore.syncOfflineMetadata(using: client)
            }
            if autoDownloadNewSongs {
                await autoDownloadNewlyAddedSongs()
            }
        }
    }

    func refreshHomeShelves() async {
        guard isSignedIn else { return }
        async let newestTask = client.fetchAlbumList(type: "newest", size: 12)
        if let n = try? await newestTask {
            recentlyAddedAlbums = n
        }
    }

    /// Automatically downloads any newly added songs (from Today's Picks / Search LemonWire or recently added Navidrome albums)
    /// so they are ready for offline play even when Tailscale is turned off.
    func autoDownloadNewlyAddedSongs() async {
        guard isSignedIn, autoDownloadNewSongs else { return }
        var songsToDownload: [Song] = []
        var seenIds: Set<String> = []
        var fetchedAllSongs: [Song]? = nil

        // 1. Match any pending New Music entries against Navidrome
        if !newMusicEntries.isEmpty || !pendingPlaylistAdditions.isEmpty {
            fetchedAllSongs = try? await client.fetchAllLibrarySongs(limit: 5000)
        }
        if let allSongs = fetchedAllSongs, !newMusicEntries.isEmpty {
            var songsByKey: [String: Song] = [:]
            for s in allSongs {
                let k = TrackMatcher.normalizedKey(title: s.title, artist: s.artist)
                if songsByKey[k] == nil {
                    songsByKey[k] = s
                }
            }
            var matchedSongIds: Set<String> = []
            for entry in newMusicEntries {
                let key = TrackMatcher.normalizedKey(title: entry.title, artist: entry.artist)
                let matched = songsByKey[key] ?? allSongs.first(where: {
                    TrackMatcher.matches(
                        titleA: entry.title,
                        artistA: entry.artist,
                        titleB: $0.title,
                        artistB: $0.artist
                    )
                })
                guard let s = matched else { continue }
                if !matchedSongIds.contains(s.id),
                   !offlineStore.isDownloaded(s.id),
                   !seenIds.contains(s.id) {
                    seenIds.insert(s.id)
                    matchedSongIds.insert(s.id)
                    songsToDownload.append(s)
                }
            }
        }

        // 2. Also pull any songs from the most recently added albums in Navidrome
        if let newestAlbums = try? await client.fetchAlbumList(type: "newest", size: 10) {
            for album in newestAlbums {
                guard isSignedIn, !Task.isCancelled else { return }
                if let (_, albumSongs) = try? await client.fetchAlbumSongs(albumId: album.id) {
                    for s in albumSongs where !offlineStore.isDownloaded(s.id) && !seenIds.contains(s.id) {
                        seenIds.insert(s.id)
                        songsToDownload.append(s)
                    }
                }
            }
        }

        for song in songsToDownload {
            guard isSignedIn, !Task.isCancelled else { return }
            await offlineStore.download(song: song, using: client)
        }

        if let allSongs = fetchedAllSongs {
            await reconcilePendingPlaylistAdditions(using: allSongs)
        } else {
            await reconcilePendingPlaylistAdditions()
        }
    }

    /// Polls briefly in the background after requesting a song via LemonWire so it downloads offline
    /// as soon as Navidrome finishes indexing it.
    func scheduleOfflineSyncAfterAdd() {
        guard autoDownloadNewSongs || !pendingPlaylistAdditions.isEmpty else { return }
        offlineSyncTask?.cancel()
        offlineSyncTask = Task { [weak self] in
            for delaySec in [15, 45, 120] {
                try? await Task.sleep(nanoseconds: UInt64(delaySec) * 1_000_000_000)
                guard !Task.isCancelled else { return }
                guard let self, self.isSignedIn else { return }
                if self.autoDownloadNewSongs {
                    await self.autoDownloadNewlyAddedSongs()
                } else if !self.pendingPlaylistAdditions.isEmpty {
                    await self.reconcilePendingPlaylistAdditions()
                }
            }
        }
    }

    // MARK: - Pending Playlist Additions

    private func savePendingPlaylistAdditions() {
        if let data = try? JSONEncoder().encode(pendingPlaylistAdditions) {
            UserDefaults.standard.set(data, forKey: pendingPlaylistKey)
        }
    }

    private func normalizedMatchKey(title: String, artist: String) -> String {
        TrackMatcher.normalizedKey(title: title, artist: artist)
    }

    func queuePendingPlaylistAddition(playlistId: String, playlistName: String, title: String, artist: String) {
        let trackKey = normalizedMatchKey(title: title, artist: artist)
        let id = "\(playlistId)|\(trackKey)"
        let addition = PendingPlaylistAddition(
            id: id,
            playlistId: playlistId,
            playlistName: playlistName,
            trackKey: trackKey,
            title: title,
            artist: artist,
            addedAt: Date()
        )
        pendingPlaylistAdditions.removeAll { $0.id == id }
        pendingPlaylistAdditions.append(addition)
        savePendingPlaylistAdditions()
        scheduleOfflineSyncAfterAdd()
    }

    func reconcilePendingPlaylistAdditions(using preloadedSongs: [Song]? = nil) async {
        guard isSignedIn, !pendingPlaylistAdditions.isEmpty else { return }

        let cutoff = Calendar.current.date(byAdding: .day, value: -14, to: Date()) ?? Date.distantPast
        let originalCount = pendingPlaylistAdditions.count
        pendingPlaylistAdditions.removeAll { $0.addedAt < cutoff }
        if pendingPlaylistAdditions.count != originalCount {
            savePendingPlaylistAdditions()
        }
        guard !pendingPlaylistAdditions.isEmpty else { return }

        let songs: [Song]
        if let preloadedSongs {
            songs = preloadedSongs
        } else {
            guard let fetched = try? await client.fetchAllLibrarySongs(limit: 5000) else { return }
            songs = fetched
        }
        guard !songs.isEmpty else { return }

        var songsByKey: [String: Song] = [:]
        for song in songs {
            let key = normalizedMatchKey(title: song.title, artist: song.artist)
            if songsByKey[key] == nil {
                songsByKey[key] = song
            }
        }

        var itemIdsByPlaylist: [String: [String]] = [:]
        var songIdsByPlaylist: [String: [String]] = [:]
        for item in pendingPlaylistAdditions {
            guard let song = songsByKey[item.trackKey] else { continue }
            itemIdsByPlaylist[item.playlistId, default: []].append(item.id)
            songIdsByPlaylist[item.playlistId, default: []].append(song.id)
        }

        var didReconcile = false
        for (pid, songIds) in songIdsByPlaylist {
            guard let itemIds = itemIdsByPlaylist[pid] else { continue }
            do {
                try await client.addSongsToPlaylist(playlistId: pid, songIds: songIds)
                let reconciledIds = Set(itemIds)
                pendingPlaylistAdditions.removeAll { reconciledIds.contains($0.id) }
                savePendingPlaylistAdditions()
                didReconcile = true
            } catch {
                // Keep these pending additions for a later retry.
            }
        }

        if didReconcile {
            await refreshPlaylists()
        }
    }

    func refreshPlaylists() async {
        if let fetched = try? await client.fetchPlaylists() {
            isServerReachable = true
            playlists = fetched
            offlineStore.saveCachedPlaylists(fetched)
        } else {
            isServerReachable = false
            if playlists.isEmpty {
                playlists = offlineStore.cachedPlaylists
            }
        }
    }

    func enterWheelMode(startInNowPlaying: Bool) {
        wheelStartInNowPlaying = startInNowPlaying
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            isWheelMode = true
        }
    }

    func exitWheelMode() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            isWheelMode = false
        }
    }

    func toggleFavorite(song: Song) async {
        let next = !song.starred
        do {
            try await client.setStarred(id: song.id, isAlbum: false, starred: next)
            player.updateStarredState(songId: song.id, starred: next)
            offlineStore.updateStarredState(songId: song.id, starred: next)
            showToast(next ? "Added to Favorites" : "Removed from Favorites")
        } catch {
            showToast("Could not update favorite")
        }
    }

    func toggleFavorite(album: Album) async {
        let next = !album.starred
        do {
            try await client.setStarred(id: album.id, isAlbum: true, starred: next)
            showToast(next ? "Album Favorited" : "Removed from Favorites")
        } catch {
            showToast("Could not update favorite")
        }
    }

    func permanentlyDeleteSong(_ song: Song) {
        offlineStore.removeDownload(songId: song.id)
        hiddenDeletedSongIds.insert(song.id)
        UserDefaults.standard.set(Array(hiddenDeletedSongIds), forKey: deletedIdsKey)
        showToast("Removed \"\(song.title)\"")
    }

    func recordNewMusic(title: String, artist: String, album: String, artworkUrl: String?) {
        let key = TrackMatcher.normalizedKey(title: title, artist: artist)
        newMusicEntries.removeAll { $0.id == key }
        newMusicEntries.insert(
            NewMusicEntry(id: key, title: title, artist: artist, album: album, artworkUrl: artworkUrl, addedAt: Date()),
            at: 0
        )
        pruneExpiredNewMusic()
    }

    func recordCollection(_ tracks: [CollectionTrack], from item: MusicCollection) {
        let now = Date()
        let entries = tracks.map { track in
            NewMusicEntry(id: TrackMatcher.normalizedKey(title: track.title, artist: track.artist),
                          title: track.title, artist: track.artist, album: item.title,
                          artworkUrl: item.art, addedAt: now)
        }
        let keys = Set(entries.map(\.id))
        newMusicEntries.removeAll { keys.contains($0.id) }
        newMusicEntries.insert(contentsOf: entries, at: 0)
        pruneExpiredNewMusic()
    }

    func pruneExpiredNewMusic() {
        let cutoff = Calendar.current.date(byAdding: .day, value: -newMusicRetentionDays, to: Date()) ?? Date.distantPast
        newMusicEntries.removeAll { $0.addedAt < cutoff }
        if let data = try? JSONEncoder().encode(newMusicEntries) {
            UserDefaults.standard.set(data, forKey: newMusicKey)
        }
    }

    func removeNewMusicEntry(id: String) {
        newMusicEntries.removeAll { $0.id == id }
        pruneExpiredNewMusic()
    }

    @discardableResult
    func requestDiscoverTrack(_ track: DiscoverTrack, then action: String? = nil) async -> Bool {
        await requestLemonWireDownload(
            title: track.title,
            artist: track.artist,
            album: track.album,
            artworkUrl: track.artworkUrl,
            then: action
        )
    }

    /// Sends a download request to LemonWire (:4534) with 2 automatic retries (once immediately, once 20s later)
    /// and automatically records it in New Music for 30/60 days.
    @discardableResult
    func requestLemonWireDownload(
        title: String,
        artist: String,
        album: String,
        artworkUrl: String?,
        then action: String? = nil
    ) async -> Bool {
        guard let creds = client.credentials else { return false }

        // Attempt 1
        var firstError: Error? = nil
        do {
            let msg = try await lemonWire.requestAddToLibrary(
                lemonWireBaseURL: creds.lemonWireURL,
                songTitle: title,
                artistName: artist
            )
            recordNewMusic(title: title, artist: artist, album: album, artworkUrl: artworkUrl)
            scheduleOfflineSyncAfterAdd()
            showToast(action.map { "\($0) • \(msg)" } ?? "\(msg) • Auto-saving offline")
            return true
        } catch {
            firstError = error
        }

        // If the saved request address failed, retry on the known Milltrace service
        // for a Milltrace library, only when the fallback URL actually differs.
        let milltrace = URL(string: ServerCredentials.defaultNavidromeURL)?.host
        let trimmedNav = creds.navidromeURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let baseURL = URL(string: trimmedNav)?.host == milltrace
            ? ServerCredentials.defaultLemonWireURL : creds.lemonWireURL
        let normalizedPrimary = creds.lemonWireURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let normalizedFallback = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))

        if normalizedFallback != normalizedPrimary {
            do {
                let msg = try await lemonWire.requestAddToLibrary(
                    lemonWireBaseURL: baseURL, songTitle: title, artistName: artist)
                recordNewMusic(title: title, artist: artist, album: album, artworkUrl: artworkUrl)
                scheduleOfflineSyncAfterAdd()
                showToast(action.map { "\($0) • \(msg)" } ?? "\(msg) • Auto-saving offline")
                return true
            } catch {
                showToast("\(error.localizedDescription) Retrying in 20s…")
            }
        } else {
            let msg = firstError?.localizedDescription ?? "Request failed."
            showToast("\(msg) Retrying in 20s…")
        }

        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard let self else { return }
            do {
                let msg = try await self.lemonWire.requestAddToLibrary(
                    lemonWireBaseURL: baseURL, songTitle: title, artistName: artist)
                self.recordNewMusic(title: title, artist: artist, album: album, artworkUrl: artworkUrl)
                self.scheduleOfflineSyncAfterAdd()
                self.showToast("Retry succeeded • \(msg)")
            } catch {
                self.showToast(error.localizedDescription)
            }
        }
        return false
    }

    func showToast(_ message: String) {
        let token = UUID()
        toastId = token
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            toastMessage = message
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard let self, self.toastId == token else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                self.toastMessage = nil
            }
        }
    }
}

@main
struct SunWireApp: App {
    @StateObject private var appState = AppState()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if appState.isSignedIn {
                    HomeView()
                        .task(id: scenePhase) {
                            guard scenePhase == .active else { return }
                            var tick = 0
                            while !Task.isCancelled {
                                await appState.podcastStore.synchronize()
                                if tick % 15 == 0 {
                                    Task { await appState.podcastStore.refreshFollowing() }
                                }
                                tick += 1
                                do { try await Task.sleep(for: .seconds(20)) }
                                catch { return }
                            }
                        }
                        .task(id: scenePhase) {
                            guard scenePhase == .active else { return }
                            var nextBookRefresh = Date.distantPast
                            while !Task.isCancelled {
                                Task {
                                    await appState.discoverCache.ensureSevenDaysCached(
                                        using: appState.client, catalog: appState.lemonWire)
                                }
                                if Date() >= nextBookRefresh {
                                    nextBookRefresh = Date().addingTimeInterval(3600)
                                    let books = await appState.client.fetchLibraryAudiobooks()
                                    guard !Task.isCancelled else { return }
                                    if !books.isEmpty { appState.homeBooks = books }
                                }
                                await appState.podcastRecommendations.scanIfDue(
                                    using: appState.podcastStore, audiobooks: appState.homeBooks)
                                do { try await Task.sleep(for: .seconds(300)) }
                                catch { return }
                            }
                        }
                        .task {
                            await appState.bootstrapLibrary()
                        }
                } else {
                    SignInView()
                }
            }
            .environmentObject(appState)
            .preferredColorScheme(appState.isDarkMode ? .dark : .light)
            .onChange(of: scenePhase) { _, phase in
                if phase == .active && appState.isSignedIn {
                    Task {
                        await appState.checkServerReachability()
                        if appState.isServerReachable {
                            appState.offlineStore.backfillOfflineAssets(using: appState.client)
                            await appState.autoDownloadNewlyAddedSongs()
                        }
                    }
                } else if phase == .inactive || phase == .background {
                    appState.player.savePlaybackState()
                    if phase == .background && appState.isSignedIn { appState.podcastStore.scheduleRefresh() }
                }
            }
        }
        .backgroundTask(.appRefresh("com.LocalValue05X.lemonwire.podcast-refresh")) {
            await appState.refreshPodcastsInBackground()
        }
    }
}

extension AppState {
    func refreshPodcastsInBackground() async {
        guard isSignedIn else { return }
        podcastStore.scheduleRefresh()
        await podcastStore.refreshFollowing()
    }
}
