import SwiftUI

struct NowPlayingView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showQueueSheet = false
    @State private var podcastNotes: PodcastEpisode?
    @State private var showChaptersSheet = false
    @State private var showBookmarkPrompt = false
    @State private var bookmarkNoteDraft = ""
    @State private var showLyricsOverlay = false
    @State private var lyricLines: [LyricLine] = []
    @State private var isLoadingLyrics = false
    @State private var lyricsSongId: String? = nil
    @State private var showPlaylistSheet = false
    @State private var geniusSeedSong: Song? = nil

    private let speedChoices: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]

    var body: some View {
        let p = appState.palette
        let player = appState.player

        ZStack {
            BrushedChassisBackground(palette: p)

            VStack(spacing: 0) {
                // Top bar: Chevron, NOW PLAYING + vintage 4.5pt indicator lamp, iPod wheel toggle
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(p.ink)
                            .frame(width: 36, height: 36)
                            .background(p.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(p.line.opacity(0.7), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss Now Playing")

                    Spacer()

                    HStack(spacing: 7) {
                        VintageIndicatorLamp(isLit: player.isPlaying, palette: p, size: 5)
                        Text("NOW PLAYING")
                            .font(.system(size: 11, weight: .bold))
                            .tracking(1.5)
                            .foregroundStyle(p.inkMuted)
                    }

                    Spacer()

                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        dismiss()
                        appState.enterWheelMode(startInNowPlaying: true)
                    } label: {
                        Image(systemName: "ipod")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(appState.isWheelMode ? p.accentInk : p.ink)
                            .frame(width: 36, height: 36)
                            .background(
                                appState.isWheelMode ? p.playKey : p.card,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(p.line.opacity(0.7), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open iPod Wheel Mode")
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 10)

                RetroStripeBar(palette: p)

                if let song = player.currentSong {
                    Spacer(minLength: 10)

                    // Centerpiece: Printed Cassette J-Card with inset frosted lyrics overlay
                    CassetteJCardView(song: song, palette: p, showOverlay: showLyricsOverlay) {
                        interactiveLyricsGlassOverlay(palette: p, currentTime: player.currentTime)
                    }
                    .id(song.id)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .move(edge: .trailing).combined(with: .opacity),
                                removal: .move(edge: .leading).combined(with: .opacity)
                            )
                    )
                    .animation(.easeOut(duration: 0.24), value: song.id)
                    .contextMenu {
                        SongContextMenuItems(
                            song: song,
                            onAddToPlaylist: { showPlaylistSheet = true },
                            onStartGeniusMix: { geniusSeedSong = song }
                        )
                    }

                    Spacer(minLength: 12)

                    // Track info + inline Favorite / Shuffle / Repeat row (left-aligned, clean 44pt targets)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(song.title)
                            .font(.system(size: 23, weight: .semibold))
                            .foregroundStyle(p.ink)
                            .lineLimit(1)

                        Text("\(song.artist) — \(song.album)")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(p.marigoldSoft)
                            .lineLimit(1)

                        if player.isCurrentTrackSpokenAudio, let chapter = player.currentChapter {
                            HStack(spacing: 10) {
                                Button {
                                    showChaptersSheet = true
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "list.bullet.indent")
                                            .font(.system(size: 10, weight: .bold))
                                        Text(chapter.title)
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(p.inkMuted)
                                }
                                .buttonStyle(.plain)

                                if player.canUndoLastJump {
                                    Button {
                                        UISelectionFeedbackGenerator().selectionChanged()
                                        player.undoLastJump()
                                        appState.showToast("Returned to previous spot")
                                    } label: {
                                        HStack(spacing: 3) {
                                            Image(systemName: "arrow.uturn.backward")
                                                .font(.system(size: 9, weight: .bold))
                                            Text("Undo")
                                                .font(.system(size: 10, weight: .bold))
                                        }
                                        .foregroundStyle(p.ledActive)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        HStack(spacing: 8) {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                Task { await appState.toggleFavorite(song: song) }
                            } label: {
                                Image(systemName: song.starred ? "heart.fill" : "heart")
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundStyle(song.starred ? p.coral : p.inkMuted)
                                    .frame(width: 44, height: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(song.starred ? "Remove Favorite" : "Favorite")

                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                player.isShuffleEnabled.toggle()
                            } label: {
                                Image(systemName: "shuffle")
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundStyle(player.isShuffleEnabled ? p.stripe1 : p.inkMuted)
                                    .frame(width: 44, height: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(player.isShuffleEnabled ? "Disable Shuffle" : "Enable Shuffle")

                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                player.cycleRepeatMode()
                            } label: {
                                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundStyle(player.repeatMode == .off ? p.inkMuted : p.stripe1)
                                    .frame(width: 44, height: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(repeatAccessibilityLabel(player.repeatMode))

                            Spacer()

                            if player.isCurrentTrackSpokenAudio {
                                Button {
                                    bookmarkNoteDraft = ""
                                    showBookmarkPrompt = true
                                } label: {
                                    Image(systemName: "bookmark.badge.plus")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(p.inkMuted)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .background(p.key, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Add Bookmark")

                                Menu {
                                    if player.sleepTimerMode != .off {
                                        Button {
                                            player.extendSleepTimer(byMinutes: 5)
                                            appState.showToast("Extended sleep timer +5m")
                                        } label: {
                                            Label("Extend +5 min", systemImage: "plus.circle")
                                        }
                                        Button {
                                            player.extendSleepTimer(byMinutes: 15)
                                            appState.showToast("Extended sleep timer +15m")
                                        } label: {
                                            Label("Extend +15 min", systemImage: "plus.circle.fill")
                                        }
                                        Divider()
                                    }
                                    Button {
                                        player.setSleepTimer(.off)
                                    } label: {
                                        if player.sleepTimerMode == .off {
                                            Label("Off", systemImage: "checkmark")
                                        } else {
                                            Text("Off")
                                        }
                                    }
                                    ForEach([15, 30, 45, 60], id: \.self) { mins in
                                        Button {
                                            player.setSleepTimer(.minutes(mins))
                                            appState.showToast("Sleep timer: \(mins)m")
                                        } label: {
                                            if player.sleepTimerMode == .minutes(mins) {
                                                Label("\(mins) minutes", systemImage: "checkmark")
                                            } else {
                                                Text("\(mins) minutes")
                                            }
                                        }
                                    }
                                    if !player.chapters.isEmpty {
                                        Button {
                                            player.setSleepTimer(.endOfChapter)
                                            appState.showToast("Sleep at end of chapter")
                                        } label: {
                                            if player.sleepTimerMode == .endOfChapter {
                                                Label("End of chapter", systemImage: "checkmark")
                                            } else {
                                                Text("End of chapter")
                                            }
                                        }
                                    }
                                    Button {
                                        player.setSleepTimer(.endOfTrack)
                                        appState.showToast("Sleep at end of track")
                                    } label: {
                                        if player.sleepTimerMode == .endOfTrack {
                                            Label("End of track", systemImage: "checkmark")
                                        } else {
                                            Text("End of track")
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: player.sleepTimerMode == .off ? "moon" : "moon.fill")
                                            .font(.system(size: 11, weight: .bold))
                                        if let lbl = player.sleepTimerShortLabel {
                                            Text(lbl)
                                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        }
                                    }
                                    .foregroundStyle(player.sleepTimerMode == .off ? p.inkMuted : p.ledActive)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .background(p.key, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                                }

                                Menu {
                                    ForEach(speedChoices, id: \.self) { rate in
                                        Button {
                                            player.setSpokenSpeed(rate)
                                        } label: {
                                            if abs(player.activePlaybackRate - rate) < 0.01 {
                                                Label(formatSpeed(rate), systemImage: "checkmark")
                                            } else {
                                                Text(formatSpeed(rate))
                                            }
                                        }
                                    }
                                } label: {
                                    Text(formatSpeed(player.activePlaybackRate))
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(p.stripe1)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(p.key, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                                }
                            }
                        }
                        .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)

                    // Warm, matte mechanical tape-position scrubber
                    MechanicalTapeScrubber(
                        currentTime: player.currentTime,
                        duration: player.duration,
                        palette: p,
                        seed: song.id,
                        podcastPrecision: player.currentPodcast != nil
                    ) { target in
                        player.seek(to: target)
                        if player.currentPodcast != nil { player.persistSpokenPositionIfNeeded() }
                    }
                    .id(song.id)
                    .padding(.horizontal, 24)
                    .padding(.top, 4)

                    // Flat, subdued molded cassette-deck transport keycaps (with -15s/+30s for Podcasts & Audiobooks)
                    HStack(spacing: 18) {
                        Button {
                            if player.isCurrentTrackSpokenAudio {
                                player.skip(by: -15)
                            } else {
                                player.previous()
                            }
                        } label: {
                            Image(systemName: player.isCurrentTrackSpokenAudio ? "gobackward.15" : "backward.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(p.ink)
                        }
                        .buttonStyle(
                            MoldedKeycapButtonStyle(
                                fill: p.key,
                                border: p.line,
                                cornerRadius: 8,
                                width: 64,
                                height: 52
                            )
                        )
                        .accessibilityLabel(player.isCurrentTrackSpokenAudio ? "Skip Back 15 Seconds" : "Previous Track")

                        Button {
                            player.togglePlayPause()
                        } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 25, weight: .semibold))
                                .foregroundStyle(p.accentInk)
                        }
                        .buttonStyle(
                            MoldedKeycapButtonStyle(
                                fill: p.playKey,
                                border: p.line,
                                cornerRadius: 12,
                                width: 88,
                                height: 58,
                                hapticStyle: .medium
                            )
                        )
                        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

                        Button {
                            if player.isCurrentTrackSpokenAudio {
                                player.skip(by: 30)
                            } else {
                                player.next()
                            }
                        } label: {
                            Image(systemName: player.isCurrentTrackSpokenAudio ? "goforward.30" : "forward.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(p.ink)
                        }
                        .buttonStyle(
                            MoldedKeycapButtonStyle(
                                fill: p.key,
                                border: p.line,
                                cornerRadius: 8,
                                width: 64,
                                height: 52
                            )
                        )
                        .accessibilityLabel(player.isCurrentTrackSpokenAudio ? "Skip Forward 30 Seconds" : "Next Track")
                    }
                    .padding(.top, 10)
                    .padding(.bottom, 16)

                    // Integrated bottom utility dock (NO AirPlay, NO floating glass container)
                    Divider()
                        .overlay(p.line.opacity(0.65))
                        .padding(.horizontal, 20)

                    Group {
                        if let episode = player.currentPodcast {
                            HStack(spacing: 0) {
                                if !player.chapters.isEmpty {
                                    dockActionButton(title: "Chapters", icon: "list.bullet.indent", tint: p.stripe1) {
                                        showChaptersSheet = true
                                    }
                                }
                                dockActionButton(title: episode.transcriptURL?.isEmpty == false ? "Transcript" : "Notes",
                                                 icon: "text.quote", tint: p.inkMuted) { podcastNotes = episode }
                                dockActionButton(title: "Up Next", icon: "list.bullet", tint: p.inkMuted) { showQueueSheet = true }
                                Menu { PodcastDownloadAction(episode: episode) } label: {
                                    Image(systemName: appState.podcastStore.localPodcast(episode.id) == nil ? "arrow.down.circle" : "checkmark.circle.fill")
                                        .frame(width: 40, height: 44)
                                }
                                let saved = appState.podcastStore.saved(episode)
                                dockActionButton(title: saved ? "Saved" : "Save", icon: saved ? "bookmark.fill" : "bookmark",
                                                 tint: saved ? p.stripe1 : p.inkMuted) { appState.podcastStore.bookmark(episode) }
                            }
                        } else {
                            HStack(spacing: 0) {
                                if player.isCurrentTrackSpokenAudio && !player.chapters.isEmpty {
                                    dockActionButton(
                                        title: "Chapters",
                                        icon: "list.bullet.indent",
                                        tint: p.stripe1
                                    ) {
                                        showChaptersSheet = true
                                    }
                                } else {
                                    dockActionButton(
                                        title: "Lyrics",
                                        icon: showLyricsOverlay ? "quote.bubble.fill" : "quote.bubble",
                                        tint: showLyricsOverlay ? p.stripe1 : p.inkMuted
                                    ) {
                                        withAnimation(.easeInOut(duration: 0.22)) {
                                            showLyricsOverlay.toggle()
                                        }
                                        if showLyricsOverlay {
                                            loadLyricsIfNeeded(for: song)
                                        }
                                    }
                                }

                                dockActionButton(
                                    title: "Up Next",
                                    icon: "list.bullet",
                                    tint: p.inkMuted
                                ) {
                                    showQueueSheet = true
                                }

                                let isSaved = appState.offlineStore.isDownloaded(song.id)
                                dockActionButton(
                                    title: isSaved ? "Saved" : "Download",
                                    icon: isSaved ? "checkmark.circle.fill" : "arrow.down.circle",
                                    tint: isSaved ? p.stripe2 : p.inkMuted
                                ) {
                                    if isSaved {
                                        appState.offlineStore.removeDownload(songId: song.id)
                                        appState.showToast("Removed Download")
                                    } else {
                                        Task {
                                            appState.showToast("Saving Offline…")
                                            let ok = await appState.offlineStore.download(song: song, using: appState.client)
                                            appState.showToast(ok ? "Saved Offline" : "Download failed — check connection")
                                        }
                                    }
                                }

                                Menu {
                                    Button {
                                        Task { await appState.toggleFavorite(song: song) }
                                    } label: {
                                        Label(song.starred ? "Unfavorite" : "Favorite", systemImage: song.starred ? "heart.slash" : "heart")
                                    }

                                    if appState.offlineStore.isDownloaded(song.id) {
                                        Button(role: .destructive) {
                                            appState.offlineStore.removeDownload(songId: song.id)
                                            appState.showToast("Removed Download")
                                        } label: {
                                            Label("Remove Download", systemImage: "trash")
                                        }
                                    } else {
                                        Button {
                                            Task {
                                                appState.showToast("Downloading…")
                                                let ok = await appState.offlineStore.download(song: song, using: appState.client)
                                                appState.showToast(ok ? "Saved Offline" : "Download failed — check connection")
                                            }
                                        } label: {
                                            Label("Download", systemImage: "arrow.down.circle")
                                        }
                                    }

                                    if !song.id.hasPrefix("ext:") {
                                        Button {
                                            showPlaylistSheet = true
                                        } label: {
                                            Label("Add to Playlist", systemImage: "text.badge.plus")
                                        }

                                        Button {
                                            geniusSeedSong = song
                                        } label: {
                                            Label("Start Genius Mix", systemImage: "sparkles")
                                        }
                                    }

                                    ShareLink(item: "\(song.title) — \(song.artist)") {
                                        Label("Share", systemImage: "square.and.arrow.up")
                                    }
                                } label: {
                                    VStack(spacing: 5) {
                                        Image(systemName: "ellipsis")
                                            .font(.system(size: 19, weight: .medium))
                                            .frame(height: 22)
                                        Text("More")
                                            .font(.system(size: 11, weight: .medium))
                                    }
                                    .foregroundStyle(p.inkMuted)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    .padding(.bottom, 10)
                } else {
                    Spacer()
                    Text("Nothing playing yet")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(p.inkMuted)
                    Spacer()
                }
            }
        }
        .onChange(of: appState.player.currentSong?.id) { _, _ in
            if appState.player.currentPodcast != nil || (appState.player.isCurrentTrackSpokenAudio && !appState.player.chapters.isEmpty) {
                showLyricsOverlay = false
            } else if showLyricsOverlay, let song = appState.player.currentSong {
                loadLyricsIfNeeded(for: song)
            }
        }
        .onChange(of: appState.player.chapters.isEmpty) { _, isEmpty in
            if appState.player.isCurrentTrackSpokenAudio && !isEmpty {
                showLyricsOverlay = false
            }
        }
        .sheet(isPresented: $showQueueSheet) {
            if player.currentPodcast != nil { PodcastLibrarySheet() }
            else { QueueSheetView() }
        }
        .sheet(item: $podcastNotes) { episode in
            PodcastNotes(episode: episode)
        }
        .sheet(isPresented: $showChaptersSheet) {
            ChaptersSheetView()
        }
        .alert("Add Bookmark", isPresented: $showBookmarkPrompt) {
            TextField("Optional note (e.g. Great quote)", text: $bookmarkNoteDraft)
            Button("Save") {
                player.addBookmark(note: bookmarkNoteDraft)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                appState.showToast("Bookmark saved")
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(player.currentChapter.map { "At \($0.title)" } ?? "Save current spot")
        }
        .sheet(isPresented: $showPlaylistSheet) {
            if let song = player.currentSong {
                AddToPlaylistSheet(songs: [song])
            }
        }
        .sheet(item: $geniusSeedSong) { seed in
            GeniusMixSheet(seedSong: seed)
        }
    }

    private func formatSpeed(_ rate: Float) -> String {
        rate == floor(rate) ? String(format: "%.0f×", rate) : String(format: "%.2g×", rate)
    }

    private func dockActionButton(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .medium))
                    .frame(height: 22)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func repeatAccessibilityLabel(_ mode: RepeatMode) -> String {
        switch mode {
        case .off: return "Repeat Off"
        case .all: return "Repeat All"
        case .one: return "Repeat One"
        }
    }

    // MARK: - Interactive Frosted Lyrics Overlay (Inset inside Cassette J-Card)

    private func activeLyricIndex(for currentTime: Double) -> Int? {
        if lyricLines.contains(where: { $0.time != nil }) {
            var best: Int? = nil
            for (idx, line) in lyricLines.enumerated() {
                if let t = line.time, t <= currentTime + 0.25 {
                    best = idx
                }
            }
            return best
        }
        guard !lyricLines.isEmpty, appState.player.duration > 1 else { return nil }
        let frac = min(1, max(0, currentTime / appState.player.duration))
        return min(lyricLines.count - 1, Int(floor(frac * Double(lyricLines.count))))
    }

    private func seekTargetForLyric(at idx: Int, line: LyricLine) -> Double {
        if let t = line.time { return t }
        let dur = max(1, appState.player.duration)
        let frac = Double(idx) / Double(max(1, lyricLines.count))
        return max(0, min(dur - 0.5, frac * dur))
    }

    private func interactiveLyricsGlassOverlay(palette p: RetroPalette, currentTime: Double) -> some View {
        let hasSynced = lyricLines.contains(where: { $0.time != nil })
        let activeIdx = activeLyricIndex(for: currentTime)

        return VStack(spacing: 0) {
            HStack {
                Text("LYRICS")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .tracking(1.4)
                    .foregroundStyle(p.marigoldSoft)
                Spacer()
                if !lyricLines.isEmpty {
                    Text(hasSynced ? "Tap line to seek" : "Tap line to jump")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(p.inkMuted)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 6)

            if isLoadingLyrics {
                Spacer()
                ProgressView().tint(p.marigold)
                Spacer()
            } else if lyricLines.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Text("No lyrics found for this track.")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(p.inkMuted)
                        .multilineTextAlignment(.center)
                    if let current = appState.player.currentSong {
                        Button {
                            loadLyricsIfNeeded(for: current, force: true)
                        } label: {
                            Label("Retry Backup Sources", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(p.key, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                                .foregroundStyle(p.ink)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(lyricLines.enumerated()), id: \.element.id) { idx, line in
                                let isActive = (idx == activeIdx)
                                Button {
                                    let target = seekTargetForLyric(at: idx, line: line)
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    appState.player.seek(to: target)
                                    if !appState.player.isPlaying {
                                        appState.player.resume()
                                    }
                                } label: {
                                    Text(line.text)
                                        .font(isActive ? .headline.weight(.bold) : .subheadline.weight(.medium))
                                        .foregroundStyle(isActive ? p.ledActive : p.ink.opacity(hasSynced ? 0.58 : 0.85))
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(
                                            isActive ? p.key.opacity(0.65) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        )
                                        .contentShape(Rectangle())
                                        .animation(.easeOut(duration: 0.18), value: isActive)
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 10)
                    }
                    .onChange(of: activeIdx) { _, newIdx in
                        if let newIdx {
                            withAnimation(.easeInOut(duration: 0.3)) {
                                proxy.scrollTo(newIdx, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(p.backgroundDeep.opacity(0.90))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(p.line.opacity(0.75), lineWidth: 1)
        )
    }

    private func loadLyricsIfNeeded(for song: Song, force: Bool = false) {
        guard force || lyricsSongId != song.id else { return }
        lyricsSongId = song.id

        if !force, let cached = appState.offlineStore.localLyrics(for: song.id), !cached.isEmpty {
            lyricLines = cached
            isLoadingLyrics = false
            // If cached lyrics lack timestamps, silently try upgrading to synced lyrics
            if !cached.contains(where: { $0.time != nil }) {
                Task {
                    let fetched = await appState.client.fetchSyncedLyrics(for: song)
                    if fetched.contains(where: { $0.time != nil }) {
                        if appState.offlineStore.isDownloaded(song.id) {
                            appState.offlineStore.saveLyrics(fetched, for: song.id)
                        }
                        if lyricsSongId == song.id {
                            lyricLines = fetched
                        }
                    }
                }
            }
            return
        }

        isLoadingLyrics = true
        lyricLines = []
        Task {
            let fetched = await appState.client.fetchSyncedLyrics(for: song)
            if !fetched.isEmpty, appState.offlineStore.isDownloaded(song.id) {
                appState.offlineStore.saveLyrics(fetched, for: song.id)
            }
            if lyricsSongId == song.id {
                lyricLines = fetched
                isLoadingLyrics = false
            }
        }
    }
}

struct QueueSheetView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false
    @State private var editMode: EditMode = .inactive

    var body: some View {
        let p = app.palette
        let player = app.player
        let songs = player.upcomingSongs
        NavigationStack {
            List {
                if let current = player.currentSong {
                    Section {
                        HStack(spacing: 14) {
                            CoverArtView(coverArtId: current.coverArt, size: 60, cornerRadius: 10)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(player.isPlaying ? "Now Playing" : "Paused")
                                    .font(.caption.weight(.semibold)).foregroundStyle(p.inkMuted)
                                Text(current.title).font(.headline).foregroundStyle(p.ink).lineLimit(2)
                                Text(current.artist).font(.subheadline).foregroundStyle(p.inkMuted).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            Button { player.togglePlayPause() } label: {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .frame(width: 44, height: 44)
                                    .background(p.playKey, in: Circle()).foregroundStyle(p.accentInk)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                        }
                        .padding(.vertical, 6)
                        .listRowBackground(p.cardElevated)
                    }
                }

                if songs.isEmpty {
                    ContentUnavailableView("Nothing queued", systemImage: "music.note.list",
                        description: Text("Swipe right on a song to play it next or add it to the queue."))
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        // The same track can be queued more than once.
                        ForEach(songs.indices, id: \.self) { offset in
                            let song = songs[offset]
                            Button {
                                guard !editMode.isEditing else { return }
                                player.playUpcoming(at: offset, expected: song.id)
                            } label: {
                                HStack(spacing: 12) {
                                    CoverArtView(coverArtId: song.coverArt, size: 44, cornerRadius: 7)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(song.title).font(.subheadline.weight(.semibold)).foregroundStyle(p.ink)
                                        Text(song.artist).font(.caption).foregroundStyle(p.inkMuted)
                                    }.lineLimit(1)
                                    Spacer(minLength: 0)
                                    Text(song.formattedDuration).monospacedDigit().font(.caption).foregroundStyle(p.inkMuted)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(p.card)
                        }
                        .onDelete { player.removeUpcoming(at: $0) }
                        .onMove { player.moveUpcoming(from: $0, to: $1) }
                    } header: {
                        HStack {
                            Text("\(songs.count) \(songs.count == 1 ? "song" : "songs")")
                            Spacer()
                            Button("Clear") { confirmClear = true }.foregroundStyle(p.coral)
                        }
                        .textCase(nil)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(p.background)
            .navigationTitle("Up Next")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !songs.isEmpty {
                        Button(editMode.isEditing ? "Finish Editing" : "Edit") {
                            withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .environment(\.editMode, $editMode)
            .onChange(of: songs.isEmpty) { _, empty in if empty { editMode = .inactive } }
            .confirmationDialog("Clear all upcoming songs?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear Up Next", role: .destructive) { player.clearUpcoming() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("The current song will keep playing.") }
        }
    }
}

struct ChaptersSheetView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) var dismiss

    var body: some View {
        let p = appState.palette
        let player = appState.player
        let activeId = player.currentChapter?.id
        let songId = player.currentSong?.id ?? ""

        NavigationStack {
            List {
                let savedMarks = player.bookmarks(for: songId)
                if !savedMarks.isEmpty {
                    Section("Bookmarks (\(savedMarks.count))") {
                        ForEach(savedMarks) { mark in
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                player.jumpToBookmark(mark)
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "bookmark.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(p.marigold)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(mark.note.isEmpty ? (mark.chapterTitle ?? "Bookmark") : mark.note)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(p.ink)
                                            .lineLimit(1)
                                        Text("\(formatChapterTime(mark.time))\(mark.chapterTitle.map { " · \($0)" } ?? "")")
                                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                                            .foregroundStyle(p.inkMuted)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(p.card)
                        }
                        .onDelete { offsets in
                            for idx in offsets where savedMarks.indices.contains(idx) {
                                player.removeBookmark(savedMarks[idx], songId: songId)
                            }
                        }
                    }
                }

                if player.canUndoLastJump, let jumpPos = player.lastJumpPosition {
                    Section {
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            player.undoLastJump()
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "arrow.uturn.backward.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(p.ledActive)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("Undo Last Jump")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(p.ink)
                                    Text("Return to \(formatChapterTime(jumpPos))\(player.lastJumpChapterTitle.map { " · \($0)" } ?? "")")
                                        .font(.caption)
                                        .foregroundStyle(p.inkMuted)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(p.key)
                    }
                }

                if let active = player.currentChapter {
                    Section {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("CURRENT CHAPTER")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(p.stripe1)
                                Text(active.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(p.ink)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                player.restartCurrentChapter()
                                appState.showToast("Restarted chapter")
                                dismiss()
                            } label: {
                                Label("Restart", systemImage: "arrow.counterclockwise")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(p.ink)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(p.key, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                        .listRowBackground(p.card)
                    }
                }

                Section("Table of Contents") {
                    if player.chapters.isEmpty {
                        Text("No chapter markers found in this file.")
                            .font(.subheadline)
                            .foregroundStyle(p.inkMuted)
                            .listRowBackground(p.card)
                    } else {
                        ForEach(player.chapters) { chapter in
                            let isActive = chapter.id == activeId
                            let savedPos = !isActive ? player.savedPosition(for: chapter, songId: songId) : nil
                            HStack(spacing: 10) {
                                Button {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    player.jumpToChapter(chapter, restart: false)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 12) {
                                        Text("\(chapter.id + 1)")
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(isActive ? p.ledActive : p.inkMuted)
                                            .frame(width: 28, alignment: .trailing)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(chapter.title)
                                                .font(.subheadline.weight(isActive ? .bold : .medium))
                                                .foregroundStyle(isActive ? p.ledActive : p.ink)
                                                .lineLimit(2)
                                            HStack(spacing: 6) {
                                                Text(formatChapterTime(chapter.startTime))
                                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                                    .foregroundStyle(p.inkMuted)
                                                if let savedPos {
                                                    Text("· Resume \(formatChapterTime(savedPos - chapter.startTime))")
                                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                                        .foregroundStyle(p.stripe1)
                                                }
                                            }
                                        }
                                        Spacer()
                                        if isActive {
                                            Image(systemName: "waveform")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(p.ledActive)
                                        }
                                    }
                                    .padding(.vertical, 3)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if isActive || savedPos != nil {
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        player.jumpToChapter(chapter, restart: true)
                                        appState.showToast("Restarted \(chapter.title)")
                                        dismiss()
                                    } label: {
                                        Image(systemName: "arrow.counterclockwise")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(p.inkMuted)
                                            .frame(width: 32, height: 32)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Restart \(chapter.title)")
                                }
                            }
                            .listRowBackground(isActive ? p.key : p.card)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(p.background)
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func formatChapterTime(_ secs: Double) -> String {
        guard secs.isFinite && secs >= 0 else { return "0:00" }
        let total = Int(secs)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
