import Foundation
import UserNotifications
import BackgroundTasks

struct PodcastFiles: Codable {
    var files: [String: PodcastEpisode] = [:]
    var automatic: Set<String> = []
    var skipped: Set<String> = []
    var limits: [String: Int] = [:]
    var alerts: Set<String> = []
    var lastRelease: [String: String] = [:]

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LemonWireOffline/Podcasts", isDirectory: true)
    }

    static func read() -> Self {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("index.json")),
              var value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        value.files = value.files.filter { FileManager.default.fileExists(atPath: path($0.value).path) }
        return value
    }

    func persist() throws {
        var folder = Self.directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        try JSONEncoder().encode(self).write(to: folder.appendingPathComponent("index.json"), options: .atomic)
    }

    static func path(_ episode: PodcastEpisode) -> URL {
        let ext = URL(string: episode.audioUrl)?.pathExtension.lowercased() ?? ""
        let suffix = ["m4a","m4b","mp4","aac","wav","ogg","flac"].contains(ext) ? ext : "mp3"
        return directory.appendingPathComponent(episode.id).appendingPathExtension(suffix)
    }
}

extension PodcastStore {
    static let refreshID = "com.LocalValue05X.lemonwire.podcast-refresh"

    func scheduleRefresh() {
        guard !offline.alerts.isEmpty || offline.limits.values.contains(where: { $0 > 0 }) else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        request.earliestBeginDate = Date().addingTimeInterval(1800)
        try? BGTaskScheduler.shared.submit(request)
    }

    func localPodcast(_ id: String) -> URL? {
        guard let entry = offline.files[id] else { return nil }
        let file = PodcastFiles.path(entry)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    func downloadEpisode(_ episode: PodcastEpisode, automatic: Bool = false) async {
        guard localPodcast(episode.id) == nil, !downloading.contains(episode.id),
              let url = URL(string: episode.audioUrl),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        downloading.insert(episode.id)
        defer { downloading.remove(episode.id) }
        var movedFile: URL? = nil
        do {
            var request = URLRequest(url: url, timeoutInterval: 90)
            if automatic { request.allowsCellularAccess = false; request.allowsExpensiveNetworkAccess = false }
            let (temporary, response) = try await URLSession.shared.download(for: request)
            defer { try? FileManager.default.removeItem(at: temporary) }
            let mime = (response.mimeType ?? "").lowercased()
            let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            let rejectedMime = mime.contains("text/html") || mime.contains("mpegurl") || mime.contains("scpls")
            let acceptableMime = mime.isEmpty || (!rejectedMime && (
                mime.hasPrefix("audio/") || mime.hasPrefix("video/") || mime.hasSuffix("octet-stream") || mime == "application/mp4"
            ))
            guard (response as? HTTPURLResponse)?.statusCode == 200, size > 0, acceptableMime
            else { throw URLError(.cannotDecodeContentData) }
            if automatic && (!subscriptions.contains(where: { $0.feedKey == episode.feedKey }) ||
                             (offline.limits[episode.feedKey] ?? 0) == 0) { return }
            try offline.persist()
            if let avail = try? PodcastFiles.directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
               avail < Int64(size) + 50_000_000 {
                throw URLError(.cannotCreateFile)
            }
            let path = PodcastFiles.path(episode)
            if FileManager.default.fileExists(atPath: path.path) {
                try FileManager.default.removeItem(at: path)
            }
            try FileManager.default.moveItem(at: temporary, to: path)
            movedFile = path
            offline.files[episode.id] = episode
            offline.skipped.remove(episode.id)
            if automatic { offline.automatic.insert(episode.id) }
            try offline.persist()
            movedFile = nil
            downloadProblem = nil
        } catch {
            if let movedFile {
                try? FileManager.default.removeItem(at: movedFile)
                offline.files[episode.id] = nil
                offline.automatic.remove(episode.id)
            }
            if automatic, let urlErr = error as? URLError,
               [.networkConnectionLost, .notConnectedToInternet, .dataNotAllowed].contains(urlErr.code) {
                return
            }
            downloadProblem = "Couldn’t download “\(episode.title)”. Check your connection and storage."
        }
    }

    func removeEpisode(_ episode: PodcastEpisode, manual: Bool = true) {
        do {
            if let url = localPodcast(episode.id) { try FileManager.default.removeItem(at: url) }
            offline.files[episode.id] = nil
            offline.automatic.remove(episode.id)
            if manual { offline.skipped.insert(episode.id) }
            try offline.persist()
        } catch { downloadProblem = "Couldn’t remove the download." }
    }

    func setAuto(_ count: Int, show: PodcastShow) {
        offline.limits[show.feedKey] = count
        try? offline.persist()
        scheduleRefresh()
        Task { await manageDownloads(show, catalog[show.feedKey] ?? []) }
    }

    func setAlerts(_ enabled: Bool, show: PodcastShow) async {
        if enabled {
            let allowed = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert,.sound])
            guard allowed == true else { downloadProblem = "Allow LemonWire notifications in Settings first."; return }
            offline.alerts.insert(show.feedKey)
        } else { offline.alerts.remove(show.feedKey) }
        try? offline.persist()
        scheduleRefresh()
    }

    func manageDownloads(_ show: PodcastShow, _ episodes: [PodcastEpisode]) async {
        let key = show.feedKey
        guard subscriptions.contains(where: { $0.feedKey == key }), !episodes.isEmpty else { return }
        let sorted = episodes.sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
        let top = sorted[0]
        let old = offline.lastRelease[key]
        if old != top.id {
            offline.lastRelease[key] = top.id
            try? offline.persist()
            if old != nil && offline.alerts.contains(key) {
                let content = UNMutableNotificationContent()
                content.title = show.title
                content.body = top.title
                content.sound = .default
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(
                    identifier: "podcast-" + top.id, content: content, trigger: nil))
            }
        }
        let count = offline.limits[key] ?? 0
        guard count > 0 else { return }
        let wanted = sorted.filter { !played("ext:" + $0.id) && !offline.skipped.contains($0.id) }.prefix(count)
        let ids = Set(wanted.map(\.id))
        let queued = Set(upcoming.map(\.id))
        for entry in offline.files.values where entry.feedKey == key && offline.automatic.contains(entry.id) {
            guard !ids.contains(entry.id), !saved(entry), !queued.contains(entry.id),
                  activePodcastKey != "ext:" + entry.id, position(for: "ext:" + entry.id) == 0 else { continue }
            removeEpisode(entry, manual: false)
        }
        for episode in wanted {
            if Task.isCancelled { return }
            await downloadEpisode(episode, automatic: true)
        }
    }
}
