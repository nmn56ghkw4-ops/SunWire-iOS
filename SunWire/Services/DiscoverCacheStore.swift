import Foundation
import Combine

/// Persisted pool of pre-built Discover mixes & occasional spotlights ready for instant offline sampling.
struct DiscoverMixPoolState: Codable {
    var pool: [DiscoverPlaylist]
    var activeIds: [String]
    var recentlyShownIds: [String]
    var lastCycleAt: Date
    var lastPoolBuildAt: Date
}

@MainActor
final class DiscoverCacheStore: ObservableObject {
    @Published private(set) var cachedDays: [DiscoverDayPlan] = []
    @Published private(set) var activePlaylists: [DiscoverPlaylist] = []
    @Published private(set) var cachedPoolCount: Int = 0
    @Published private(set) var isRefreshing: Bool = false

    /// Target number of cached lists stored locally on device so the user always has a massive pool to sample.
    private let targetPoolSize = 64
    /// How many picks are shown on the homepage at a time.
    private let visibleCount = 6
    /// Tracks per multi-artist mix.
    private let tracksPerMix = 12
    /// Auto-cycle Today's Picks every 4 hours (6 fresh rotations per day).
    private let autoCycleInterval: TimeInterval = 4 * 60 * 60
    /// Refresh stale entries in the pool every 3 days when online.
    private let poolRefreshInterval: TimeInterval = 3 * 24 * 60 * 60

    private var poolState = DiscoverMixPoolState(
        pool: [],
        activeIds: [],
        recentlyShownIds: [],
        lastCycleAt: .distantPast,
        lastPoolBuildAt: .distantPast
    )
    private var retryAfter = Date.distantPast
    private var refreshTask: Task<Void, Never>? = nil

    private let cacheFileURL: URL

    private static var defaultCacheURL: URL {
        let fm = FileManager.default
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("lemonwire_discover_mix_pool_v3.json")
    }

    private static let dayFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    private static let libraryMixTitles: [String] = [
        "Personal Mix",
        "Fresh Blend",
        "Deep Cuts Mix",
        "Late Night Blend",
        "Road Trip Mix",
        "Vinyl Crate Mix",
        "Afternoon Spin",
        "Discovery Mix",
        "Soundcheck Blend",
        "Weekend Rotation",
        "Tape Deck Mix",
        "After Hours Mix",
        "Hidden Gems Mix",
        "Radio Blend",
        "Night Drive Mix",
        "Daily Shuffle Mix",
        "Analog Blend",
        "Upbeat Mix",
        "Backstage Mix",
        "Curated Blend",
        "Sonic Detour",
        "Golden Hour Mix",
        "Off The Beaten Path",
        "Crate Digger Mix"
    ]

    init(cacheFileURL: URL? = nil) {
        self.cacheFileURL = cacheFileURL ?? Self.defaultCacheURL
        loadFromDisk()
        cycleIfDue()
    }

    var todayKey: String {
        Self.dayFormatter.string(from: Date())
    }

    var todaysPlaylists: [DiscoverPlaylist] {
        if !activePlaylists.isEmpty {
            return activePlaylists
        }
        if let match = cachedDays.first(where: { $0.dateKey == todayKey }) {
            return match.playlists
        }
        return cachedDays.first?.playlists ?? []
    }

    /// Backwards-compatible count of cached "days" (derived from cached mix pool size).
    var readyDaysCount: Int {
        guard cachedPoolCount > 0 else { return 0 }
        return max(1, cachedPoolCount / visibleCount)
    }

    func loadFromDisk() {
        guard let data = try? Data(contentsOf: cacheFileURL),
              let decoded = try? JSONDecoder().decode(DiscoverMixPoolState.self, from: data) else {
            return
        }
        poolState = decoded
        // Old title searches must never reach a view, even if the device is offline
        // or the catalog stops answering halfway through a rebuild.
        var ids = Set<String>()
        poolState.pool = Array(decoded.pool.filter {
            !$0.tracks.isEmpty && !MixCatalog.isKeywordMix($0) && ids.insert($0.id).inserted
        }.prefix(targetPoolSize))
        ids = Set(poolState.pool.map(\.id))
        var selected = Set<String>()
        poolState.activeIds = Array(decoded.activeIds.filter {
            ids.contains($0) && selected.insert($0).inserted
        }.prefix(visibleCount))
        poolState.recentlyShownIds = decoded.recentlyShownIds.filter(ids.contains)

        if poolState.activeIds.count < decoded.activeIds.count {
            // Keep unaffected picks in place and fill the gaps from valid offline mixes.
            let remaining = poolState.pool.filter { !selected.contains($0.id) }
            let recent = Set(poolState.recentlyShownIds)
            let candidates = remaining.filter { !recent.contains($0.id) } + remaining.filter { recent.contains($0.id) }
            var hasSpotlight = poolState.activeIds.contains { $0.hasPrefix("spotlight-") }
            for mix in candidates {
                guard poolState.activeIds.count < visibleCount else { break }
                if mix.id.hasPrefix("spotlight-") {
                    if hasSpotlight { continue }
                    hasSpotlight = true
                }
                poolState.activeIds.append(mix.id)
                poolState.recentlyShownIds.append(mix.id)
            }
        }
        if poolState.activeIds.isEmpty { poolState.lastCycleAt = .distantPast }
        if poolState.pool.count != decoded.pool.count || poolState.activeIds != decoded.activeIds ||
            poolState.recentlyShownIds != decoded.recentlyShownIds {
            saveToDisk()
        }
        syncPublishedActive()
    }

    /// Automatically cycles the displayed picks if more than `autoCycleInterval` (4 hours) has elapsed.
    func cycleIfDue() {
        guard !poolState.pool.isEmpty else { return }
        if activePlaylists.isEmpty || Date().timeIntervalSince(poolState.lastCycleAt) >= autoCycleInterval {
            cyclePicksNow()
        }
    }

    nonisolated static func rotation(_ pool: [DiscoverPlaylist], active: Set<String>,
                                    recent: Set<String>, count: Int, includeSpotlight: Bool) -> [DiscoverPlaylist] {
        guard count > 0 else { return [] }
        let ordered = pool.filter { !recent.contains($0.id) && !active.contains($0.id) }
            + pool.filter { recent.contains($0.id) && !active.contains($0.id) }
            + pool.filter { active.contains($0.id) }
        var picked = Array(ordered.filter { !$0.id.hasPrefix("spotlight-") }.prefix(count))
        if let spot = ordered.first(where: { $0.id.hasPrefix("spotlight-") }),
           picked.count < count || (!active.contains(spot.id) && includeSpotlight) {
            if picked.count == count { picked.removeLast() }
            picked.append(spot)
        }
        return picked
    }

    /// Instantly samples a fresh batch of mixes from the local cached pool (works 100% offline).
    func cyclePicksNow() {
        guard !poolState.pool.isEmpty else { return }

        let picked = Self.rotation(poolState.pool.shuffled(), active: Set(poolState.activeIds),
                                   recent: Set(poolState.recentlyShownIds), count: visibleCount,
                                   includeSpotlight: Int.random(in: 0..<3) == 0)
        poolState.activeIds = picked.shuffled().map(\.id)
        poolState.recentlyShownIds.append(contentsOf: poolState.activeIds)
        let maxRecent = max(visibleCount * 2, poolState.pool.count - visibleCount)
        if poolState.recentlyShownIds.count > maxRecent {
            poolState.recentlyShownIds = Array(poolState.recentlyShownIds.suffix(maxRecent))
        }
        poolState.lastCycleAt = Date()

        syncPublishedActive()
        saveToDisk()
        prewarmArt(for: activePlaylists)
    }

    /// Ensures a large local pool of cached multi-artist mixes (and occasional spotlights) is ready to sample anytime.
    /// Keeps the original method name for backwards compatibility with existing call sites.
    func ensureSevenDaysCached(
        using client: NavidromeClient,
        catalog: LemonWireRequestClient,
        forceTodayRefresh: Bool = false
    ) async {
        // Cycle immediately if due or forced while we top up the pool in the background
        if forceTodayRefresh && !poolState.pool.isEmpty {
            cyclePicksNow()
        } else {
            cycleIfDue()
        }

        guard !isRefreshing, forceTodayRefresh || Date() >= retryAfter else { return }
        let needsTopUp = poolState.pool.count < targetPoolSize
        let isStale = Date().timeIntervalSince(poolState.lastPoolBuildAt) >= poolRefreshInterval
        guard forceTodayRefresh || needsTopUp || isStale else { return }

        retryAfter = Date().addingTimeInterval(1800)
        isRefreshing = true
        let task = Task { @MainActor in
            await self.runBuildMixPool(using: client, catalog: catalog, forceRefresh: forceTodayRefresh)
        }
        refreshTask = task
        await task.value
        if refreshTask == task { refreshTask = nil }
    }

    private func runBuildMixPool(
        using client: NavidromeClient,
        catalog: LemonWireRequestClient,
        forceRefresh: Bool
    ) async {
        defer { isRefreshing = false }

        // Gather existing library songs so we ONLY recommend songs NOT in the user's library
        guard let existingSongs = try? await client.fetchAllLibrarySongs(limit: 25_000) else {
            retryAfter = Date().addingTimeInterval(60)
            return
        }
        guard !Task.isCancelled else { return }
        let ownedKeys = await Task.detached(priority: .utility) {
            Set(existingSongs.map { MixCatalog.key(title: $0.title, artist: $0.artist) })
        }.value
        guard !Task.isCancelled else { return }

        // Weight artists by play/library count while keeping variety
        var artistCounts: [String: Int] = [:]
        for song in existingSongs {
            let artist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !artist.isEmpty, artist != "Unknown Artist", artist != "Various Artists" else { continue }
            let genre = (song.genre ?? "").lowercased()
            if genre.contains("audiobook") || genre.contains("podcast") || genre.contains("spoken") { continue }
            artistCounts[artist, default: 0] += 1
        }
        let sortedLibraryArtists = artistCounts
            .sorted { $0.value > $1.value }
            .map(\.key)

        let fallbackArtists = [
            "Glass Animals", "Fleetwood Mac", "Steely Dan", "Capital Cities", "Talking Heads",
            "Red Hot Chili Peppers", "OneRepublic", "Green Day", "Paramore", "Bob Seger",
            "Electric Light Orchestra", "Tom Petty", "Dire Straits", "Rush", "Boston",
            "Zac Brown Band", "Lady Gaga", "Supertramp", "Hall & Oates", "Earth Wind & Fire"
        ]
        let seedArtists = (sortedLibraryArtists.count >= 6 ? sortedLibraryArtists : (sortedLibraryArtists + fallbackArtists))
        let uniqueSeedArtists = Array(NSOrderedSet(array: seedArtists)) as? [String] ?? fallbackArtists

        // Cache per-query search results during this build pass so we build 60+ mixes cleanly and fast
        var queryCache: [String: [ITunesSearchTrack]] = [:]
        var searchFailed = false
        func fetchQuery(_ q: String) async -> [ITunesSearchTrack] {
            let key = q.lowercased()
            if let hit = queryCache[key] { return hit }
            guard !Task.isCancelled, !searchFailed else { return [] }
            do {
                if !queryCache.isEmpty {
                    try await Task.sleep(for: .seconds(queryCache.count < 12 ? 7 : 4))
                }
                let results = try await catalog.searchCatalog(query: q, artistOnly: true)
                queryCache[key] = results
                return results
            } catch {
                searchFailed = true
                return []
            }
        }

        func themedMix(_ recipe: MixCatalog.Recipe, title: String) async -> DiscoverPlaylist? {
            var buckets: [[ITunesSearchTrack]] = []
            for (artist, song) in recipe.artists.shuffled() {
                let candidates = await fetchQuery(artist)
                guard !searchFailed, !Task.isCancelled else { return nil }
                let ranked = MixCatalog.ranked(candidates, artist: artist, signature: song, excluding: ownedKeys)
                if !ranked.isEmpty { buckets.append(ranked) }
                if buckets.reduce(0, { $0 + min(2, $1.count) }) >= tracksPerMix { break }
            }
            guard buckets.count >= 4 else { return nil }
            return buildMultiArtistMix(idPrefix: MixCatalog.prefix, title: title,
                                       subtitleSeedArtists: nil, buckets: buckets, ownedKeys: ownedKeys)
        }

        let protected = Set(poolState.activeIds)
        var replaceable = poolState.pool.filter { !protected.contains($0.id) }.shuffled()
        let needed = poolState.pool.count < targetPoolSize ? targetPoolSize - poolState.pool.count : 18
        var existingTitles = Set(poolState.pool.map(\.title))
        var shuffledArtists = uniqueSeedArtists.shuffled()
        let recipes = MixCatalog.prioritizedRecipes(artistCounts: artistCounts)
        let shuffledLibraryTitles = Self.libraryMixTitles.shuffled()
        var artistCursor = 0
        var recipeCursor = 0
        var titleCursor = 0
        var builtCount = 0

        // Target composition: ~45% Multi-Artist Library Mixes, ~40% Genre/Mood Mixes, ~15% Occasional Artist/Album Spotlights
        for slot in 0..<needed {
            guard !Task.isCancelled else { return }

            let kindRoll = slot % 7
            let playlist: DiscoverPlaylist?

            if kindRoll == 6 {
                // ~14% Occasional Artist / Album Spotlight
                let seed = shuffledArtists[artistCursor % shuffledArtists.count]
                artistCursor += 1
                let results = MixCatalog.ranked(await fetchQuery(seed), artist: seed, excluding: ownedKeys)
                playlist = buildSpotlight(seed: seed, results: results, ownedKeys: ownedKeys)
            } else if kindRoll % 2 == 0 {
                // ~43% Multi-Artist Library Blend (up to 6 different artists from your library interleaved)
                var group: [String] = []
                let groupSize = min(6, shuffledArtists.count)
                for _ in 0..<groupSize {
                    group.append(shuffledArtists[artistCursor % shuffledArtists.count])
                    artistCursor += 1
                    if artistCursor >= shuffledArtists.count {
                        shuffledArtists.shuffle()
                        artistCursor = 0
                    }
                }
                var buckets: [[ITunesSearchTrack]] = []
                for artist in group {
                    let res = MixCatalog.ranked(await fetchQuery(artist), artist: artist, excluding: ownedKeys)
                    if !res.isEmpty { buckets.append(res) }
                }
                let baseTitle = shuffledLibraryTitles[titleCursor % shuffledLibraryTitles.count]
                titleCursor += 1
                let label = existingTitles.contains(baseTitle) ? "\(baseTitle) · Vol. \((slot / 4) + 2)" : baseTitle
                playlist = buildMultiArtistMix(
                    idPrefix: "mix-lib",
                    title: label,
                    subtitleSeedArtists: group,
                    buckets: buckets,
                    ownedKeys: ownedKeys
                )
            } else {
                // ~43% Curated Mood / Genre / Era Mix (multi-query, diverse artists)
                let recipe = recipes[recipeCursor % recipes.count]
                recipeCursor += 1
                let label = existingTitles.contains(recipe.title) ? "\(recipe.title) · Vol. \((slot / 5) + 2)" : recipe.title
                playlist = await themedMix(recipe, title: label)
            }

            guard !Task.isCancelled else { return }
            if searchFailed { break }
            if let playlist, !playlist.tracks.isEmpty {
                if poolState.pool.count >= targetPoolSize {
                    while let victim = replaceable.popLast() {
                        if poolState.activeIds.contains(victim.id) { continue }
                        poolState.pool.removeAll { $0.id == victim.id }
                        break
                    }
                    guard poolState.pool.count < targetPoolSize else { break }
                }
                poolState.pool.append(playlist)
                existingTitles.insert(playlist.title)
                builtCount += 1
                cachedPoolCount = poolState.pool.count

                if activePlaylists.count < visibleCount {
                    cyclePicksNow()
                } else if builtCount % 4 == 0 {
                    saveToDisk()
                }
            }
        }

        guard !Task.isCancelled else { return }
        if searchFailed { retryAfter = Date().addingTimeInterval(120) }
        else if builtCount > 0 { poolState.lastPoolBuildAt = Date() }
        syncPublishedActive()
        saveToDisk()
    }

    private func buildMultiArtistMix(
        idPrefix: String,
        title: String,
        subtitleSeedArtists: [String]?,
        buckets: [[ITunesSearchTrack]],
        ownedKeys: Set<String>
    ) -> DiscoverPlaylist? {
        guard !buckets.isEmpty else { return nil }
        var rankedBuckets = buckets.map(MixCatalog.bucket)
        var tracks: [DiscoverTrack] = []
        var seenTrackIds: Set<Int> = []
        var seenTrackKeys: Set<String> = []
        var artistPerMixCounts: [String: Int] = [:]

        // Round-robin across buckets, capping each artist to max 2 tracks so every mix is genuinely multi-artist
        var madeProgress = true
        while tracks.count < tracksPerMix && madeProgress {
            madeProgress = false
            for idx in rankedBuckets.indices {
                guard tracks.count < tracksPerMix else { break }
                while let item = rankedBuckets[idx].popLast() {
                    guard let preview = item.previewUrl, !preview.isEmpty,
                          let art = item.artworkUrl100, !art.isEmpty,
                          !seenTrackIds.contains(item.trackId) else { continue }
                    let normKey = MixCatalog.key(title: item.trackName, artist: item.artistName)
                    if ownedKeys.contains(normKey) || seenTrackKeys.contains(normKey) { continue }
                    let artistNorm = TrackMatcher.clean(item.artistName)
                    if artistPerMixCounts[artistNorm, default: 0] >= 2 { continue }

                    seenTrackIds.insert(item.trackId)
                    seenTrackKeys.insert(normKey)
                    artistPerMixCounts[artistNorm, default: 0] += 1
                    tracks.append(DiscoverTrack(
                        id: item.trackId,
                        title: item.trackName,
                        artist: item.artistName,
                        album: item.collectionName ?? title,
                        previewUrl: preview,
                        artworkUrl: art,
                        durationSeconds: (item.trackTimeMillis ?? 30_000) / 1000
                    ))
                    madeProgress = true
                    break
                }
            }
        }

        guard tracks.count >= 4 else { return nil }

        let distinctArtists = Array(NSOrderedSet(array: tracks.map(\.artist))) as? [String] ?? []
        let subtitle: String
        if let seeds = subtitleSeedArtists, !seeds.isEmpty {
            let previewNames = distinctArtists.prefix(3).joined(separator: ", ")
            subtitle = "Mix · \(previewNames) & more"
        } else {
            let previewNames = distinctArtists.prefix(3).joined(separator: ", ")
            subtitle = "Mix · \(distinctArtists.count) artists · \(previewNames)"
        }

        return DiscoverPlaylist(
            id: "\(idPrefix)-\(UUID().uuidString.prefix(8))",
            title: title,
            subtitle: subtitle,
            coverArtworkUrl: tracks.first?.artworkUrl,
            tracks: tracks
        )
    }

    private func buildSpotlight(
        seed: String,
        results: [ITunesSearchTrack],
        ownedKeys: Set<String>
    ) -> DiscoverPlaylist? {
        var tracks: [DiscoverTrack] = []
        var seenIds: Set<Int> = []
        var seenKeys: Set<String> = []
        for item in results {
            guard let preview = item.previewUrl, !preview.isEmpty,
                  let art = item.artworkUrl100, !art.isEmpty,
                  !seenIds.contains(item.trackId) else { continue }
            let normKey = MixCatalog.key(title: item.trackName, artist: item.artistName)
            if ownedKeys.contains(normKey) || seenKeys.contains(normKey) { continue }
            seenIds.insert(item.trackId)
            seenKeys.insert(normKey)
            tracks.append(DiscoverTrack(
                id: item.trackId,
                title: item.trackName,
                artist: item.artistName,
                album: item.collectionName ?? seed,
                previewUrl: preview,
                artworkUrl: art,
                durationSeconds: (item.trackTimeMillis ?? 30_000) / 1000
            ))
            if tracks.count >= 10 { break }
        }
        guard tracks.count >= 4 else { return nil }
        return DiscoverPlaylist(
            id: "spotlight-\(UUID().uuidString.prefix(8))",
            title: "Spotlight: \(seed)",
            subtitle: "Artist highlights · \(tracks.count) unheard tracks",
            coverArtworkUrl: tracks.first?.artworkUrl,
            tracks: tracks
        )
    }

    private func syncPublishedActive() {
        let byId = Dictionary(poolState.pool.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let resolved = poolState.activeIds.compactMap { byId[$0] }
        activePlaylists = resolved.isEmpty ? Array(poolState.pool.prefix(visibleCount)) : resolved
        cachedPoolCount = poolState.pool.count
        if !activePlaylists.isEmpty {
            cachedDays = [DiscoverDayPlan(dateKey: todayKey, generatedAt: poolState.lastCycleAt, playlists: activePlaylists)]
        } else {
            cachedDays = []
        }
    }

    private func prewarmArt(for playlists: [DiscoverPlaylist]) {
        let artURLs = playlists.compactMap(\.coverURL)
        Task.detached(priority: .utility) {
            for url in artURLs {
                _ = try? await URLSession.shared.data(from: url)
            }
        }
    }

    func clearCache() {
        refreshTask?.cancel()
        refreshTask = nil
        retryAfter = .distantPast
        poolState = DiscoverMixPoolState(
            pool: [],
            activeIds: [],
            recentlyShownIds: [],
            lastCycleAt: .distantPast,
            lastPoolBuildAt: .distantPast
        )
        cachedDays = []
        activePlaylists = []
        cachedPoolCount = 0
        try? FileManager.default.removeItem(at: cacheFileURL)
    }

    private func saveToDisk() {
        if let data = try? JSONEncoder().encode(poolState) {
            try? data.write(to: cacheFileURL, options: .atomic)
        }
    }
}
