import Foundation
import Combine
import CryptoKit

struct PodcastShow: Identifiable, Codable, Hashable {
    let id: Int
    let title: String
    let author: String
    let feedUrl: String
    let artworkUrl: String
    let genre: String?

    static func canonicalFeedKey(_ rawURL: String) -> String {
        let raw = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: raw) else { return raw }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        if (parts.scheme == "https" && parts.port == 443) ||
            (parts.scheme == "http" && parts.port == 80) { parts.port = nil }
        if parts.percentEncodedPath.isEmpty { parts.path = "/" }
        if parts.percentEncodedQuery == "" { parts.query = nil }
        parts.fragment = nil
        return parts.string ?? raw
    }

    var feedKey: String {
        Self.canonicalFeedKey(feedUrl)
    }

    func normalizedForSync() -> PodcastShow {
        let trimmedFeed = feedUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeArtwork = PodcastEpisode.sanitizedOptionalURL(artworkUrl) ?? ""
        return PodcastShow(
            id: id,
            title: title,
            author: author,
            feedUrl: trimmedFeed,
            artworkUrl: safeArtwork,
            genre: genre
        )
    }

    var artworkURL: URL? { URL(string: artworkUrl) }
}

struct PodcastEpisode: Identifiable, Codable, Hashable {
    let id: String
    let showTitle: String
    let title: String
    let summary: String
    let audioUrl: String
    let artworkUrl: String?
    let publishedAt: Date?
    let durationSeconds: Int

    let feedKey: String
    let guid: String
    let season: Int?
    let episodeNumber: Int?
    let chaptersURL: String?
    let transcriptURL: String?

    static let allowedPlaybackRates: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    static let maxSummaryLength = 1500
    static let maxIntegerValue = 1_000_000_000_000

    static func sanitizedSpeed(_ raw: Float) -> Float {
        guard raw.isFinite else { return 1.0 }
        return allowedPlaybackRates.min(by: { abs($0 - raw) < abs($1 - raw) }) ?? 1.0
    }

    static func sanitizedOptionalURL(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else {
            return nil
        }
        return trimmed
    }

    static func sanitizedFeedURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil else {
            return nil
        }
        return trimmed
    }

    func normalizedForSync() -> PodcastEpisode {
        let safeDuration = min(max(0, durationSeconds), Self.maxIntegerValue)
        let safeSeason = season.flatMap { (0...Self.maxIntegerValue).contains($0) ? $0 : nil }
        let safeEpisode = episodeNumber.flatMap { (0...Self.maxIntegerValue).contains($0) ? $0 : nil }
        let safeSummary = String(summary.prefix(Self.maxSummaryLength))
        let safeAudio = audioUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        return PodcastEpisode(
            id: id,
            showTitle: showTitle,
            title: title,
            summary: safeSummary,
            audioUrl: safeAudio,
            artworkUrl: Self.sanitizedOptionalURL(artworkUrl),
            publishedAt: publishedAt,
            durationSeconds: safeDuration,
            feedKey: feedKey,
            guid: guid,
            season: safeSeason,
            episodeNumber: safeEpisode,
            chaptersURL: Self.sanitizedOptionalURL(chaptersURL),
            transcriptURL: Self.sanitizedOptionalURL(transcriptURL)
        )
    }

    // Match podcast_feed.py byte for byte, even when the enclosure URL rotates.
    static func identity(feed: String, guid: String, title: String, date: String, audio: String) -> String {
        let fallback = !title.isEmpty && !date.isEmpty ? "meta\0" + title + "\0" + date : "url\0" + audio
        let source = feed + "\0" + (guid.isEmpty ? fallback : "guid\0" + guid)
        return SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    var formattedDuration: String {
        guard durationSeconds > 0 else { return "" }
        let hrs = durationSeconds / 3600
        let mins = (durationSeconds % 3600) / 60
        let secs = durationSeconds % 60
        if hrs > 0 { return String(format: "%d:%02d:%02d", hrs, mins, secs) }
        return String(format: "%d:%02d", mins, secs)
    }
}

private struct ITunesPodcastSearchResponse: Decodable {
    let results: [ITunesPodcastRaw]
}

private struct ITunesPodcastRaw: Decodable {
    let collectionId: Int
    let collectionName: String
    let artistName: String
    let feedUrl: String?
    let artworkUrl600: String?
    let artworkUrl100: String?
    let primaryGenreName: String?
}

private struct EpisodeProgress: Codable {
    let seconds: Double
    let played: Bool
    let updated: Date?
}

@MainActor
final class PodcastStore: ObservableObject {
    @Published var offline = PodcastFiles.read()
    @Published var downloading = Set<String>()
    @Published var downloadProblem: String?
    var activePodcastKey: String? { activeKey }
    @Published private(set) var subscriptions: [PodcastShow] = []
    @Published private(set) var savedPositions: [String: Double] = [:]

    @Published private(set) var catalog: [String: [PodcastEpisode]] = [:]
    @Published private(set) var descriptions: [String: String] = [:]
    @Published private var history: [String: EpisodeProgress] = [:]
    private let historyKey = "lemonwire_podcast_history_v2"
    @Published private(set) var syncStatus = "Sync off"
    @Published private(set) var pairing = PodcastPairing.load()
    @Published private var journal = PodcastJournal()
    private var syncing = false
    private var refreshing = false
    private var scheduledChecks: [String: Date] = [:]
    private var loading: [String: Task<[PodcastEpisode], Error>] = [:]
    private var activeKey: String?
    private var superseded = false
    private let session: URLSession
    private var subsURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("LemonWireOffline", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("podcast_subscriptions_v1.json")
    }
    private let positionsKey = "lemonwire_spoken_positions_v1"

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        self.session = URLSession(configuration: cfg)
        load()
        if let data = try? Data(contentsOf: journalURL),
           let saved = try? JSONDecoder().decode(PodcastJournal.self, from: data) {
            journal = saved
        }
        for show in subscriptions { journal.enqueue(.follow(show, true), seed: true) }
        for (key, value) in history {
            journal.enqueue(.progress(key, value.seconds, value.played), seed: true)
        }
        if pairing != nil { syncStatus = "Sync pending" }
    }

    func isSubscribed(_ show: PodcastShow) -> Bool {
        subscriptions.contains { $0.id == show.id || $0.feedKey == show.feedKey }
    }

    func toggleSubscribe(_ show: PodcastShow) {
        if let idx = subscriptions.firstIndex(where: { $0.id == show.id || $0.feedKey == show.feedKey }) {
            let removed = subscriptions.remove(at: idx)
            offline.limits[removed.feedKey] = nil
            offline.alerts.remove(removed.feedKey)
            try? offline.persist()
            queue(.follow(removed, false))
        } else {
            subscriptions.insert(show, at: 0)
            queue(.follow(show, true))
            Task { _ = try? await self.fetchEpisodes(for: show) }
        }
        saveSubscriptions()
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
    }

    // v1 used an unscoped GUID or enclosure URL. Leave that store intact for audiobooks.
    private func importPositions(_ episodes: [PodcastEpisode]) {
        var changed = false
        for episode in episodes {
            let key = "ext:" + episode.id
            let legacy = "ext:" + (episode.guid.isEmpty ? episode.audioUrl : episode.guid)
            if history[key] == nil, let seconds = savedPositions[legacy], seconds.isFinite, seconds >= 5 {
                history[key] = EpisodeProgress(seconds: seconds, played: false, updated: nil)
                journal.enqueue(.progress(key, seconds, false), seed: true)
                changed = true
            }
        }
        if changed { saveHistory(); try? persistJournal() }
    }

    func savePosition(_ seconds: Double, for key: String, completed: Bool = false) {
        guard seconds.isFinite else { return }
        if key.hasPrefix("ext:") {
            if key == activeKey && superseded { return }
            if !completed && seconds < 5 && history[key]?.played == true { return }
            let offset = completed || seconds < 5 ? 0 : seconds
            if history[key]?.seconds == offset && history[key]?.played == completed { return }
            if offset == 0 && !completed && history[key] == nil { return }
            history[key] = EpisodeProgress(seconds: offset,
                                           played: completed, updated: Date())
            saveHistory()
            queue(.progress(key, offset, completed))
            return
        }
        if seconds < 5 {
            savedPositions.removeValue(forKey: key)
        } else {
            savedPositions[key] = seconds
        }
        UserDefaults.standard.set(savedPositions, forKey: positionsKey)
    }

    func position(for key: String) -> Double {
        history[key]?.seconds ?? savedPositions[key] ?? 0
    }

    /// Searches Apple's public Podcasts directory via iTunes Search API (no Apple Music / Podcasts auth required).
    func searchDirectory(query: String) async throws -> [PodcastShow] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [
            URLQueryItem(name: "term", value: q),
            URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "entity", value: "podcast"),
            URLQueryItem(name: "limit", value: "25")
        ]
        guard let url = comps.url else { return [] }
        return try await directoryResults(url)
    }

    func charts() async throws -> [PodcastShow] {
        let chart = URL(string: "https://itunes.apple.com/us/rss/toppodcasts/limit=25/json")!
        let (data, _) = try await session.data(from: chart)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let feed = json?["feed"] as? [String: Any]
        let entries = feed?["entry"] as? [[String: Any]] ?? []
        let ids = entries.compactMap { entry -> Int? in
            let id = entry["id"] as? [String: Any]
            let attrs = id?["attributes"] as? [String: Any]
            return (attrs?["im:id"] as? String).flatMap { Int($0) }
        }
        let values = ids.map { String($0) }.joined(separator: ",")
        guard !ids.isEmpty, let url = URL(string: "https://itunes.apple.com/lookup?id=" + values + "&entity=podcast") else {
            throw URLError(.badServerResponse)
        }
        let shows = try await directoryResults(url)
        return ids.compactMap { id in shows.first { $0.id == id } }
    }

    private func directoryResults(_ url: URL) async throws -> [PodcastShow] {
        let (data, _) = try await session.data(from: url)
        let decoded = try JSONDecoder().decode(ITunesPodcastSearchResponse.self, from: data)
        return decoded.results.compactMap { raw in
            guard let feed = raw.feedUrl, !feed.isEmpty else { return nil }
            return PodcastShow(
                id: raw.collectionId,
                title: raw.collectionName,
                author: raw.artistName,
                feedUrl: feed,
                artworkUrl: raw.artworkUrl600 ?? raw.artworkUrl100 ?? "",
                genre: raw.primaryGenreName
            )
        }
    }

    private struct CachedFeed: Codable {
        let episodes: [PodcastEpisode]
        let etag: String?
        let modified: String?
        var failures = 0
        var nextCheck: Date
        var description: String?
    }

    private func feedURL(_ show: PodcastShow) -> URL {
        let id = PodcastChange.follow(show, true).item
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("podcast-" + id + ".json")
    }

    private func cached(_ show: PodcastShow) -> CachedFeed? {
        guard let data = try? Data(contentsOf: feedURL(show)) else { return nil }
        return try? JSONDecoder().decode(CachedFeed.self, from: data)
    }

    func fetchEpisodes(for show: PodcastShow, force: Bool = false) async throws -> [PodcastEpisode] {
        let key = show.feedKey
        if let task = loading[key] { return try await task.value }
        let task = Task { try await self.refreshFeed(show, force: force) }
        loading[key] = task
        defer { loading[key] = nil }
        let result = try await task.value
        if catalog[key] != result { catalog[key] = result }
        await manageDownloads(show, result)
        return result
    }

    func lastListened(_ episode: PodcastEpisode) -> Date {
        history["ext:" + episode.id]?.updated ?? .distantPast
    }

    private func refreshFeed(_ show: PodcastShow, force: Bool) async throws -> [PodcastEpisode] {
        guard let url = URL(string: show.feedUrl), ["https","http"].contains(url.scheme?.lowercased() ?? "") else {
            throw URLError(.badURL)
        }
        let file = feedURL(show)
        let prior = cached(show)
        if let prior {
            if catalog[show.feedKey] == nil { catalog[show.feedKey] = prior.episodes }
            descriptions[show.feedKey] = prior.description
        }
        if !force, let prior, prior.nextCheck > Date() {
            if prior.failures > 0 && prior.episodes.isEmpty {
                // Don't leave a user staring at a dead show page for up to 64m when they open it
            } else {
                scheduledChecks[show.feedKey] = prior.nextCheck
                return prior.episodes
            }
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("LemonWire/1.0 (iOS Podcast Player)", forHTTPHeaderField: "User-Agent")
        if let etag = prior?.etag, !(prior?.episodes.isEmpty ?? true) {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        if let modified = prior?.modified, !(prior?.episodes.isEmpty ?? true) {
            request.setValue(modified, forHTTPHeaderField: "If-Modified-Since")
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            let next = Date().addingTimeInterval(1800)
            let updated: CachedFeed
            if http.statusCode == 304, var existing = prior, !existing.episodes.isEmpty {
                existing.nextCheck = next
                existing.failures = 0
                updated = existing
            } else {
                guard http.statusCode == 200, data.count <= 32_000_000 else { throw URLError(.badServerResponse) }
                let (episodes, summary) = try await Task.detached(priority: .utility) {
                    let parser = PodcastRSSParser(show: show)
                    let rows = try parser.parse(data: data)
                    return (rows, parser.showSummary)
                }.value
                importPositions(episodes)
                updated = CachedFeed(episodes: episodes, etag: http.value(forHTTPHeaderField: "ETag"),
                                     modified: http.value(forHTTPHeaderField: "Last-Modified"), nextCheck: next,
                                     description: summary)
                descriptions[show.feedKey] = summary
            }
            try JSONEncoder().encode(updated).write(to: file, options: .atomic)
            scheduledChecks[show.feedKey] = updated.nextCheck
            return updated.episodes
        } catch {
            var fallback = prior ?? CachedFeed(episodes: [], etag: nil, modified: nil, nextCheck: Date())
            fallback.failures = min(7, fallback.failures + 1)
            fallback.nextCheck = Date().addingTimeInterval(60 * pow(2.0, Double(fallback.failures - 1)))
            try? JSONEncoder().encode(fallback).write(to: file, options: .atomic)
            scheduledChecks[show.feedKey] = fallback.nextCheck
            if !fallback.episodes.isEmpty { return fallback.episodes }
            throw error
        }
    }

    func refreshFollowing(force: Bool = false) async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let shows = subscriptions.filter { force || (scheduledChecks[$0.feedKey] ?? .distantPast) <= Date() }
        for start in stride(from: 0, to: shows.count, by: 3) {
            if Task.isCancelled { return }
            let batch = shows[start..<min(start + 3, shows.count)]
            let jobs = batch.map { show in Task { _ = try? await self.fetchEpisodes(for: show, force: force) } }
            for job in jobs { await job.value }
        }
    }

    func beginEpisode(_ key: String) {
        activeKey = key
        superseded = false
    }

    func played(_ key: String) -> Bool { history[key]?.played == true }

    private var journalURL: URL {
        subsURL.deletingLastPathComponent().appendingPathComponent("podcast-sync-v1.json")
    }

    private func persistJournal() throws {
        try JSONEncoder().encode(journal).write(to: journalURL, options: .atomic)
    }

    private func present(_ episode: PodcastEpisode) -> PodcastEpisode {
        catalog[episode.feedKey]?.first { $0.id == episode.id } ?? episode
    }

    var upcoming: [PodcastEpisode] {
        (journal.library?["queue/" + PodcastChange.queueID]?.episodes ?? []).map(present)
    }

    var savedEpisodes: [PodcastEpisode] {
        (journal.library ?? [:]).values.filter { $0.kind == "saved" }
            .sorted { ($0.received ?? .greatestFiniteMagnitude) > ($1.received ?? .greatestFiniteMagnitude) }
            .compactMap { $0.episodes?.first }.map(present)
    }

    func saved(_ episode: PodcastEpisode) -> Bool {
        journal.library?["saved/" + episode.id]?.episodes?.first != nil
    }

    func bookmark(_ episode: PodcastEpisode) {
        queue(.library("saved", episode.id, episodes: saved(episode) ? [] : [episode]))
    }

    func replaceQueue(_ episodes: [PodcastEpisode]) {
        queue(.library("queue", PodcastChange.queueID, episodes: episodes))
    }

    func enqueue(_ episode: PodcastEpisode, first: Bool) {
        var rows = upcoming.filter { $0.id != episode.id }
        rows.insert(episode, at: first ? 0 : rows.endIndex)
        replaceQueue(rows)
    }

    func preferences(_ feed: String) -> (speed: Float?, oldest: Bool) {
        let id = SHA256.hash(data: Data(feed.utf8)).map { String(format: "%02x", $0) }.joined()
        let entry = journal.library?["preference/" + id]
        return (entry?.speed, entry?.oldest ?? UserDefaults.standard.bool(forKey: "podcast-order-" + id))
    }

    func setPreferences(_ feed: String, speed: Float, oldest: Bool) {
        let id = SHA256.hash(data: Data(feed.utf8)).map { String(format: "%02x", $0) }.joined()
        let safeSpeed = PodcastEpisode.sanitizedSpeed(speed)
        queue(.library("preference", id, speed: safeSpeed, oldest: oldest))
    }

    private func queue(_ change: PodcastChange) {
        if ["saved","queue","preference"].contains(change.kind) {
            if journal.library == nil { journal.library = [:] }
            journal.library?[change.key] = change
        }
        journal.enqueue(change)
        do { try persistJournal() }
        catch { syncStatus = "Could not save pending changes" }
        guard pairing != nil else { return }
        Task { await synchronize() }
    }

    func configure(_ credentials: PodcastPairing?) async throws {
        guard !syncing else { throw URLError(.resourceUnavailable) }
        if let credentials {
            syncing = true
            defer { syncing = false }
            _ = try await PodcastTransport(pairing: credentials).exchange(since: journal.cursor)
            try credentials.save()
        } else if !PodcastPairing.clear() {
            throw URLError(.cannotRemoveFile)
        }
        pairing = credentials
        syncStatus = credentials == nil ? "Sync off" : "Connecting"
        await synchronize()
    }

    private func apply(_ row: PodcastChange) throws {
        let own = journal.sending?.event == row.event
        var nextJournal = journal
        guard nextJournal.accept(row) else {
            journal = nextJournal
            return
        }
        if ["saved","queue","preference"].contains(row.kind) {
            if nextJournal.library == nil { nextJournal.library = [:] }
            nextJournal.library?[row.key] = row
        } else if let show = row.show, let followed = row.followed {
            var updated = subscriptions.filter { $0.feedKey != show.feedKey }
            if followed {
                updated.insert(show, at: 0)
                if !own { Task { await self.refreshFollowing() } }
            } else {
                offline.limits[show.feedKey] = nil
                offline.alerts.remove(show.feedKey)
                try? offline.persist()
            }
            try JSONEncoder().encode(updated).write(to: subsURL, options: .atomic)
            subscriptions = updated
        } else if row.kind == "episode" {
            let key = "ext:" + row.item
            if !own && key == activeKey { superseded = true }
            history[key] = EpisodeProgress(seconds: row.position, played: row.played ?? false,
                                           updated: row.received.map { Date(timeIntervalSince1970: $0) })
            saveHistory()
        }
        journal = nextJournal
    }

    func synchronize() async {
        guard !syncing, let pairing else { return }
        syncing = true
        defer { syncing = false }
        let transport = PodcastTransport(pairing: pairing)
        var skippedRejected = false
        do {
            let updates = try await transport.exchange(since: journal.cursor)
            for row in updates {
                try apply(row)
                journal.cursor = max(journal.cursor, row.revision ?? 0)
            }
            try persistJournal()
            while let change = journal.next() {
                try Task.checkCancellation()
                try persistJournal()
                do {
                    let response = try await transport.exchange(since: journal.cursor, sending: change)
                    guard let row = response.first else { throw PodcastSyncError.invalidResponse }
                    try apply(row)
                    journal.cursor = max(journal.cursor, row.revision ?? 0)
                    try persistJournal()
                } catch PodcastSyncError.rejected {
                    if (change.base ?? 0) != 0 {
                        var reset = change
                        reset.base = 0
                        do {
                            let response = try await transport.exchange(since: journal.cursor, sending: reset)
                            guard let row = response.first else { throw PodcastSyncError.invalidResponse }
                            try apply(row)
                            journal.cursor = max(journal.cursor, row.revision ?? 0)
                            try persistJournal()
                            continue
                        } catch PodcastSyncError.rejected {
                            // Fall through to dropRejected so queue never deadlocks.
                        }
                    }
                    journal.dropRejected(change)
                    try persistJournal()
                    skippedRejected = true
                }
            }
            syncStatus = skippedRejected ? "Up to date (skipped invalid item)" : "Up to date"
        } catch {
            if case PodcastSyncError.authFailed = error {
                syncStatus = "Check the sync key"
            } else if (error as? URLError)?.code == .userAuthenticationRequired {
                syncStatus = "Check the sync key"
            } else {
                syncStatus = "Sync pending · will retry"
            }
        }
    }

    private func load() {
        if let data = try? Data(contentsOf: subsURL),
           let decoded = try? JSONDecoder().decode([PodcastShow].self, from: data) {
            var feeds = Set<String>()
            subscriptions = decoded.filter { feeds.insert($0.feedKey).inserted }
        }
        if let data = UserDefaults.standard.data(forKey: historyKey),
           let decoded = try? JSONDecoder().decode([String: EpisodeProgress].self, from: data) {
            history = decoded
        }
        if let dict = UserDefaults.standard.dictionary(forKey: positionsKey) as? [String: Double] {
            savedPositions = dict
        }
    }

    private func saveSubscriptions() {
        if let data = try? JSONEncoder().encode(subscriptions) {
            try? data.write(to: subsURL, options: .atomic)
        }
    }
}

final class PodcastRSSParser: NSObject, XMLParserDelegate {
    private let show: PodcastShow
    private var episodes: [PodcastEpisode] = []
    private var seen = Set<String>()
    private var elements: [String] = []
    private var fields: [String: String] = [:]
    private var channelDescription = ""
    var showSummary: String {
        channelDescription.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var channelArtwork = ""
    private var rssArtwork = ""
    private var hasChannel = false

    private static let dateFormatters: [DateFormatter] = {
        let patterns = [
            "EEE, dd MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEE, d MMM yyyy HH:mm:ss Z",
            "EEE, dd MMM yyyy HH:mm Z",
            "dd MMM yyyy HH:mm:ss Z"
        ]
        return patterns.map { pattern in
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = pattern
            return df
        }
    }()

    private static let isoFormatter = ISO8601DateFormatter()

    private static func parseDate(_ raw: String) -> Date? {
        for df in dateFormatters {
            if let d = df.date(from: raw) { return d }
        }
        return isoFormatter.date(from: raw)
    }

    init(show: PodcastShow) {
        self.show = show
    }

    func parse(data: Data) throws -> [PodcastEpisode] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldResolveExternalEntities = false
        let ok = parser.parse()
        // Keep parsed episodes if a minor XML quirk occurred late in a large feed
        guard (ok && hasChannel) || (hasChannel && !episodes.isEmpty) else {
            throw URLError(.cannotParseResponse)
        }
        return episodes
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attrs: [String: String] = [:]) {
        let name = elementName.lowercased().components(separatedBy: ":").last ?? ""
        elements.append(name)
        if elements == ["rss", "channel"] { hasChannel = true }
        if elements == ["rss", "channel", "image"],
           let href = attrs["href"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !href.isEmpty,
           channelArtwork.isEmpty {
            channelArtwork = href
        }
        if elements == ["rss", "channel", "item"] { fields = [:] }
        guard elements.count == 4, elements[2] == "item" else { return }
        switch name {
        case "enclosure", "chapters", "transcript":
            if fields[name] == nil { fields[name] = attrs["url"] }
        case "image":
            if let href = attrs["href"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !href.isEmpty,
               (fields[name] ?? "").isEmpty {
                fields[name] = href
            }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if elements == ["rss", "channel", "description"] { channelDescription += string }
        if elements == ["rss", "channel", "image", "url"] {
            rssArtwork += string
        }
        guard elements.count >= 4, elements[2] == "item" else { return }
        switch elements[3] {
        case "title", "guid", "description", "encoded", "summary", "pubdate", "duration", "season", "episode":
            fields[elements[3], default: ""] += string
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        self.parser(parser, foundCharacters: String(decoding: block, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        defer { _ = elements.popLast() }
        guard elements == ["rss", "channel", "item"] else { return }
        func field(_ key: String) -> String {
            (fields[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let audio = field("enclosure")
        guard !audio.isEmpty else { return }
        let title = field("title"), guid = field("guid"), date = field("pubdate")
        let id = PodcastEpisode.identity(feed: show.feedKey, guid: guid, title: title, date: date, audio: audio)
        guard seen.insert(id).inserted else { return }
        let summary = [field("description"), field("summary"), field("encoded")].first { !$0.isEmpty } ?? ""
        let artwork = [field("image"), channelArtwork.trimmingCharacters(in: .whitespacesAndNewlines),
                       rssArtwork.trimmingCharacters(in: .whitespacesAndNewlines), show.artworkUrl].first { !$0.isEmpty }
        let rawSeason = Int(field("season"))
        let safeSeason = rawSeason.flatMap { (0...PodcastEpisode.maxIntegerValue).contains($0) ? $0 : nil }
        let rawEpisode = Int(field("episode"))
        let safeEpisode = rawEpisode.flatMap { (0...PodcastEpisode.maxIntegerValue).contains($0) ? $0 : nil }
        episodes.append(PodcastEpisode(
            id: id, showTitle: show.title, title: title.isEmpty ? show.title : title,
            summary: summary.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines),
            audioUrl: audio,
            artworkUrl: PodcastEpisode.sanitizedOptionalURL(artwork),
            publishedAt: Self.parseDate(date),
            durationSeconds: parseDuration(field("duration")), feedKey: show.feedKey, guid: guid,
            season: safeSeason, episodeNumber: safeEpisode,
            chaptersURL: PodcastEpisode.sanitizedOptionalURL(fields["chapters"]),
            transcriptURL: PodcastEpisode.sanitizedOptionalURL(fields["transcript"])
        ))
    }

    private func parseDuration(_ raw: String) -> Int {
        let parts = raw.components(separatedBy: ":")
        guard !parts.isEmpty, parts.count <= 3 else { return 0 }
        var seconds = 0
        for part in parts {
            guard part.count <= 9, let value = Int(part), value >= 0 else { return 0 }
            let (mult, ov1) = seconds.multipliedReportingOverflow(by: 60)
            guard !ov1 else { return 0 }
            let (sum, ov2) = mult.addingReportingOverflow(value)
            guard !ov2 else { return 0 }
            seconds = sum
        }
        return seconds <= PodcastEpisode.maxIntegerValue ? seconds : 0
    }
}
