import Foundation
import Combine
import AVFoundation
import MediaPlayer
import UIKit

struct ChapterMarker: Identifiable, Equatable {
    let id: Int
    let title: String
    let startTime: Double
    let endTime: Double

    var duration: Double { max(0, endTime - startTime) }
}

enum SleepTimerMode: Equatable {
    case off
    case minutes(Int)
    case endOfChapter
    case endOfTrack
}

struct AudiobookBookmark: Identifiable, Codable, Equatable {
    let id: UUID
    let time: Double
    let chapterTitle: String?
    var note: String
    let createdAt: Date
}

@MainActor
final class AudioPlayerEngine: ObservableObject {
    @Published private(set) var queue: [Song] = []
    @Published private(set) var currentIndex: Int = 0
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var chapters: [ChapterMarker] = []
    @Published private(set) var sleepTimerMode: SleepTimerMode = .off
    @Published private(set) var sleepTimerRemaining: TimeInterval? = nil
    @Published private(set) var audiobookBookmarks: [String: [AudiobookBookmark]] = {
        guard let data = UserDefaults.standard.data(forKey: "lemonwire_audiobook_bookmarks_v1"),
              let decoded = try? JSONDecoder().decode([String: [AudiobookBookmark]].self, from: data) else {
            return [:]
        }
        return decoded
    }()
    @Published private(set) var finishedBookIds: Set<String> = {
        let saved = UserDefaults.standard.array(forKey: "lemonwire_finished_books_v1") as? [String] ?? []
        return Set(saved)
    }()
    @Published private(set) var chapterPositions: [String: [Int: Double]] = {
        guard let data = UserDefaults.standard.data(forKey: "lemonwire_chapter_positions_v1"),
              let decoded = try? JSONDecoder().decode([String: [Int: Double]].self, from: data) else {
            return [:]
        }
        return decoded
    }()
    @Published private(set) var lastJumpPosition: Double? = nil
    @Published private(set) var lastJumpSongId: String? = nil
    @Published private(set) var lastJumpChapterTitle: String? = nil
    @Published var spokenPlaybackRate: Float = {
        let saved = UserDefaults.standard.float(forKey: "lemonwire_spoken_rate_v1")
        return saved > 0 ? saved : 1.0
    }() {
        didSet {
            UserDefaults.standard.set(spokenPlaybackRate, forKey: "lemonwire_spoken_rate_v1")
            if isPlaying && isCurrentTrackSpokenAudio && currentPodcast == nil {
                player.rate = activePlaybackRate
                updateNowPlayingInfo()
            }
        }
    }
    @Published var isShuffleEnabled: Bool = false {
        didSet {
            guard !isApplyingShuffle, oldValue != isShuffleEnabled else { return }
            applyShuffleChange(enabled: isShuffleEnabled)
        }
    }
    @Published var repeatMode: RepeatMode = .off

    private struct PlaybackSnapshot: Codable {
        let queue: [Song]
        let originalQueue: [Song]
        let currentIndex: Int
        let currentTime: Double
        let isShuffleEnabled: Bool
        let repeatMode: RepeatMode
    }

    private var originalQueue: [Song] = []
    private var isApplyingShuffle = false
    private var scrobbledCurrentTrack: Bool = false
    private var stateFileURL: URL = {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("LemonWireOffline", isDirectory: true)
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("playback_state_v1.json")
    }()

    // 30-second sample preview state (with live progress for LemonWire circular wave animation)
    @Published private(set) var samplingTrackId: Int? = nil
    @Published private(set) var sampleProgress: Double = 0
    @Published private(set) var isSampleLoading: Bool = false

    private let player = AVQueuePlayer()
    private var prequeuedItem: AVPlayerItem?
    private var prequeuedIndex: Int?
    private var externalStreamURLs: [String: URL] = [:]
    private var externalArtworkURLs: [String: String] = [:]
    private var samplePlayer: AVPlayer?
    private var timeObserver: Any?
    private var sampleTimeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var sampleEndObserver: NSObjectProtocol?
    private var sampleStatus: NSKeyValueObservation?
    private var sampleTimeout: Task<Void, Never>?
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    private var mediaResetObserver: NSObjectProtocol?
    private var itemFailedObserver: NSObjectProtocol?
    private var itemStatusObservation: NSKeyValueObservation?
    private var wasPlayingBeforeInterruption: Bool = false
    private var lastNowPlayingDuration: Double = 0
    private var artworkTask: Task<Void, Never>?
    private var chapterLoadTask: Task<Void, Never>?
    private var sleepTimerTask: Task<Void, Never>?
    private var sleepTimerEndDate: Date? = nil
    private var sleepTargetChapterEnd: Double? = nil
    private var sleepDidFade = false
    private var currentArtworkSongId: String?
    private var currentArtwork: MPMediaItemArtwork?

    private weak var client: NavidromeClient?
    private weak var offlineStore: OfflineDownloadStore?
    private var completedPodcastID: String?
    private var lastPodcastCheckpoint: Double = 0
    private weak var podcastStore: PodcastStore?

    var currentSong: Song? {
        guard queue.indices.contains(currentIndex) else { return nil }
        return queue[currentIndex]
    }

    nonisolated static func clampedSeekTime(_ seconds: Double, duration: Double) -> Double {
        guard seconds.isFinite else { return 0 }
        let floorClamped = max(0, seconds)
        if duration.isFinite && duration > 0 {
            return min(floorClamped, duration)
        }
        return floorClamped
    }

    nonisolated static func clampedSkipTarget(currentTime: Double, by delta: Double, duration: Double) -> Double {
        let base = currentTime.isFinite ? currentTime : 0
        let step = delta.isFinite ? delta : 0
        return clampedSeekTime(base + step, duration: duration)
    }

    private func isSpokenSong(_ song: Song) -> Bool {
        if song.id.hasPrefix("ext:") { return true }
        let g = (song.genre ?? "").lowercased()
        return g.contains("audiobook") || g.contains("podcast") || g.contains("spoken") || g.contains("books")
    }

    var isCurrentTrackSpokenAudio: Bool {
        guard let song = currentSong else { return false }
        return isSpokenSong(song)
    }

    @Published private var podcast: PodcastEpisode?
    var currentPodcast: PodcastEpisode? {
        guard let podcast, currentSong?.id == "ext:" + podcast.id else { return nil }
        return podcast
    }

    var activePlaybackRate: Float {
        if let episode = currentPodcast, let rate = podcastStore?.preferences(episode.feedKey).speed {
            return rate
        }
        return isCurrentTrackSpokenAudio ? spokenPlaybackRate : 1.0
    }

    var currentChapter: ChapterMarker? {
        guard !chapters.isEmpty else { return nil }
        return chapters.first(where: { currentTime >= $0.startTime && currentTime < $0.endTime })
            ?? (currentTime >= (chapters.last?.startTime ?? 0) ? chapters.last : chapters.first)
    }

    var sleepTimerShortLabel: String? {
        switch sleepTimerMode {
        case .off:
            return nil
        case .minutes:
            guard let rem = sleepTimerRemaining else { return nil }
            let total = max(0, Int(ceil(rem)))
            return String(format: "%d:%02d", total / 60, total % 60)
        case .endOfChapter:
            return "End Ch"
        case .endOfTrack:
            return "End Trk"
        }
    }

    func setSleepTimer(_ mode: SleepTimerMode) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerEndDate = nil
        sleepTargetChapterEnd = nil
        sleepDidFade = false
        player.volume = 1.0
        sleepTimerMode = mode

        switch mode {
        case .off:
            sleepTimerRemaining = nil
        case .minutes(let mins):
            let secs = Double(max(1, mins)) * 60.0
            sleepTimerEndDate = Date().addingTimeInterval(secs)
            sleepTimerRemaining = secs
            sleepTimerTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    guard !Task.isCancelled, let self else { return }
                    guard let end = self.sleepTimerEndDate else { return }
                    let rem = end.timeIntervalSinceNow
                    if rem <= 0 {
                        self.triggerSleepTimerFinish()
                        return
                    }
                    self.sleepTimerRemaining = rem
                    if rem <= 10.0 && self.isPlaying {
                        self.sleepDidFade = true
                        self.player.volume = Float(max(0.05, rem / 10.0))
                    } else if self.sleepDidFade {
                        self.sleepDidFade = false
                        self.player.volume = 1.0
                    }
                }
            }
        case .endOfChapter:
            sleepTimerRemaining = nil
            if let end = currentChapter?.endTime, end > currentTime {
                sleepTargetChapterEnd = end
            } else {
                sleepTimerMode = .endOfTrack
            }
        case .endOfTrack:
            sleepTimerRemaining = nil
        }
    }

    private func triggerSleepTimerFinish() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerEndDate = nil
        sleepTargetChapterEnd = nil
        sleepTimerRemaining = nil
        sleepTimerMode = .off
        sleepDidFade = false
        pause()
        player.volume = 1.0
    }

    func extendSleepTimer(byMinutes mins: Int) {
        let extra = Double(max(1, mins)) * 60.0
        sleepDidFade = false
        player.volume = 1.0
        if case .minutes = sleepTimerMode, let end = sleepTimerEndDate {
            let newEnd = max(Date(), end).addingTimeInterval(extra)
            sleepTimerEndDate = newEnd
            sleepTimerRemaining = newEnd.timeIntervalSinceNow
        } else {
            setSleepTimer(.minutes(mins))
        }
    }

    // MARK: - Manual Bookmarks & Finished State

    func bookmarks(for songId: String) -> [AudiobookBookmark] {
        (audiobookBookmarks[songId] ?? []).sorted { $0.time < $1.time }
    }

    func addBookmark(note: String = "") {
        guard let song = currentSong else { return }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let bm = AudiobookBookmark(
            id: UUID(),
            time: currentTime,
            chapterTitle: currentChapter?.title,
            note: trimmed,
            createdAt: Date()
        )
        var list = audiobookBookmarks[song.id] ?? []
        list.append(bm)
        audiobookBookmarks[song.id] = list
        saveBookmarks()
    }

    func removeBookmark(_ bookmark: AudiobookBookmark, songId: String) {
        guard var list = audiobookBookmarks[songId] else { return }
        list.removeAll { $0.id == bookmark.id }
        audiobookBookmarks[songId] = list
        saveBookmarks()
    }

    func jumpToBookmark(_ bookmark: AudiobookBookmark) {
        recordJumpBookmark()
        persistCurrentChapterPosition()
        seek(to: bookmark.time)
        if !isPlaying { resume() }
    }

    private func saveBookmarks() {
        if let data = try? JSONEncoder().encode(audiobookBookmarks) {
            UserDefaults.standard.set(data, forKey: "lemonwire_audiobook_bookmarks_v1")
        }
    }

    func isBookFinished(_ albumId: String) -> Bool {
        finishedBookIds.contains(albumId)
    }

    func setBookFinished(_ albumId: String, finished: Bool) {
        if finished {
            finishedBookIds.insert(albumId)
        } else {
            finishedBookIds.remove(albumId)
        }
        UserDefaults.standard.set(Array(finishedBookIds), forKey: "lemonwire_finished_books_v1")
    }

    // MARK: - Per-Chapter Position Memory & Safe Undo

    func savedPosition(for chapter: ChapterMarker, songId: String) -> Double? {
        guard let pos = chapterPositions[songId]?[chapter.id] else { return nil }
        guard pos > chapter.startTime + 5.0 else { return nil }
        if chapter.endTime > chapter.startTime && pos >= chapter.endTime - 5.0 { return nil }
        return pos
    }

    private func persistCurrentChapterPosition() {
        guard isCurrentTrackSpokenAudio, let song = currentSong, let chapter = currentChapter else { return }
        guard currentTime >= chapter.startTime + 3.0 else { return }
        var map = chapterPositions[song.id] ?? [:]
        if chapter.endTime > chapter.startTime && currentTime >= chapter.endTime - 3.0 {
            map.removeValue(forKey: chapter.id)
        } else {
            map[chapter.id] = currentTime
        }
        chapterPositions[song.id] = map
        if let data = try? JSONEncoder().encode(chapterPositions) {
            UserDefaults.standard.set(data, forKey: "lemonwire_chapter_positions_v1")
        }
    }

    private func recordJumpBookmark() {
        guard isCurrentTrackSpokenAudio, let song = currentSong else { return }
        lastJumpSongId = song.id
        lastJumpPosition = currentTime
        lastJumpChapterTitle = currentChapter?.title
    }

    var canUndoLastJump: Bool {
        guard let song = currentSong, lastJumpSongId == song.id, lastJumpPosition != nil else { return false }
        return true
    }

    func undoLastJump() {
        guard canUndoLastJump, let target = lastJumpPosition else { return }
        let currentPos = currentTime
        let currentTitle = currentChapter?.title
        persistCurrentChapterPosition()
        lastJumpPosition = currentPos
        lastJumpChapterTitle = currentTitle
        seek(to: target)
        if !isPlaying {
            resume()
        }
    }

    func jumpToChapter(_ chapter: ChapterMarker, restart: Bool = false) {
        guard let song = currentSong else { return }
        recordJumpBookmark()
        persistCurrentChapterPosition()

        let target: Double
        if restart {
            target = chapter.startTime
            var map = chapterPositions[song.id] ?? [:]
            map.removeValue(forKey: chapter.id)
            chapterPositions[song.id] = map
            if let data = try? JSONEncoder().encode(chapterPositions) {
                UserDefaults.standard.set(data, forKey: "lemonwire_chapter_positions_v1")
            }
        } else {
            target = savedPosition(for: chapter, songId: song.id) ?? chapter.startTime
        }

        seek(to: target)
        if !isPlaying {
            resume()
        }
    }

    func restartCurrentChapter() {
        guard let chapter = currentChapter else {
            recordJumpBookmark()
            seek(to: 0)
            return
        }
        jumpToChapter(chapter, restart: true)
    }

    var upcomingSongs: [Song] {
        guard currentIndex + 1 < queue.count else { return [] }
        return Array(queue[(currentIndex + 1)...])
    }

    init() {
        player.automaticallyWaitsToMinimizeStalling = true
        player.actionAtItemEnd = .none
        configureAudioSession()
        configureRemoteCommands()
        configureTimeObserver()
        configureInterruptionObserver()
        configureRouteChangeObserver()
        configureMediaServicesResetObserver()
    }

    func attach(client: NavidromeClient, offlineStore: OfflineDownloadStore, podcastStore: PodcastStore? = nil) {
        self.client = client
        self.offlineStore = offlineStore
        self.podcastStore = podcastStore
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            print("AudioSession error: \(error)")
        }
    }

    private var remoteCommandsConfigured = false

    private func configureRemoteCommands() {
        guard !remoteCommandsConfigured else {
            updateRemoteCommandAvailability()
            return
        }
        remoteCommandsConfigured = true
        let commandCenter = MPRemoteCommandCenter.shared()
        commandCenter.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        commandCenter.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        commandCenter.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        commandCenter.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        commandCenter.skipBackwardCommand.preferredIntervals = [15]
        commandCenter.skipBackwardCommand.addTarget { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 15
            Task { @MainActor in self?.skip(by: -interval) }
            return .success
        }
        commandCenter.skipForwardCommand.preferredIntervals = [30]
        commandCenter.skipForwardCommand.addTarget { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 30
            Task { @MainActor in self?.skip(by: interval) }
            return .success
        }
        commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: posEvent.positionTime) }
            return .success
        }
        updateRemoteCommandAvailability()
    }

    private func updateRemoteCommandAvailability() {
        let cc = MPRemoteCommandCenter.shared()
        let spoken = isCurrentTrackSpokenAudio
        cc.skipBackwardCommand.isEnabled = spoken
        cc.skipForwardCommand.isEnabled = spoken
        cc.previousTrackCommand.isEnabled = !spoken
        cc.nextTrackCommand.isEnabled = !spoken
    }

    // MARK: - Playback Controls

    func play(songs: [Song], startAt index: Int = 0) {
        guard !songs.isEmpty else { return }
        persistSpokenPositionIfNeeded()
        stopSample()
        originalQueue = songs
        let clamped = max(0, min(index, songs.count - 1))
        if isShuffleEnabled && songs.count > 1 {
            let picked = songs[clamped]
            var rest = songs
            rest.remove(at: clamped)
            rest.shuffle()
            queue = [picked] + rest
            currentIndex = 0
        } else {
            queue = songs
            currentIndex = clamped
        }
        let resumeAt = isCurrentTrackSpokenAudio ? (podcastStore?.position(for: queue[currentIndex].id) ?? 0) : 0
        loadCurrentTrack(autoPlay: true, initialSeek: resumeAt)
    }

    func setSpokenSpeed(_ speed: Float, feed: String? = nil) {
        if let feed = feed ?? currentPodcast?.feedKey, let store = podcastStore {
            store.setPreferences(feed, speed: speed, oldest: store.preferences(feed).oldest)
            if currentPodcast?.feedKey == feed && isPlaying {
                player.rate = speed
                updateNowPlayingInfo()
            }
        } else {
            spokenPlaybackRate = speed
        }
    }

    func playPodcast(_ episode: PodcastEpisode) {
        guard let store = podcastStore, let url = URL(string: episode.audioUrl),
              ["https","http"].contains(url.scheme?.lowercased() ?? "") else { return }
        let rest = store.upcoming.filter { $0.id != episode.id }
        if rest.count != store.upcoming.count { store.replaceQueue(rest) }
        let show = store.subscriptions.first { $0.feedKey == episode.feedKey }
        podcast = episode
        playExternalStream(id: episode.id, title: episode.title, author: show?.author ?? episode.showTitle,
                           album: episode.showTitle, artworkURL: episode.artworkUrl, streamURL: url,
                           durationSeconds: episode.durationSeconds, resumeAt: store.position(for: "ext:" + episode.id))
    }

    private func playExternalStream(
        id: String,
        title: String,
        author: String,
        album: String,
        artworkURL: String?,
        streamURL: URL,
        durationSeconds: Int,
        resumeAt: Double = 0
    ) {
        persistSpokenPositionIfNeeded()
        stopSample()
        let syntheticId = "ext:\(id)"
        podcastStore?.beginEpisode(syntheticId)
        externalStreamURLs[syntheticId] = streamURL
        if let artworkURL, !artworkURL.isEmpty {
            externalArtworkURLs[syntheticId] = artworkURL
        }
        let item = Song(
            id: syntheticId,
            title: title,
            artist: author,
            album: album,
            albumId: nil,
            artistId: nil,
            coverArt: nil,
            duration: durationSeconds,
            track: nil,
            year: nil,
            genre: "Podcast",
            suffix: "mp3",
            starred: false
        )
        queue = [item]
        originalQueue = [item]
        currentIndex = 0
        loadCurrentTrack(autoPlay: true, initialSeek: max(0, resumeAt))
    }

    func skip(by seconds: Double) {
        let target = Self.clampedSkipTarget(currentTime: currentTime, by: seconds, duration: duration)
        seek(to: target)
        persistSpokenPositionIfNeeded()
    }

    func persistSpokenPositionIfNeeded() {
        guard isCurrentTrackSpokenAudio, let song = currentSong else { return }
        guard completedPodcastID != song.id else { return }
        let currentSongId = song.id
        let pos = currentTime
        let chapterTitle = currentChapter?.title
        let shouldSyncRemote = !currentSongId.hasPrefix("ext:") && pos >= 3.0
        podcastStore?.savePosition(pos, for: currentSongId)
        persistCurrentChapterPosition()
        if currentSongId.hasPrefix("ext:") { lastPodcastCheckpoint = pos }
        if shouldSyncRemote, let client = self.client {
            let posMs = Int64(pos * 1000)
            let comment = chapterTitle.map { "Chapter: \($0)" } ?? "SunWire audiobook position"
            Task {
                await client.saveRemoteBookmark(songId: currentSongId, positionMs: posMs, comment: comment)
            }
        }
    }

    private func syncRemotePositionOnStart(for song: Song, localSeek: Double) {
        guard isCurrentTrackSpokenAudio, !song.id.hasPrefix("ext:"), let client else { return }
        let songId = song.id
        Task { [weak self] in
            guard let remote = await client.fetchRemoteBookmarks()[songId] else { return }
            guard let self, self.currentSong?.id == songId else { return }
            // Only jump forward to the server bookmark if local had no saved spot or is meaningfully behind
            if localSeek < 5.0 && remote.positionSeconds > 5.0 && abs(self.currentTime - remote.positionSeconds) > 10.0 {
                self.seek(to: remote.positionSeconds)
                self.podcastStore?.savePosition(remote.positionSeconds, for: songId)
            }
        }
    }

    private func applyShuffleChange(enabled: Bool) {
        if enabled {
            if !queue.isEmpty {
                originalQueue = queue
                if queue.count > 1, queue.indices.contains(currentIndex) {
                    let current = queue[currentIndex]
                    var rest = queue
                    rest.remove(at: currentIndex)
                    rest.shuffle()
                    queue = [current] + rest
                    currentIndex = 0
                }
            }
        } else {
            if !originalQueue.isEmpty {
                let currentId = currentSong?.id
                queue = originalQueue
                currentIndex = queue.firstIndex(where: { $0.id == currentId }) ?? 0
            }
        }
        savePlaybackState()
        prepareNextItemForGapless()
    }

    func playNext(_ song: Song) {
        if queue.isEmpty {
            play(songs: [song], startAt: 0)
            return
        }
        let insertAt = min(currentIndex + 1, queue.count)
        queue.insert(song, at: insertAt)
        if let currentId = currentSong?.id,
           let idx = originalQueue.firstIndex(where: { $0.id == currentId }) {
            originalQueue.insert(song, at: min(idx + 1, originalQueue.count))
        } else {
            originalQueue.append(song)
        }
        savePlaybackState()
        prepareNextItemForGapless()
    }

    func playNext(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        if queue.isEmpty {
            play(songs: songs, startAt: 0)
            return
        }
        let insertAt = min(currentIndex + 1, queue.count)
        queue.insert(contentsOf: songs, at: insertAt)
        if let currentId = currentSong?.id,
           let idx = originalQueue.firstIndex(where: { $0.id == currentId }) {
            originalQueue.insert(contentsOf: songs, at: min(idx + 1, originalQueue.count))
        } else {
            originalQueue.append(contentsOf: songs)
        }
        savePlaybackState()
        prepareNextItemForGapless()
    }

    func addToQueue(_ song: Song) {
        if queue.isEmpty {
            play(songs: [song], startAt: 0)
            return
        }
        queue.append(song)
        originalQueue.append(song)
        savePlaybackState()
        prepareNextItemForGapless()
    }

    func addToQueue(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        if queue.isEmpty {
            play(songs: songs, startAt: 0)
            return
        }
        queue.append(contentsOf: songs)
        originalQueue.append(contentsOf: songs)
        savePlaybackState()
        prepareNextItemForGapless()
    }

    func playUpcoming(at offset: Int, expected songID: String) {
        let index = currentIndex + 1 + offset
        guard offset >= 0, queue.indices.contains(index), queue[index].id == songID else { return }
        persistSpokenPositionIfNeeded()
        stopSample()
        currentIndex = index
        let position = isCurrentTrackSpokenAudio ? (podcastStore?.position(for: songID) ?? 0) : 0
        loadCurrentTrack(autoPlay: true, initialSeek: position)
    }

    func removeUpcoming(at offsets: IndexSet) {
        let base = currentIndex + 1
        for idx in offsets.sorted(by: >) {
            let target = base + idx
            if queue.indices.contains(target) {
                let removed = queue.remove(at: target)
                if isShuffleEnabled, let i = originalQueue.lastIndex(where: { $0.id == removed.id }) {
                    originalQueue.remove(at: i)
                }
            }
        }
        if !isShuffleEnabled {
            originalQueue = queue
        }
        savePlaybackState()
        prepareNextItemForGapless()
    }

    func moveUpcoming(from source: IndexSet, to destination: Int) {
        let base = currentIndex + 1
        guard base < queue.count, !source.isEmpty,
              (source.last ?? -1) < queue.count - base,
              (0...(queue.count - base)).contains(destination) else { return }
        var upcoming = Array(queue[base...])
        upcoming.move(fromOffsets: source, toOffset: destination)
        queue.replaceSubrange(base..., with: upcoming)
        if !isShuffleEnabled {
            originalQueue = queue
        }
        savePlaybackState()
        prepareNextItemForGapless()
    }

    func clearUpcoming() {
        guard currentIndex + 1 < queue.count else { return }
        queue.removeSubrange((currentIndex + 1)...)
        originalQueue = queue
        savePlaybackState()
        prepareNextItemForGapless()
    }

    func togglePlayPause() {
        stopSample()
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    private func configureTimeObserver() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                let secs = time.seconds
                if secs.isFinite { self.currentTime = secs }
                if let dur = self.player.currentItem?.duration.seconds, dur.isFinite, dur > 0 {
                    let changed = abs(dur - self.lastNowPlayingDuration) > 1.0
                    self.duration = dur
                    if changed {
                        self.updateNowPlayingInfo()
                    }
                }
                if self.isPlaying {
                    self.submitScrobbleIfEligible()
                    if self.currentSong?.id.hasPrefix("ext:") == true,
                       self.currentTime >= 5, abs(self.currentTime - self.lastPodcastCheckpoint) >= 15 {
                        self.persistSpokenPositionIfNeeded()
                    }
                    if self.sleepTimerMode == .endOfChapter, let targetEnd = self.sleepTargetChapterEnd {
                        let rem = targetEnd - self.currentTime
                        if rem <= 0 {
                            self.triggerSleepTimerFinish()
                        } else if rem <= 6.0 {
                            self.sleepDidFade = true
                            self.player.volume = Float(max(0.05, rem / 6.0))
                        }
                    }
                }
            }
        }
    }

    private func configureInterruptionObserver() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let typeVal = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeVal) else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                switch type {
                case .began:
                    self.wasPlayingBeforeInterruption = self.isPlaying
                    self.isPlaying = false
                    self.samplePlayer?.pause()
                    self.updateNowPlayingInfo()
                case .ended:
                    let optsVal = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    let opts = AVAudioSession.InterruptionOptions(rawValue: optsVal)
                    let shouldResume = self.wasPlayingBeforeInterruption && opts.contains(.shouldResume)
                    self.wasPlayingBeforeInterruption = false
                    if shouldResume {
                        self.resume()
                    }
                @unknown default:
                    break
                }
            }
        }
    }

    private func configureRouteChangeObserver() {
        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let reasonVal = info[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonVal),
                  reason == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.isPlaying {
                    self.pause()
                }
                if self.samplingTrackId != nil {
                    self.stopSample()
                }
            }
        }
    }

    private func configureMediaServicesResetObserver() {
        mediaResetObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pause()
                self.stopSample()
                self.configureAudioSession()
                self.configureRemoteCommands()
            }
        }
    }

    func pause() {
        player.pause()
        isPlaying = false
        persistSpokenPositionIfNeeded()
        updateNowPlayingInfo()
        savePlaybackState()
    }

    func resume() {
        stopSample()
        if player.currentItem == nil, currentSong != nil {
            loadCurrentTrack(autoPlay: true, initialSeek: currentTime)
            return
        }
        try? AVAudioSession.sharedInstance().setActive(true)
        if !sleepDidFade {
            player.volume = 1.0
        }
        if let current = player.currentItem, current.asset is AVURLAsset,
           let urlAsset = current.asset as? AVURLAsset, !urlAsset.url.isFileURL {
            player.rate = activePlaybackRate
        } else {
            player.playImmediately(atRate: activePlaybackRate)
        }
        isPlaying = true
        updateNowPlayingInfo()
    }

    func next() {
        guard !queue.isEmpty else { return }
        if currentPodcast != nil {
            if let next = podcastStore?.upcoming.first { playPodcast(next) }
            else { pause() }
            return
        }
        if repeatMode == .one {
            submitScrobbleIfEligible()
            seek(to: 0)
            scrobbledCurrentTrack = false
            resume()
            return
        }
        submitScrobbleIfEligible()
        if currentIndex + 1 < queue.count {
            currentIndex += 1
            loadCurrentTrack(autoPlay: true)
        } else if repeatMode == .all {
            if isShuffleEnabled && queue.count > 1 {
                queue.shuffle()
            }
            currentIndex = 0
            loadCurrentTrack(autoPlay: true)
        } else {
            pause()
        }
    }

    func previous() {
        guard !queue.isEmpty else { return }
        if currentTime > 3.0 {
            seek(to: 0)
            return
        }
        submitScrobbleIfEligible()
        if currentIndex > 0 {
            currentIndex -= 1
            loadCurrentTrack(autoPlay: true)
        } else if repeatMode == .all {
            currentIndex = queue.count - 1
            loadCurrentTrack(autoPlay: true)
        } else {
            seek(to: 0)
        }
    }

    func seek(to seconds: Double) {
        completedPodcastID = nil
        let clamped = Self.clampedSeekTime(seconds, duration: duration)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
        updateNowPlayingInfo()
    }

    func cycleRepeatMode() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
        prepareNextItemForGapless()
        savePlaybackState()
    }

    // MARK: - Playback State Persistence & Scrobbling

    func savePlaybackState() {
        persistSpokenPositionIfNeeded()
        // Don't persist synthetic external podcast streams (their positions live in PodcastStore)
        let currentSongId = currentSong?.id
        let persistableQueue = queue.filter { !$0.id.hasPrefix("ext:") }
        if persistableQueue.isEmpty {
            if queue.isEmpty {
                try? FileManager.default.removeItem(at: stateFileURL)
            }
            return
        }
        let persistableOriginal = originalQueue.filter { !$0.id.hasPrefix("ext:") }
        let savedIndex: Int
        if let currentSongId, let idx = persistableQueue.firstIndex(where: { $0.id == currentSongId }) {
            savedIndex = idx
        } else {
            savedIndex = max(0, min(currentIndex, persistableQueue.count - 1))
        }
        let savedTime = (currentSongId?.hasPrefix("ext:") == true) ? 0 : currentTime
        let snapshot = PlaybackSnapshot(
            queue: persistableQueue,
            originalQueue: persistableOriginal.isEmpty ? persistableQueue : persistableOriginal,
            currentIndex: savedIndex,
            currentTime: savedTime,
            isShuffleEnabled: isShuffleEnabled,
            repeatMode: repeatMode
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: stateFileURL, options: .atomic)
    }

    func restorePlaybackStateIfNeeded() {
        guard queue.isEmpty else { return }
        guard let data = try? Data(contentsOf: stateFileURL),
              let snapshot = try? JSONDecoder().decode(PlaybackSnapshot.self, from: data),
              !snapshot.queue.isEmpty else { return }

        isApplyingShuffle = true
        defer { isApplyingShuffle = false }

        queue = snapshot.queue
        originalQueue = snapshot.originalQueue.isEmpty ? snapshot.queue : snapshot.originalQueue
        currentIndex = max(0, min(snapshot.currentIndex, snapshot.queue.count - 1))
        currentTime = max(0, snapshot.currentTime)
        duration = Double(snapshot.queue[currentIndex].duration)
        isShuffleEnabled = snapshot.isShuffleEnabled
        repeatMode = snapshot.repeatMode
        isPlaying = false
        if let restored = currentSong {
            prepareNowPlayingArtwork(for: restored)
        }
        updateNowPlayingInfo()
    }

    func clearPlaybackState() {
        stopSample()
        pause()
        cleanupItemObservers()
        artworkTask?.cancel()
        artworkTask = nil
        currentArtworkSongId = nil
        currentArtwork = nil
        player.removeAllItems()
        prequeuedItem = nil
        prequeuedIndex = nil
        externalStreamURLs = [:]
        externalArtworkURLs = [:]
        queue = []
        originalQueue = []
        currentIndex = 0
        currentTime = 0
        duration = 0
        scrobbledCurrentTrack = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        try? FileManager.default.removeItem(at: stateFileURL)
    }

    private func submitScrobbleIfEligible() {
        guard !scrobbledCurrentTrack, let song = currentSong else { return }
        let effectiveDuration = duration > 0 ? duration : Double(song.duration)
        guard effectiveDuration >= 30 else { return }
        guard currentTime >= min(effectiveDuration * 0.5, 240.0) else { return }
        scrobbledCurrentTrack = true
        Task { [weak self] in
            await self?.client?.scrobble(songId: song.id, submission: true)
        }
    }

    func updateStarredState(songId: String, starred: Bool) {
        for idx in queue.indices where queue[idx].id == songId {
            queue[idx].starred = starred
        }
    }

    // MARK: - 30-second Sample Preview (Discover Playlists + Search LemonWire)

    func toggleSample(track: ITunesSearchTrack) {
        guard let urlStr = track.previewUrl else { return }
        toggleSample(trackId: track.trackId, previewUrl: urlStr)
    }

    func toggleSample(discoverTrack: DiscoverTrack) {
        toggleSample(trackId: discoverTrack.id, previewUrl: discoverTrack.previewUrl)
    }

    func toggleSample(trackId: Int, previewUrl: String) {
        if samplingTrackId == trackId {
            stopSample()
            return
        }
        guard let url = URL(string: previewUrl) else { return }
        if isPlaying { pause() }
        stopSample()

        let item = AVPlayerItem(url: url)
        let sp = AVPlayer(playerItem: item)
        samplePlayer = sp
        samplingTrackId = trackId
        sampleProgress = 0
        isSampleLoading = true

        sampleStatus = item.observe(\.status, options: [.new]) { [weak self, weak sp] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in
                guard let self, let sp, self.samplePlayer === sp else { return }
                self.stopSample()
            }
        }
        sampleTimeout = Task { @MainActor [weak self, weak sp] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard let self, let sp, self.samplePlayer === sp, self.isSampleLoading else { return }
            self.stopSample()
        }
        sampleEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self, weak sp] _ in
            Task { @MainActor in
                guard let self, let sp, self.samplePlayer === sp else { return }
                self.stopSample()
            }
        }

        let interval = CMTime(seconds: 0.12, preferredTimescale: 600)
        sampleTimeObserver = sp.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self, let currentItem = self.samplePlayer?.currentItem, currentItem === item else { return }
                let elapsed = time.seconds
                let total = currentItem.duration.seconds
                if elapsed > 0.05 {
                    self.isSampleLoading = false
                }
                if elapsed.isFinite && total.isFinite && total > 0 {
                    self.sampleProgress = min(1.0, max(0.0, elapsed / total))
                }
            }
        }
        try? AVAudioSession.sharedInstance().setActive(true)
        sp.play()
    }

    func stopSample() {
        sampleTimeout?.cancel()
        sampleTimeout = nil
        sampleStatus = nil
        if let obs = sampleTimeObserver, let sp = samplePlayer {
            sp.removeTimeObserver(obs)
            sampleTimeObserver = nil
        }
        if let obs = sampleEndObserver {
            NotificationCenter.default.removeObserver(obs)
            sampleEndObserver = nil
        }
        samplePlayer?.pause()
        samplePlayer = nil
        samplingTrackId = nil
        sampleProgress = 0
        isSampleLoading = false
    }

    // MARK: - Internal Loader, Gapless Queue & Lock Screen Info

    private func resolvedStreamURL(for song: Song, forceRemoteStream: Bool = false) -> (url: URL, usingLocal: Bool)? {
        if !forceRemoteStream, song.id.hasPrefix("ext:"),
           let local = podcastStore?.localPodcast(String(song.id.dropFirst(4))) {
            return (local, true)
        }
        if let external = externalStreamURLs[song.id] {
            return (external, false)
        }
        if !forceRemoteStream, let local = offlineStore?.localFileURL(for: song.id) {
            return (local, true)
        }
        if let remote = client?.streamURL(songId: song.id) {
            return (remote, false)
        }
        return nil
    }

    private func attachEndObserver(for item: AVPlayerItem) {
        if let end = endObserver {
            NotificationCenter.default.removeObserver(end)
            endObserver = nil
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let finishedSong = self.currentSong
                let shouldScrobble = !self.scrobbledCurrentTrack && !(finishedSong?.id.hasPrefix("ext:") ?? true)
                self.scrobbledCurrentTrack = true
                if let finishedSong, self.isCurrentTrackSpokenAudio {
                    if finishedSong.id.hasPrefix("ext:") {
                        // next() can call pause(), which would otherwise restore the end offset.
                        self.completedPodcastID = finishedSong.id
                    }
                    self.podcastStore?.savePosition(0, for: finishedSong.id, completed: true)
                }

                if self.sleepTimerMode == .endOfTrack || self.sleepTimerMode == .endOfChapter {
                    self.triggerSleepTimerFinish()
                    if shouldScrobble, let finishedId = finishedSong?.id {
                        Task { [weak self] in
                            await self?.client?.scrobble(songId: finishedId, submission: true)
                        }
                    }
                    return
                }

                // Gapless transition: if AVQueuePlayer already pre-buffered the next item, advance seamlessly!
                if let nextItem = self.prequeuedItem,
                   let nextIdx = self.prequeuedIndex,
                   self.repeatMode != .one,
                   self.queue.indices.contains(nextIdx),
                   self.player.items().contains(nextItem) {
                    self.prequeuedItem = nil
                    self.prequeuedIndex = nil
                    self.currentIndex = nextIdx
                    self.currentTime = 0
                    self.duration = Double(self.queue[nextIdx].duration)
                    self.scrobbledCurrentTrack = false
                    self.cleanupItemObservers()
                    self.attachEndObserver(for: nextItem)
                    let nextSong = self.queue[nextIdx]
                    self.attachItemObservers(for: nextItem, songId: nextSong.id, usingLocal: false, autoPlay: true, initialSeek: 0)
                    if self.player.currentItem !== nextItem {
                        self.player.advanceToNextItem()
                    }
                    self.player.rate = self.activePlaybackRate
                    self.isPlaying = true
                    self.prepareNowPlayingArtwork(for: nextSong)
                    self.loadChaptersIfAvailable(for: nextItem, songId: nextSong.id)
                    self.updateRemoteCommandAvailability()
                    self.updateNowPlayingInfo()
                    self.prepareNextItemForGapless()
                    self.savePlaybackState()
                    if !nextSong.id.hasPrefix("ext:") {
                        Task { [weak self] in
                            await self?.client?.scrobble(songId: nextSong.id, submission: false)
                        }
                    }
                } else {
                    self.next()
                }

                if shouldScrobble, let finishedId = finishedSong?.id {
                    Task { [weak self] in
                        await self?.client?.scrobble(songId: finishedId, submission: true)
                    }
                }
            }
        }
    }

    private func prepareNextItemForGapless() {
        // Remove any previously queued upcoming item(s) after the active item
        let current = player.currentItem
        for queued in player.items() where queued !== current {
            player.remove(queued)
        }
        prequeuedItem = nil
        prequeuedIndex = nil

        guard repeatMode != .one,
              current != nil,
              currentIndex + 1 < queue.count else {
            player.actionAtItemEnd = .none
            return
        }

        let nextIdx = currentIndex + 1
        let nextSong = queue[nextIdx]
        guard !isSpokenSong(nextSong),
              let resolved = resolvedStreamURL(for: nextSong) else {
            player.actionAtItemEnd = .none
            return
        }
        let nextItem = AVPlayerItem(url: resolved.url)
        player.insert(nextItem, after: current)
        prequeuedItem = nextItem
        prequeuedIndex = nextIdx
        player.actionAtItemEnd = .advance
    }

    private func attachItemObservers(
        for item: AVPlayerItem,
        songId: String,
        usingLocal: Bool,
        autoPlay: Bool,
        initialSeek: Double
    ) {
        itemStatusObservation?.invalidate()
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            guard observed.status == .failed else { return }
            Task { @MainActor [weak self] in
                guard let self, self.currentSong?.id == songId, self.player.currentItem === observed else { return }
                if usingLocal {
                    let resumeAt = self.currentTime > 0 ? self.currentTime : initialSeek
                    self.loadCurrentTrack(autoPlay: autoPlay, initialSeek: resumeAt, forceRemoteStream: true)
                } else {
                    self.isPlaying = false
                    self.updateNowPlayingInfo()
                }
            }
        }
        if let failed = itemFailedObserver {
            NotificationCenter.default.removeObserver(failed)
            itemFailedObserver = nil
        }
        itemFailedObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.currentSong?.id == songId, self.player.currentItem === item else { return }
                if usingLocal {
                    let resumeAt = self.currentTime > 0 ? self.currentTime : initialSeek
                    self.loadCurrentTrack(autoPlay: autoPlay, initialSeek: resumeAt, forceRemoteStream: true)
                } else {
                    self.isPlaying = false
                    self.updateNowPlayingInfo()
                }
            }
        }
    }

    private func loadCurrentTrack(autoPlay: Bool, initialSeek: Double = 0, forceRemoteStream: Bool = false) {
        guard let song = currentSong else { return }
        cleanupItemObservers()
        scrobbledCurrentTrack = false

        guard let resolved = resolvedStreamURL(for: song, forceRemoteStream: forceRemoteStream) else { return }
        let streamURL = resolved.url
        let usingLocal = resolved.usingLocal

        let item = AVPlayerItem(url: streamURL)
        completedPodcastID = nil
        let safeInitialSeek = Self.clampedSeekTime(initialSeek, duration: Double(song.duration))
        self.currentTime = safeInitialSeek
        self.duration = Double(song.duration)

        attachItemObservers(for: item, songId: song.id, usingLocal: usingLocal, autoPlay: autoPlay, initialSeek: safeInitialSeek)
        attachEndObserver(for: item)

        player.removeAllItems()
        prequeuedItem = nil
        prequeuedIndex = nil
        player.insert(item, after: nil)

        let startPlayback: @MainActor () -> Void = { [weak self] in
            guard let self, self.currentSong?.id == song.id, self.player.currentItem === item else { return }
            if usingLocal {
                self.player.playImmediately(atRate: self.activePlaybackRate)
            } else {
                self.player.rate = self.activePlaybackRate
            }
            self.isPlaying = true
            self.updateNowPlayingInfo()
            if !song.id.hasPrefix("ext:") {
                Task { [weak self] in
                    await self?.client?.scrobble(songId: song.id, submission: false)
                }
            }
        }

        if autoPlay {
            try? AVAudioSession.sharedInstance().setActive(true)
            isPlaying = true
        }

        if safeInitialSeek > 0 {
            let target = CMTime(seconds: safeInitialSeek, preferredTimescale: 600)
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { _ in
                if autoPlay {
                    Task { @MainActor in startPlayback() }
                }
            }
        } else if autoPlay {
            startPlayback()
        }

        prepareNowPlayingArtwork(for: song)
        loadChaptersIfAvailable(for: item, songId: song.id)
        syncRemotePositionOnStart(for: song, localSeek: safeInitialSeek)
        updateRemoteCommandAvailability()
        updateNowPlayingInfo()
        prepareNextItemForGapless()
        savePlaybackState()
    }

    private func armChapterSleepTarget() {
        if sleepTimerMode == .endOfChapter, sleepTargetChapterEnd == nil,
           let end = currentChapter?.endTime, end > currentTime {
            sleepTargetChapterEnd = end
        }
    }

    private func loadChaptersIfAvailable(for item: AVPlayerItem, songId: String) {
        chapterLoadTask?.cancel()
        chapterLoadTask = nil
        chapters = []

        let asset = item.asset
        let episode = currentPodcast
        chapterLoadTask = Task { [weak self] in
            if let episode, let url = episode.chaptersURL,
               let markers = try? await PodcastExtras.chapters(url, duration: episode.durationSeconds),
               !markers.isEmpty, !Task.isCancelled, let self, self.currentSong?.id == songId {
                self.chapters = markers
                self.armChapterSleepTarget()
                return
            }
            let locales = (try? await asset.load(.availableChapterLocales)) ?? []
            guard !Task.isCancelled, !locales.isEmpty else { return }

            let preferred = Locale.preferredLanguages
            var groups = (try? await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: preferred)) ?? []
            if groups.isEmpty, let firstLocale = locales.first {
                groups = (try? await asset.loadChapterMetadataGroups(withTitleLocale: firstLocale, containingItemsWithCommonKeys: [.commonKeyTitle])) ?? []
            }
            guard !Task.isCancelled, !groups.isEmpty else { return }

            var parsed: [ChapterMarker] = []
            for (idx, group) in groups.enumerated() {
                let start = group.timeRange.start.seconds
                let dur = group.timeRange.duration.seconds
                guard start.isFinite, start >= 0 else { continue }
                let end = (dur.isFinite && dur > 0) ? (start + dur) : start

                var title = "Chapter \(idx + 1)"
                if let titleItem = AVMetadataItem.metadataItems(from: group.items, withKey: AVMetadataKey.commonKeyTitle, keySpace: .common).first,
                   let loaded = try? await titleItem.load(.stringValue),
                   !loaded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    title = loaded.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                parsed.append(ChapterMarker(id: idx, title: title, startTime: start, endTime: end))
            }
            guard !Task.isCancelled, let self, self.currentSong?.id == songId else { return }
            self.chapters = parsed
            self.armChapterSleepTarget()
        }
    }

    private func cleanupItemObservers() {
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        if let failed = itemFailedObserver {
            NotificationCenter.default.removeObserver(failed)
            itemFailedObserver = nil
        }
        if let end = endObserver {
            NotificationCenter.default.removeObserver(end)
            endObserver = nil
        }
    }

    /// Deterministic non-zero 64-bit persistent ID so iOS MediaRemote & Bluetooth AVRCP (e.g. Tesla)
    /// always treat every track change as a distinct item and refresh cover-art image handles.
    private func persistentID(for songId: String) -> UInt64 {
        var hash: UInt64 = 14695981039346656037
        for byte in songId.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return hash == 0 ? 1 : hash
    }

    /// Normalizes artwork to a <=600px opaque bitmap so Bluetooth AVRCP BIP transfers quickly & reliably.
    private func normalizedNowPlayingImage(_ image: UIImage) -> UIImage {
        let maxDim: CGFloat = 600
        let w = image.size.width
        let h = image.size.height
        guard w > 0, h > 0 else { return image }
        let scaleFactor = min(1.0, maxDim / max(w, h))
        let targetSize = CGSize(width: max(1, (w * scaleFactor).rounded()), height: max(1, (h * scaleFactor).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    private func makeMediaArtwork(from image: UIImage) -> MPMediaItemArtwork {
        let prepared = normalizedNowPlayingImage(image)
        return MPMediaItemArtwork(boundsSize: prepared.size) { _ in prepared }
    }

    private func updateNowPlayingInfo() {
        guard let song = currentSong else { return }
        let effectiveDuration = duration > 0 ? duration : Double(song.duration)
        lastNowPlayingDuration = effectiveDuration
        var info: [String: Any] = [
            MPMediaItemPropertyPersistentID: NSNumber(value: persistentID(for: song.id)),
            MPNowPlayingInfoPropertyExternalContentIdentifier: song.id,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyArtist: song.artist,
            MPMediaItemPropertyAlbumTitle: song.album,
            MPMediaItemPropertyPlaybackDuration: effectiveDuration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(activePlaybackRate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(activePlaybackRate),
            MPNowPlayingInfoPropertyPlaybackQueueIndex: currentIndex,
            MPNowPlayingInfoPropertyPlaybackQueueCount: queue.count
        ]
        if currentArtworkSongId == song.id, let artwork = currentArtwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }

    private func prepareNowPlayingArtwork(for song: Song) {
        artworkTask?.cancel()
        artworkTask = nil

        // Attach local cached artwork synchronously BEFORE the first nowPlayingInfo publish
        // so Bluetooth cars never receive the previous track's stale artwork.
        if let localImage = offlineStore?.localArtworkImage(for: song.coverArt) {
            currentArtworkSongId = song.id
            currentArtwork = makeMediaArtwork(from: localImage)
            return
        }

        // Clear stale artwork from the previous track while fetching the new cover art.
        currentArtworkSongId = nil
        currentArtwork = nil

        let artworkFetchURL: URL?
        let cacheArtId: String?
        if let extURLStr = externalArtworkURLs[song.id], let extURL = URL(string: extURLStr) {
            artworkFetchURL = extURL
            cacheArtId = nil
        } else if let artId = song.coverArt, !artId.isEmpty,
                  let navURL = client?.coverArtURL(id: artId, size: 600) {
            artworkFetchURL = navURL
            cacheArtId = artId
        } else {
            return
        }
        guard let url = artworkFetchURL else { return }

        let targetSongId = song.id
        artworkTask = Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  !Task.isCancelled,
                  let image = UIImage(data: data) else { return }
            guard let self, self.currentSong?.id == targetSongId else { return }
            if let cacheArtId {
                self.offlineStore?.saveArtworkData(data, for: cacheArtId)
            }
            self.currentArtworkSongId = targetSongId
            self.currentArtwork = self.makeMediaArtwork(from: image)
            self.updateNowPlayingInfo()
        }
    }
}
