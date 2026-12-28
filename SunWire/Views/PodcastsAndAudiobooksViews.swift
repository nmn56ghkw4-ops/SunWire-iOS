import SwiftUI

struct PodcastCover: View {
    @EnvironmentObject var app: AppState
    let url: URL?
    let side: CGFloat
    var cornerRadius: CGFloat? = nil
    var showShadow: Bool = false

    private var radius: CGFloat { cornerRadius ?? max(8, side * 0.1) }

    var body: some View {
        let p = app.palette
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(
                        colors: [p.key, p.card],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "waveform")
                        .font(.system(size: max(14, side * 0.28), weight: .semibold))
                        .foregroundStyle(p.marigoldSoft.opacity(0.65))
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(p.lineSoft.opacity(0.85), lineWidth: 0.75)
        )
        .shadow(
            color: showShadow ? .black.opacity(0.28) : .clear,
            radius: showShadow ? 8 : 0,
            x: 0,
            y: showShadow ? 4 : 0
        )
        .accessibilityHidden(true)
    }
}

private struct PodcastSpeedMenu: View {
    var feed: String? = nil
    @EnvironmentObject var app: AppState
    var body: some View {
        let rate = feed.flatMap { app.podcastStore.preferences($0).speed } ?? (feed == nil && app.player.currentPodcast != nil ? app.player.activePlaybackRate : app.player.spokenPlaybackRate)
        Menu {
            ForEach([Float(0.75), 1, 1.25, 1.5, 1.75, 2], id: \.self) { speed in
                Button { app.player.setSpokenSpeed(speed, feed: feed) } label: {
                    let title = String(format: "%.3g×", speed)
                    if speed == rate { Label(title, systemImage: "checkmark") }
                    else { Text(title) }
                }
            }
        } label: {
            Text(feed == nil ? String(format: "Playback Speed · %.3g×", rate) : String(format: "%.3g×", rate))
                .font(.subheadline.bold()).monospacedDigit()
        }
        .accessibilityLabel("Playback speed")
    }
}

private struct PodcastPlay: View {
    enum Style { case resume, row, prominent }
    @EnvironmentObject var app: AppState
    let episode: PodcastEpisode
    let style: Style
    private var key: String { "ext:" + episode.id }
    private var offset: Double { app.podcastStore.position(for: key) }
    private var p: RetroPalette { app.palette }
    private var active: Bool { app.player.currentSong?.id == key && app.player.isPlaying }
    private var isPlayed: Bool { app.podcastStore.played(key) }
    private var isDownloaded: Bool { app.podcastStore.localPodcast(episode.id) != nil }
    private var isDownloading: Bool { app.podcastStore.downloading.contains(episode.id) }
    private var progressFraction: Double? {
        guard offset > 0, episode.durationSeconds > 0, !isPlayed else { return nil }
        return min(1.0, max(0.0, offset / Double(episode.durationSeconds)))
    }

    private var length: String {
        if isPlayed { return "Played" }
        let duration = Double(episode.durationSeconds)
        if offset > 0 && duration <= offset { return "\(Int(offset / 60)) min in" }
        guard duration > 0 else { return "Play" }
        let minutes = max(1, Int(ceil((duration - offset) / 60)))
        let formatted = minutes >= 60 ? "\(minutes / 60) hr \(minutes % 60) min" : "\(minutes) min"
        return offset > 0 ? formatted + " left" : formatted
    }

    private var info: String {
        var parts = [String]()
        if let date = episode.publishedAt { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        if let season = episode.season { parts.append("S\(season)") }
        if let number = episode.episodeNumber { parts.append("E\(number)") }
        return parts.joined(separator: " · ")
    }

    private func play() {
        if app.player.currentSong?.id == key && !isPlayed {
            app.player.togglePlayPause()
            return
        }
        guard let url = URL(string: episode.audioUrl),
              ["http","https"].contains(url.scheme?.lowercased() ?? "") else {
            app.showToast("Episode audio is unavailable")
            return
        }
        app.player.playPodcast(episode)
    }

    var body: some View {
        HStack(alignment: style == .row ? .top : .center, spacing: 6) {
            Button(action: play) {
                if style == .prominent {
                    Label(active ? "Pause" : (offset > 0 ? "Resume" : "Play Latest"),
                          systemImage: active ? "pause.fill" : "play.fill")
                        .font(.subheadline.bold()).frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(p.playKey, in: Capsule()).foregroundStyle(p.accentInk)
                } else if style == .resume {
                    HStack(alignment: .center, spacing: 14) {
                        PodcastCover(
                            url: episode.artworkUrl.flatMap { URL(string: $0) },
                            side: 92,
                            cornerRadius: 11,
                            showShadow: true
                        )
                        VStack(alignment: .leading, spacing: 5) {
                            Text(active ? "NOW PLAYING" : "CONTINUE LISTENING")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .tracking(1.0)
                                .foregroundStyle(p.ledActive)
                            Text(episode.title)
                                .font(.subheadline.weight(.bold))
                                .lineLimit(2)
                                .foregroundStyle(p.ink)
                                .multilineTextAlignment(.leading)
                            Text(episode.showTitle)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(p.marigoldSoft)
                                .lineLimit(1)
                            if let frac = progressFraction {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(p.lineSoft.opacity(0.6))
                                            .frame(height: 4)
                                        Capsule()
                                            .fill(p.marigold)
                                            .frame(width: max(4, geo.size.width * CGFloat(frac)), height: 4)
                                    }
                                }
                                .frame(height: 4)
                                .padding(.top, 2)
                            }
                            HStack(spacing: 6) {
                                Text(length)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(p.inkMuted)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Label(active ? "Playing" : "Resume", systemImage: active ? "waveform" : "play.fill")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(p.accentInk)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(p.playKey, in: Capsule())
                                    .fixedSize()
                            }
                            .padding(.top, 1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(13)
                    .background(p.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(p.line.opacity(0.85), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.22), radius: 8, x: 0, y: 4)
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        ZStack(alignment: .topTrailing) {
                            PodcastCover(
                                url: episode.artworkUrl.flatMap { URL(string: $0) },
                                side: 72,
                                cornerRadius: 10
                            )
                            if isDownloaded {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(p.stripe2)
                                    .background(Color.black.opacity(0.65), in: Circle())
                                    .padding(4)
                            } else if isDownloading {
                                ProgressView()
                                    .scaleEffect(0.65)
                                    .tint(p.ledActive)
                                    .padding(4)
                                    .background(Color.black.opacity(0.55), in: Circle())
                                    .padding(3)
                            }
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 5) {
                                Text(episode.showTitle)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(p.marigoldSoft)
                                    .lineLimit(1)
                                if !info.isEmpty {
                                    Text("·")
                                        .font(.caption2.bold())
                                        .foregroundStyle(p.inkMuted.opacity(0.7))
                                    Text(info)
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundStyle(p.inkMuted)
                                        .lineLimit(1)
                                }
                            }
                            Text(episode.title)
                                .font(.subheadline.weight(.bold))
                                .lineLimit(2)
                                .foregroundStyle(isPlayed ? p.inkMuted : p.ink)
                                .multilineTextAlignment(.leading)
                            if !episode.summary.isEmpty {
                                Text(episode.summary)
                                    .lineLimit(2)
                                    .font(.caption)
                                    .foregroundStyle(p.inkMuted)
                                    .multilineTextAlignment(.leading)
                            }
                            if let frac = progressFraction {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(p.lineSoft.opacity(0.55))
                                            .frame(height: 3)
                                        Capsule()
                                            .fill(p.marigold)
                                            .frame(width: max(4, geo.size.width * CGFloat(frac)), height: 3)
                                    }
                                }
                                .frame(height: 3)
                                .padding(.top, 1)
                            }
                            HStack(spacing: 8) {
                                Label(
                                    active ? "Playing" : length,
                                    systemImage: active ? "pause.fill" : (isPlayed ? "checkmark" : "play.fill")
                                )
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(active ? p.accentInk : (isPlayed ? p.inkMuted : p.ink))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(active ? p.playKey : p.key, in: Capsule())
                                .overlay(
                                    Capsule().strokeBorder(p.line.opacity(active ? 0 : 0.8), lineWidth: 0.75)
                                )
                                .fixedSize()

                                if app.podcastStore.saved(episode) {
                                    Image(systemName: "bookmark.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(p.ledActive)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.top, 2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .contextMenu { PodcastActions(episode: episode) }

            if style == .row {
                Menu { PodcastActions(episode: episode) } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 30, height: 38)
                        .foregroundStyle(p.inkMuted)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Episode options")
            }
        }
    }
}

struct PodcastsLibraryView: View {
    @EnvironmentObject var app: AppState
    @State private var showSync = false
    var body: some View {
        let p = app.palette
        PodcastShelves(store: app.podcastStore, p: p)
            .navigationTitle("Podcasts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink {
                        PodcastDiscovery(store: app.podcastStore, p: p)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "safari")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Discover")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(p.marigoldSoft)
                    }
                    Menu {
                        PodcastSpeedMenu()
                        Button { showSync = true } label: {
                            Label("Podcast Sync", systemImage: "arrow.triangle.2.circlepath")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(p.inkMuted)
                            .accessibilityLabel("Podcast Settings")
                    }
                }
            }
            .sheet(isPresented: $showSync) { PodcastSyncSettings(store: app.podcastStore) }
            .task {
                await app.podcastStore.synchronize()
                await app.podcastStore.refreshFollowing()
            }
    }
}

private struct PodcastShelves: View {
    private enum EpisodeFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case unplayed = "Unplayed"
        case downloaded = "Downloaded"
        var id: String { rawValue }
    }

    @ObservedObject var store: PodcastStore
    let p: RetroPalette
    @State private var query = ""
    @State private var results: [PodcastShow] = []
    @State private var searching = false
    @State private var failed = false
    @State private var limit = 10
    @State private var showLibrary = false
    @State private var selectedLibraryTab = 0
    @State private var episodeFilter: EpisodeFilter = .all
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private let gridColumns = [
        GridItem(.flexible(), spacing: 16, alignment: .top),
        GridItem(.flexible(), spacing: 16, alignment: .top)
    ]

    private func unplayedCount(for show: PodcastShow) -> Int {
        guard let list = store.catalog[show.feedKey] else { return 0 }
        return list.filter { !store.played("ext:" + $0.id) }.count
    }

    private func showCard(_ show: PodcastShow, showBadge: Bool = true) -> some View {
        let unplayed = showBadge ? unplayedCount(for: show) : 0
        return NavigationLink {
            PodcastShowDetailView(show: show, store: store, p: p)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear.aspectRatio(1, contentMode: .fit).overlay {
                    GeometryReader { geo in
                        ZStack(alignment: .topTrailing) {
                            PodcastCover(
                                url: show.artworkURL,
                                side: geo.size.width,
                                cornerRadius: 12,
                                showShadow: true
                            )
                            if unplayed > 0 {
                                Text("\(unplayed)")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(p.ledActive)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(Color.black.opacity(0.68), in: Capsule())
                                    .padding(7)
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(show.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2, reservesSpace: true)
                        .foregroundStyle(p.ink)
                        .multilineTextAlignment(.leading)
                    Text(show.author.isEmpty ? " " : show.author)
                        .font(.caption)
                        .lineLimit(1)
                        .foregroundStyle(p.marigoldSoft)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(store.isSubscribed(show) ? "Unfollow" : "Follow") { store.toggleSubscribe(show) }
        }
    }

    private func shows(_ values: [PodcastShow], showBadges: Bool = true) -> some View {
        LazyVGrid(columns: gridColumns, spacing: 20) {
            ForEach(values) { show in showCard(show, showBadge: showBadges) }
        }
    }

    private var myShows: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                heading("My Shows")
                Spacer()
                NavigationLink {
                    ScrollView {
                        shows(store.subscriptions)
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                            .padding(.bottom, 108)
                    }
                    .foregroundStyle(p.ink)
                    .background(BrushedChassisBackground(palette: p))
                    .navigationTitle("My Shows")
                    .navigationBarTitleDisplayMode(.inline)
                } label: {
                    HStack(spacing: 3) {
                        Text("See All")
                            .font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.caption2.bold())
                    }
                    .foregroundStyle(p.marigoldSoft)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(store.subscriptions) { show in
                        showCard(show).frame(width: 144)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.title3.weight(.bold)).foregroundStyle(p.ink).padding(.top, 4)
    }

    private func openLibrary(tab: Int) {
        selectedLibraryTab = tab
        showLibrary = true
    }

    private var listeningQueue: some View {
        let queue = store.upcoming
        let savedCount = store.savedEpisodes.count
        let downloadCount = store.offline.files.count
        return VStack(spacing: 0) {
            if let next = queue.first {
                Button { openLibrary(tab: 0) } label: {
                    HStack(spacing: 12) {
                        PodcastCover(
                            url: next.artworkUrl.flatMap { URL(string: $0) },
                            side: 48,
                            cornerRadius: 8
                        )
                        VStack(alignment: .leading, spacing: 3) {
                            Text("UP NEXT · \(queue.count) IN QUEUE")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .tracking(0.9)
                                .foregroundStyle(p.ledActive)
                            Text(next.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(p.ink)
                                .lineLimit(1)
                            Text(next.showTitle)
                                .font(.caption)
                                .foregroundStyle(p.inkMuted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(p.inkMuted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Open the podcast queue")

                Divider().overlay(p.lineSoft.opacity(0.6))
            }

            HStack(spacing: 8) {
                if queue.isEmpty {
                    libraryShortcutPill(title: "Up Next", count: 0, icon: "list.bullet", tab: 0)
                }
                libraryShortcutPill(title: "Saved", count: savedCount, icon: "bookmark.fill", tab: 1)
                libraryShortcutPill(title: "Downloads", count: downloadCount, icon: "arrow.down.circle.fill", tab: 2)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
        }
        .background(p.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(p.lineSoft.opacity(0.85), lineWidth: 1)
        )
    }

    private func libraryShortcutPill(title: String, count: Int, icon: String, tab: Int) -> some View {
        Button { openLibrary(tab: tab) } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.marigoldSoft)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.ink)
                    .lineLimit(1)
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(p.ledActive)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(p.key.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(p.lineSoft.opacity(0.75), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var library: some View {
        if let problem = store.downloadProblem {
            Text(problem)
                .font(.caption)
                .foregroundStyle(p.coral)
        }
        let episodes = store.subscriptions.flatMap { store.catalog[$0.feedKey] ?? [] }
        let unplayedCount = episodes.filter { !store.played("ext:" + $0.id) }.count
        let current = episodes.filter {
            let key = "ext:" + $0.id
            return store.position(for: key) > 0 && !store.played(key)
        }
        .sorted { store.lastListened($0) > store.lastListened($1) }

        if !store.subscriptions.isEmpty {
            HStack {
                Text("\(store.subscriptions.count) SHOW\(store.subscriptions.count == 1 ? "" : "S") · \(unplayedCount) UNPLAYED")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.inkMuted)
                Spacer()
            }
            .padding(.top, 2)
        }

        if !current.isEmpty {
            heading("Continue Listening")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(current) { episode in
                        PodcastPlay(episode: episode, style: .resume)
                            .containerRelativeFrame(.horizontal) { width, _ in min(350, width * 0.90) }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }

        if !store.subscriptions.isEmpty {
            myShows
        }

        if !store.subscriptions.isEmpty || !store.upcoming.isEmpty || !store.savedEpisodes.isEmpty || !store.offline.files.isEmpty {
            listeningQueue
        }

        if !store.subscriptions.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                heading("Latest Episodes")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(EpisodeFilter.allCases) { mode in
                            let active = episodeFilter == mode
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                withAnimation(.easeInOut(duration: 0.16)) { episodeFilter = mode }
                            } label: {
                                Text(mode.rawValue)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(active ? p.accentInk : p.inkMuted)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(active ? p.playKey : p.key, in: Capsule())
                                    .overlay(Capsule().strokeBorder(p.line.opacity(active ? 0 : 0.9), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if episodes.isEmpty {
                HStack {
                    Spacer()
                    ProgressView().tint(p.marigold)
                    Spacer()
                }
                .padding(.vertical, 24)
            } else {
                let latest = episodes
                    .filter { ep in
                        switch episodeFilter {
                        case .all: return true
                        case .unplayed: return !store.played("ext:" + ep.id)
                        case .downloaded: return store.localPodcast(ep.id) != nil
                        }
                    }
                    .sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }

                if latest.isEmpty {
                    Text(episodeFilter == .downloaded
                         ? "No downloaded episodes yet. Tap ••• on any episode to download for offline listening."
                         : "You’re all caught up on unplayed episodes.")
                        .font(.caption)
                        .foregroundStyle(p.inkMuted)
                        .padding(.vertical, 12)
                } else {
                    ForEach(latest.prefix(limit)) { episode in
                        PodcastPlay(episode: episode, style: .row)
                            .padding(.vertical, 4)
                        Divider()
                            .overlay(p.lineSoft.opacity(0.45))
                            .padding(.leading, 84)
                    }
                    if latest.count > limit {
                        Button {
                            limit += 20
                        } label: {
                            Text("Show More Episodes")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(p.marigoldSoft)
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .background(p.key, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(p.lineSoft.opacity(0.85), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                }
            }
        }

        if store.subscriptions.isEmpty {
            VStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(p.key)
                        .frame(width: 64, height: 64)
                        .overlay(Circle().strokeBorder(p.line, lineWidth: 1))
                    Image(systemName: "waveform")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(p.marigoldSoft)
                }
                Text("Find your first show")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(p.ink)
                Text("Search with Lemonwire above or explore charts and categories to follow shows.")
                    .font(.subheadline)
                    .foregroundStyle(p.inkMuted)
                    .multilineTextAlignment(.center)
                NavigationLink {
                    PodcastDiscovery(store: store, p: p)
                } label: {
                    Label("Explore Discover", systemImage: "safari")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(p.accentInk)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                        .background(p.playKey, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.vertical, 30)
            .background(p.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(p.lineSoft.opacity(0.85), lineWidth: 1)
            )
            .padding(.top, 12)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if term.isEmpty {
                    library
                } else if searching {
                    HStack {
                        Spacer()
                        ProgressView().tint(p.marigold)
                        Spacer()
                    }
                    .padding(.vertical, 32)
                } else if failed {
                    Text("The podcast directory is unavailable. Try again later.")
                        .font(.subheadline)
                        .foregroundStyle(p.inkMuted)
                        .padding(.vertical, 16)
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: term)
                } else {
                    heading("Shows")
                    shows(results, showBadges: false)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 108)
        }
        .foregroundStyle(p.ink)
        .background(BrushedChassisBackground(palette: p))
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find podcasts with Lemonwire")
        .sheet(isPresented: $showLibrary) { PodcastLibrarySheet(initialTab: selectedLibraryTab) }
        .task(id: term) {
            results = []
            failed = false
            guard !term.isEmpty else { searching = false; return }
            searching = true
            do {
                try await Task.sleep(for: .milliseconds(300))
                let found = try await store.searchDirectory(query: term)
                try Task.checkCancellation()
                results = found
            } catch {
                if Task.isCancelled { return }
                failed = true
            }
            searching = false
        }
        .refreshable {
            await store.synchronize()
            await store.refreshFollowing(force: true)
        }
    }
}

struct PodcastShowDetailView: View {
    let show: PodcastShow
    @ObservedObject var store: PodcastStore
    let p: RetroPalette
    @State private var query = ""
    @State private var season = 0
    @State private var unplayed = false
    private var oldest: Bool { store.preferences(show.feedKey).oldest }
    @State private var failed = false
    @State private var expanded = false


    private var episodes: [PodcastEpisode] { store.catalog[show.feedKey] ?? [] }
    private var seasons: [Int] { Set(episodes.compactMap { $0.season }).sorted() }
    private var visible: [PodcastEpisode] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return episodes.filter { item in
            (season == 0 || item.season == season)
                && (!unplayed || !store.played("ext:" + item.id))
                && (term.isEmpty || item.title.localizedCaseInsensitiveContains(term)
                    || item.summary.localizedCaseInsensitiveContains(term))
        }.sorted { a, b in
            guard let first = a.publishedAt else { return false }
            guard let second = b.publishedAt else { return true }
            return oldest ? first < second : first > second
        }
    }
    private var nextEpisode: PodcastEpisode? {
        let partial = episodes.filter { store.position(for: "ext:" + $0.id) > 0 }
        return partial.max { store.lastListened($0) < store.lastListened($1) }
            ?? episodes.max { ($0.publishedAt ?? .distantPast) < ($1.publishedAt ?? .distantPast) }
    }

    private var hero: some View {
        let followed = store.isSubscribed(show)
        return VStack(spacing: 12) {
            PodcastCover(url: show.artworkURL, side: 166).shadow(color: .black.opacity(0.24), radius: 12, y: 6)
            Text(show.title).font(.title2.bold()).multilineTextAlignment(.center)
            Text(show.author).foregroundStyle(p.marigoldSoft).font(.subheadline.bold())
            if let description = store.descriptions[show.feedKey], !description.isEmpty {
                Button { expanded.toggle() } label: {
                    Text(description).font(.subheadline).lineLimit(expanded ? nil : 3)
                        .foregroundStyle(p.inkMuted).multilineTextAlignment(.leading)
                }
            }
            HStack {
                if let nextEpisode { PodcastPlay(episode: nextEpisode, style: .prominent) }
                Button { store.toggleSubscribe(show) } label: {
                    Label(followed ? "Following" : "Follow", systemImage: followed ? "checkmark" : "plus")
                        .font(.subheadline.bold()).padding(.horizontal, 15).padding(.vertical, 12)
                        .background(p.key, in: Capsule())
                }.buttonStyle(.plain)
            }
        }
        .padding(18).frame(maxWidth: .infinity)
        .background {
            ZStack {
                p.card
                AsyncImage(url: show.artworkURL) { image in
                    image.resizable().scaledToFill().blur(radius: 48).opacity(0.16)
                } placeholder: { Color.clear }
            }
        }.clipShape(RoundedRectangle(cornerRadius: 22))
    }

    private var filters: some View {
        HStack {
            if !seasons.isEmpty {
                Menu(season == 0 ? "All seasons" : "Season \(season)") {
                    Button("All seasons") { season = 0 }
                    ForEach(seasons, id: \.self) { number in
                        Button("Season \(number)") { season = number }
                    }
                }
            }
            Spacer()
            Menu {
                Toggle("Unplayed only", isOn: $unplayed)
                Picker("Order", selection: Binding(get: { oldest }, set: { value in
                    store.setPreferences(show.feedKey, speed: store.preferences(show.feedKey).speed ?? 1, oldest: value)
                })) {
                    Text("Newest first").tag(false)
                    Text("Oldest first").tag(true)
                }
            } label: {
                Label(unplayed ? "Unplayed" : "All episodes", systemImage: "line.3.horizontal.decrease.circle")
            }
        }.font(.subheadline.bold()).foregroundStyle(p.marigoldSoft)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                hero
                if store.isSubscribed(show) { PodcastRules(store: store, show: show) }
                filters
                if failed && episodes.isEmpty {
                    Button("Couldn’t load episodes. Retry") { Task { await load(true) } }
                } else if store.catalog[show.feedKey] == nil {
                    ProgressView().frame(maxWidth: .infinity)
                } else if visible.isEmpty {
                    Text("No matching episodes").foregroundStyle(p.inkMuted)
                } else {
                    ForEach(visible) { episode in
                        PodcastPlay(episode: episode, style: .row)
                            .padding(.vertical, 4)
                        Divider()
                            .overlay(p.lineSoft.opacity(0.45))
                            .padding(.leading, 84)
                    }
                }
            }.padding(.horizontal, 16).padding(.bottom, 106)
        }
        .foregroundStyle(p.ink)
        .background(BrushedChassisBackground(palette: p))
        .navigationTitle(show.title).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { PodcastSpeedMenu(feed: show.feedKey) } }
        .searchable(text: $query, prompt: "Search episodes")
        .task {
            await load(false)
        }
        .refreshable { await load(true) }
    }

    private func load(_ force: Bool) async {
        failed = false
        do { _ = try await store.fetchEpisodes(for: show, force: force) }
        catch { failed = true }
    }
}

// MARK: - Cached Apple Books Metadata (HD Cover + Narrator + Synopsis)

private struct AudiobookMetadata: Codable, Equatable {
    let coverURL: String?
    let narrator: String?
    let descriptionText: String?
    let year: String?
}

private enum AudiobookMetadataService {
    private static func cacheKey(for bookId: String) -> String { "ab_meta_v1_\(bookId)" }

    static func cached(for bookId: String) -> AudiobookMetadata? {
        guard let data = UserDefaults.standard.data(forKey: cacheKey(for: bookId)),
              let decoded = try? JSONDecoder().decode(AudiobookMetadata.self, from: data) else { return nil }
        return decoded
    }

    static func fetchAndCache(book: Album) async -> AudiobookMetadata? {
        let query = "\(book.artist) \(book.name)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty,
              var comps = URLComponents(string: "https://itunes.apple.com/search") else { return nil }
        comps.queryItems = [
            URLQueryItem(name: "term", value: query),
            URLQueryItem(name: "media", value: "audiobook"),
            URLQueryItem(name: "entity", value: "audiobook"),
            URLQueryItem(name: "limit", value: "3"),
            URLQueryItem(name: "country", value: "US")
        ]
        guard let url = comps.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let first = results.first else { return nil }

        let art100 = first["artworkUrl100"] as? String
        let hdURL = art100?.replacingOccurrences(of: "100x100bb.jpg", with: "1200x1200bb.jpg")
        let rawDesc = (first["description"] as? String ?? "")
            .replacingOccurrences(of: "<br />", with: "\n")
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let narrator = extractNarrator(from: rawDesc)
        let year = (first["releaseDate"] as? String).map { String($0.prefix(4)) }

        let meta = AudiobookMetadata(
            coverURL: hdURL,
            narrator: narrator.isEmpty ? nil : narrator,
            descriptionText: rawDesc.isEmpty ? nil : rawDesc,
            year: year
        )
        if let encoded = try? JSONEncoder().encode(meta) {
            UserDefaults.standard.set(encoded, forKey: cacheKey(for: book.id))
        }
        return meta
    }

    private static func extractNarrator(from text: String) -> String {
        let pattern = "[Nn]arrated\\s+by\\s+([A-Z][A-Za-z .'\\-&]{2,55}?)(?:[.,;]|\\s+and\\s|\\s+\\(|$)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return "" }
        return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct AudiobookInfoSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) var dismiss
    let book: Album
    let metadata: AudiobookMetadata?
    let onPlay: () -> Void

    var body: some View {
        let p = appState.palette
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        AudiobookCoverArtView(book: book, cornerRadius: 12, requestSize: 600)
                            .frame(width: 112, height: 112)
                            .shadow(color: .black.opacity(0.32), radius: 8, x: 0, y: 4)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(book.name)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(p.ink)
                            Text(book.artist)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(p.marigoldSoft)
                            if let narrator = metadata?.narrator, !narrator.isEmpty {
                                Text("Narrated by \(narrator)")
                                    .font(.caption)
                                    .foregroundStyle(p.inkMuted)
                            }
                            if let year = metadata?.year ?? book.year.map(String.init), !year.isEmpty {
                                Text(year)
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(p.inkMuted)
                            }
                        }
                        Spacer()
                    }

                    Button {
                        onPlay()
                        dismiss()
                    } label: {
                        Label("Play / Resume", systemImage: "play.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(p.accentInk)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(p.playKey, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    if let desc = metadata?.descriptionText, !desc.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("ABOUT THIS BOOK")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(p.stripe1)
                            Text(desc)
                                .font(.subheadline)
                                .foregroundStyle(p.ink.opacity(0.9))
                                .lineSpacing(3)
                        }
                    } else {
                        Text("No synopsis cached yet. Pull to refresh the Audiobooks shelf while online.")
                            .font(.caption)
                            .foregroundStyle(p.inkMuted)
                    }
                }
                .padding(18)
            }
            .background(p.background)
            .navigationTitle("Book Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Independent High-Res Audiobook Cover Art (Navidrome HD + Apple Books 1200px fallback)

private enum AudiobookCoverCache {
    static let shared = NSCache<NSString, UIImage>()
}

private struct AudiobookCoverArtView: View {
    @EnvironmentObject var appState: AppState
    let book: Album
    var cornerRadius: CGFloat = 10
    var requestSize: Int = 600

    @State private var image: UIImage? = nil
    @State private var loadedKey: String? = nil

    private var key: String { "ab_hd_\(book.id)_\(requestSize)" }
    private var overrideURLKey: String { "ab_hd_cover_url_\(book.id)" }

    var body: some View {
        let p = appState.palette
        let cached = AudiobookCoverCache.shared.object(forKey: key as NSString)
        let display = (loadedKey == key ? image : nil) ?? cached

        Group {
            if let display {
                Image(uiImage: display)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(
                        colors: [p.key, p.card],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "book.closed.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(p.marigoldSoft.opacity(0.65))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(p.lineSoft.opacity(0.85), lineWidth: 0.75)
        )
        .task(id: key) {
            if AudiobookCoverCache.shared.object(forKey: key as NSString) != nil {
                return
            }
            // 1. Check persisted Apple Books HD cover URL if previously fetched
            if let savedURLStr = UserDefaults.standard.string(forKey: overrideURLKey),
               let savedURL = URL(string: savedURLStr),
               let loaded = await fetchUIImage(from: savedURL) {
                AudiobookCoverCache.shared.setObject(loaded, forKey: key as NSString)
                image = loaded
                loadedKey = key
                return
            }
            // 2. Try Navidrome cover art at full HD size
            var serverImage: UIImage? = nil
            if let coverId = book.coverArt, !coverId.isEmpty,
               let navURL = appState.client.coverArtURL(id: coverId, size: requestSize) {
                serverImage = await fetchUIImage(from: navURL)
            }
            if let serverImage, max(serverImage.size.width, serverImage.size.height) >= 400 {
                AudiobookCoverCache.shared.setObject(serverImage, forKey: key as NSString)
                image = serverImage
                loadedKey = key
                return
            }
            // 3. Fallback: independently fetch 1200x1200 artwork from Apple Books Search API
            if let hdURL = await fetchAppleBooksCoverURL(title: book.name, author: book.artist),
               let hdImage = await fetchUIImage(from: hdURL) {
                UserDefaults.standard.set(hdURL.absoluteString, forKey: overrideURLKey)
                AudiobookCoverCache.shared.setObject(hdImage, forKey: key as NSString)
                image = hdImage
                loadedKey = key
                return
            }
            // 4. Last resort: use whatever the server returned
            if let serverImage {
                AudiobookCoverCache.shared.setObject(serverImage, forKey: key as NSString)
                image = serverImage
                loadedKey = key
            }
        }
    }

    private func fetchUIImage(from url: URL) async -> UIImage? {
        guard let (data, resp) = try? await URLSession.shared.data(from: url),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let img = UIImage(data: data) else { return nil }
        return img
    }

    private func fetchAppleBooksCoverURL(title: String, author: String) async -> URL? {
        let query = "\(author) \(title)".trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty,
              var comps = URLComponents(string: "https://itunes.apple.com/search") else { return nil }
        comps.queryItems = [
            URLQueryItem(name: "term", value: query),
            URLQueryItem(name: "media", value: "audiobook"),
            URLQueryItem(name: "entity", value: "audiobook"),
            URLQueryItem(name: "limit", value: "3"),
            URLQueryItem(name: "country", value: "US")
        ]
        guard let url = comps.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let first = results.first,
              let art100 = first["artworkUrl100"] as? String else { return nil }
        let hd = art100.replacingOccurrences(of: "100x100bb.jpg", with: "1200x1200bb.jpg")
        return URL(string: hd)
    }
}

// MARK: - Audiobooks Library View (Streamed from Server via Navidrome — Zero Phone Storage)

struct AudiobooksLibraryView: View {
    @EnvironmentObject var appState: AppState
    @State private var books: [Album] = []
    @State private var isLoading = false
    @State private var playlistTarget: [Song]? = nil
    @State private var bookFirstTrackIDs: [String: String] = [:]
    @State private var bookSongsCache: [String: [Song]] = [:]
    @State private var bookMetadata: [String: AudiobookMetadata] = [:]
    @State private var infoTarget: Album? = nil
    @State private var filterMode: BookFilter = .all
    @State private var sortMode: BookSort = .recent
    @AppStorage("lemonwire_audiobooks_grid_v1") private var useGridLayout = true

    private enum BookFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case inProgress = "In Progress"
        case unfinished = "Unfinished"
        case finished = "Finished"
        var id: String { rawValue }
    }

    private enum BookSort: String, CaseIterable, Identifiable {
        case recent = "Recent"
        case title = "Title"
        case author = "Author"
        var id: String { rawValue }
    }

    private let speedChoices: [Float] = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
    private let gridColumns = [
        GridItem(.flexible(), spacing: 14, alignment: .top),
        GridItem(.flexible(), spacing: 14, alignment: .top)
    ]

    private func isBookDownloaded(_ book: Album) -> Bool {
        guard let songId = bookFirstTrackIDs[book.id] else { return false }
        return appState.offlineStore.isDownloaded(songId)
    }

    private func filteredAndSortedBooks() -> [Album] {
        let filtered = books.filter { book in
            let finished = appState.player.isBookFinished(book.id) || (savedProgress(for: book)?.fraction ?? 0) >= 0.99
            let started = (savedProgress(for: book)?.seconds ?? 0) > 5
            switch filterMode {
            case .all: return true
            case .inProgress: return started && !finished
            case .unfinished: return !finished
            case .finished: return finished
            }
        }
        switch sortMode {
        case .title:
            return filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .author:
            return filtered.sorted {
                if $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedSame {
                    return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                }
                return $0.artist.localizedCaseInsensitiveCompare($1.artist) == .orderedAscending
            }
        case .recent:
            return filtered.sorted {
                let a = savedProgress(for: $0)?.seconds ?? 0
                let b = savedProgress(for: $1)?.seconds ?? 0
                if a != b { return a > b }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }
    }

    private func savedProgress(for book: Album) -> (seconds: Double, fraction: Double, remaining: Double)? {
        guard book.duration > 0 else { return nil }
        if let current = appState.player.currentSong, current.albumId == book.id {
            let secs = appState.player.currentTime
            if secs > 5 {
                let frac = min(1.0, max(0.0, secs / Double(book.duration)))
                return (secs, frac, max(0, Double(book.duration) - secs))
            }
        }
        guard let songId = bookFirstTrackIDs[book.id] else { return nil }
        let secs = appState.podcastStore.position(for: songId)
        guard secs > 5 else { return nil }
        let frac = min(1.0, max(0.0, secs / Double(book.duration)))
        return (secs, frac, max(0, Double(book.duration) - secs))
    }

    private var continueListeningBook: (book: Album, progress: (seconds: Double, fraction: Double, remaining: Double))? {
        if let current = appState.player.currentSong,
           let matched = books.first(where: { $0.id == current.albumId }),
           let prog = savedProgress(for: matched),
           prog.fraction < 0.99 {
            return (matched, prog)
        }
        let inProgress = books.compactMap { b -> (Album, (seconds: Double, fraction: Double, remaining: Double))? in
            guard let p = savedProgress(for: b), p.fraction < 0.99 else { return nil }
            return (b, p)
        }
        return inProgress.sorted { $0.1.seconds > $1.1.seconds }.first
    }

    var body: some View {
        let p = appState.palette

        ZStack {
            BrushedChassisBackground(palette: p)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    // Header bar: count, speed picker, grid/list toggle
                    HStack(spacing: 10) {
                        Text("\(books.count) BOOK\(books.count == 1 ? "" : "S") · STREAMED")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(p.inkMuted)

                        Spacer()

                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            withAnimation(.easeInOut(duration: 0.2)) {
                                useGridLayout.toggle()
                            }
                        } label: {
                            Image(systemName: useGridLayout ? "list.bullet" : "square.grid.2x2")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(p.inkMuted)
                                .frame(width: 30, height: 28)
                                .background(p.key, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(useGridLayout ? "Switch to list view" : "Switch to grid view")

                        Menu {
                            ForEach(speedChoices, id: \.self) { rate in
                                Button {
                                    appState.player.spokenPlaybackRate = rate
                                } label: {
                                    if abs(appState.player.spokenPlaybackRate - rate) < 0.01 {
                                        Label(formatSpeed(rate), systemImage: "checkmark")
                                    } else {
                                        Text(formatSpeed(rate))
                                    }
                                }
                            }
                        } label: {
                            Text(formatSpeed(appState.player.spokenPlaybackRate))
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(p.stripe1)
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background(p.key, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                        }
                    }

                    // Continue Listening Hero Card
                    if let active = continueListeningBook {
                        continueListeningHero(book: active.book, progress: active.progress, palette: p)
                    }

                    // Shelf section with filter pills + sort menu
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(BookFilter.allCases) { mode in
                                let active = filterMode == mode
                                Button {
                                    UISelectionFeedbackGenerator().selectionChanged()
                                    withAnimation(.easeInOut(duration: 0.16)) { filterMode = mode }
                                } label: {
                                    Text(mode.rawValue)
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(active ? p.accentInk : p.inkMuted)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(active ? p.playKey : p.key, in: Capsule())
                                        .overlay(Capsule().strokeBorder(p.line.opacity(active ? 0 : 0.9), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer(minLength: 4)
                            Menu {
                                ForEach(BookSort.allCases) { mode in
                                    Button {
                                        sortMode = mode
                                    } label: {
                                        if sortMode == mode {
                                            Label(mode.rawValue, systemImage: "checkmark")
                                        } else {
                                            Text(mode.rawValue)
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.up.arrow.down")
                                        .font(.system(size: 10, weight: .bold))
                                    Text(sortMode.rawValue)
                                        .font(.system(size: 11, weight: .bold))
                                }
                                .foregroundStyle(p.stripe1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(p.key, in: Capsule())
                                .overlay(Capsule().strokeBorder(p.line, lineWidth: 1))
                            }
                        }
                    }

                    let displayed = filteredAndSortedBooks()
                    if isLoading && books.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView().tint(p.marigold)
                            Spacer()
                        }
                        .padding(.vertical, 32)
                    } else if displayed.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(books.isEmpty ? "No audiobooks on your server yet" : "No books match “\(filterMode.rawValue)”")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(p.ink)
                            Text(books.isEmpty
                                 ? "Add audiobook files (M4B / MP3) to your Navidrome server tagged with Genre “Audiobook”, “Audiobooks”, or “Books”. They will stream straight from your server with saved chapter positions, sleep timer, and speed control."
                                 : "Try switching the filter pill back to All.")
                                .font(.caption)
                                .foregroundStyle(p.inkMuted)
                        }
                        .padding(.vertical, 12)
                    } else if useGridLayout {
                        LazyVGrid(columns: gridColumns, spacing: 18) {
                            ForEach(displayed) { book in
                                NavigationLink {
                                    AlbumDetailView(album: book)
                                } label: {
                                    audiobookGridCard(book: book, palette: p)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    audiobookContextMenu(for: book)
                                }
                            }
                        }
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(displayed) { book in
                                NavigationLink {
                                    AlbumDetailView(album: book)
                                } label: {
                                    audiobookListRow(book: book, palette: p)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    audiobookContextMenu(for: book)
                                }
                                Divider()
                                    .overlay(p.lineSoft.opacity(0.45))
                                    .padding(.leading, 76)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 108)
            }
            .scrollContentBackground(.hidden)
            .background(Color.clear)
        }
        .navigationTitle("Audiobooks")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: Binding(get: { playlistTarget != nil }, set: { if !$0 { playlistTarget = nil } })) {
            if let s = playlistTarget { AddToPlaylistSheet(songs: s) }
        }
        .sheet(item: $infoTarget) { book in
            AudiobookInfoSheet(book: book, metadata: bookMetadata[book.id]) {
                Task { await resumeBook(book) }
            }
        }
    }

    @ViewBuilder
    private func continueListeningHero(
        book: Album,
        progress: (seconds: Double, fraction: Double, remaining: Double),
        palette p: RetroPalette
    ) -> some View {
        Button {
            Task { await resumeBook(book) }
        } label: {
            HStack(spacing: 14) {
                AudiobookCoverArtView(book: book, cornerRadius: 10, requestSize: 600)
                    .frame(width: 88, height: 88)
                    .shadow(color: .black.opacity(0.32), radius: 8, x: 0, y: 4)

                VStack(alignment: .leading, spacing: 5) {
                    Text("CONTINUE LISTENING")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .tracking(1.1)
                        .foregroundStyle(p.ledActive)

                    Text(book.name)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(p.ink)
                        .lineLimit(1)

                    Text(book.artist)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(p.marigoldSoft)
                        .lineLimit(1)

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(p.lineSoft.opacity(0.6))
                                .frame(height: 4)
                            Capsule()
                                .fill(p.marigold)
                                .frame(width: max(4, geo.size.width * CGFloat(progress.fraction)), height: 4)
                        }
                    }
                    .frame(height: 4)
                    .padding(.top, 2)

                    HStack {
                        Text("\(formatHours(Int(progress.remaining))) left")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(p.inkMuted)
                        Spacer()
                        Label(
                            (appState.player.currentSong?.albumId == book.id && appState.player.isPlaying) ? "Playing" : "Resume",
                            systemImage: (appState.player.currentSong?.albumId == book.id && appState.player.isPlaying) ? "waveform" : "play.fill"
                        )
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(p.accentInk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(p.playKey, in: Capsule())
                    }
                }
            }
            .padding(12)
            .background(p.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(p.line.opacity(0.85), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func audiobookGridCard(book: Album, palette p: RetroPalette) -> some View {
        let prog = savedProgress(for: book)
        let isFinished = appState.player.isBookFinished(book.id) || (prog?.fraction ?? 0) >= 0.99
        let isOffline = isBookDownloaded(book)
        let narrator = bookMetadata[book.id]?.narrator
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottom) {
                AudiobookCoverArtView(book: book, cornerRadius: 12, requestSize: 600)
                    .shadow(color: .black.opacity(0.28), radius: 8, x: 0, y: 4)
                    .overlay(alignment: .topTrailing) {
                        if isFinished {
                            Text("FINISHED")
                                .font(.system(size: 8, weight: .black, design: .monospaced))
                                .foregroundStyle(p.accentInk)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(p.playKey, in: Capsule())
                                .padding(7)
                        } else if isOffline {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(p.stripe2)
                                .background(Color.black.opacity(0.55), in: Circle())
                                .padding(7)
                        }
                    }

                if let prog, !isFinished {
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.black.opacity(0.55))
                            .frame(height: 4)
                        GeometryReader { geo in
                            Rectangle()
                                .fill(p.ledActive)
                                .frame(width: max(4, geo.size.width * CGFloat(prog.fraction)), height: 4)
                        }
                    }
                    .frame(height: 4)
                    .clipShape(Capsule())
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(book.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(p.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(book.artist)
                    .font(.caption)
                    .foregroundStyle(p.marigoldSoft)
                    .lineLimit(1)

                if let narrator, !narrator.isEmpty {
                    Text(narrator)
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(p.inkMuted.opacity(0.85))
                        .lineLimit(1)
                }

                HStack(spacing: 4) {
                    Text(formatHours(book.duration))
                    if let year = book.year, year > 0 {
                        Text("· \(String(year))")
                    }
                }
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(p.inkMuted)
            }
        }
    }

    @ViewBuilder
    private func audiobookListRow(book: Album, palette p: RetroPalette) -> some View {
        let prog = savedProgress(for: book)
        HStack(spacing: 12) {
            AudiobookCoverArtView(book: book, cornerRadius: 8, requestSize: 600)
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 3) {
                Text(book.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(p.ink)
                    .lineLimit(2)
                Text(book.artist)
                    .font(.caption)
                    .foregroundStyle(p.marigoldSoft)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text("\(book.songCount) FILE\(book.songCount == 1 ? "" : "S") · \(formatHours(book.duration))")
                    if let prog {
                        Text("· \(Int(round(prog.fraction * 100)))%")
                            .foregroundStyle(p.ledActive)
                    }
                }
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(p.inkMuted)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(p.inkMuted.opacity(0.6))
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func audiobookContextMenu(for book: Album) -> some View {
        let isFinished = appState.player.isBookFinished(book.id)
        let isOffline = isBookDownloaded(book)
        Button {
            Task { await resumeBook(book) }
        } label: {
            Label("Play / Resume", systemImage: "play.fill")
        }
        Button {
            infoTarget = book
        } label: {
            Label("Book Info & Synopsis", systemImage: "info.circle")
        }
        Button {
            Task { await toggleDownload(for: book) }
        } label: {
            Label(isOffline ? "Remove Offline Copy" : "Download for Offline", systemImage: isOffline ? "trash" : "arrow.down.circle")
        }
        Button {
            appState.player.setBookFinished(book.id, finished: !isFinished)
            appState.showToast(isFinished ? "Marked Unfinished" : "Marked Finished")
        } label: {
            Label(isFinished ? "Mark as Unfinished" : "Mark as Finished", systemImage: isFinished ? "arrow.uturn.backward" : "checkmark.circle")
        }
        Button {
            UserDefaults.standard.removeObject(forKey: "ab_hd_cover_url_\(book.id)")
            AudiobookCoverCache.shared.removeObject(forKey: "ab_hd_\(book.id)_600" as NSString)
            appState.showToast("Refreshing HD cover…")
            Task { await load() }
        } label: {
            Label("Refresh HD Cover", systemImage: "photo")
        }
        AlbumContextMenuItems(album: book) { s in playlistTarget = s }
    }

    private func toggleDownload(for book: Album) async {
        var songs = bookSongsCache[book.id] ?? []
        if songs.isEmpty, let (_, fetched) = try? await appState.client.fetchAlbumSongs(albumId: book.id) {
            songs = fetched
            bookSongsCache[book.id] = songs
            if let first = songs.first { bookFirstTrackIDs[book.id] = first.id }
        }
        guard !songs.isEmpty else { return }
        let allSaved = songs.allSatisfy { appState.offlineStore.isDownloaded($0.id) }
        if allSaved {
            for s in songs { appState.offlineStore.removeDownload(songId: s.id) }
            appState.showToast("Removed offline copy")
        } else {
            appState.showToast("Downloading \(book.name)…")
            var okCount = 0
            for s in songs {
                if await appState.offlineStore.download(song: s, using: appState.client) {
                    okCount += 1
                }
            }
            appState.showToast(okCount == songs.count ? "Saved offline" : "Downloaded \(okCount)/\(songs.count)")
        }
    }

    private func resumeBook(_ book: Album) async {
        if let cached = bookSongsCache[book.id], !cached.isEmpty {
            appState.player.play(songs: cached, startAt: 0)
            return
        }
        if let (_, fetched) = try? await appState.client.fetchAlbumSongs(albumId: book.id), !fetched.isEmpty {
            bookSongsCache[book.id] = fetched
            if let firstId = fetched.first?.id {
                bookFirstTrackIDs[book.id] = firstId
            }
            appState.player.play(songs: fetched, startAt: 0)
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        books = await appState.client.fetchLibraryAudiobooks()
        appState.homeBooks = books
        let remoteMarks = await appState.client.fetchRemoteBookmarks()
        // Resolve first track IDs, sync remote positions, and cache Apple Books metadata
        for book in books {
            if bookFirstTrackIDs[book.id] == nil,
               let (_, fetched) = try? await appState.client.fetchAlbumSongs(albumId: book.id),
               let first = fetched.first {
                bookSongsCache[book.id] = fetched
                bookFirstTrackIDs[book.id] = first.id
                if let remote = remoteMarks[first.id], remote.positionSeconds > 5 {
                    let local = appState.podcastStore.position(for: first.id)
                    if local < 5 || remote.positionSeconds > local + 10 {
                        appState.podcastStore.savePosition(remote.positionSeconds, for: first.id)
                    }
                }
            }
            if let cached = AudiobookMetadataService.cached(for: book.id) {
                bookMetadata[book.id] = cached
            } else if let fetched = await AudiobookMetadataService.fetchAndCache(book: book) {
                bookMetadata[book.id] = fetched
            }
        }
    }

    private func formatSpeed(_ rate: Float) -> String {
        rate == floor(rate) ? String(format: "%.0f×", rate) : String(format: "%.2g×", rate)
    }

    private func formatHours(_ secs: Int) -> String {
        let hrs = secs / 3600
        let mins = (secs % 3600) / 60
        return hrs > 0 ? "\(hrs)h \(mins)m" : "\(max(1, mins))m"
    }
}

// MARK: - Genius Mix Sheet (20-Track Similar Mix + Top Download Missing Button to Make Permanent)

struct GeniusMixSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) var dismiss
    let seedSong: Song

    @State private var libraryTracks: [Song] = []
    @State private var missingTracks: [ITunesSearchTrack] = []
    @State private var requestedIds: Set<Int> = []
    @State private var isLoading = true
    @State private var isDownloadingMissing = false

    private var remainingMissing: [ITunesSearchTrack] {
        missingTracks.filter { !requestedIds.contains($0.trackId) }
    }

    var body: some View {
        let p = appState.palette

        NavigationStack {
            ZStack {
                BrushedChassisBackground(palette: p)

                List {
                    // Mix summary and download controls
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            CoverArtView(coverArtId: seedSong.coverArt, size: 48, cornerRadius: 6)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("GENIUS MIX")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .tracking(1.2)
                                    .foregroundStyle(p.stripe1)
                                Text(seedSong.title)
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(p.ink)
                                    .lineLimit(1)
                                Text("\(libraryTracks.count) IN LIBRARY · \(missingTracks.count) TO DISCOVER")
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(p.inkMuted)
                            }
                            Spacer()
                        }

                        HStack(spacing: 10) {
                            Button {
                                if !libraryTracks.isEmpty {
                                    appState.player.play(songs: libraryTracks.shuffled(), startAt: 0)
                                    dismiss()
                                }
                            } label: {
                                Label("Shuffle Mix", systemImage: "shuffle")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(p.accentInk)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 38)
                            }
                            .buttonStyle(
                                MoldedKeycapButtonStyle(
                                    fill: p.playKey,
                                    border: p.line,
                                    cornerRadius: 8
                                )
                            )
                            .disabled(libraryTracks.isEmpty)

                            if !missingTracks.isEmpty {
                                Button {
                                    downloadMissingPermanently()
                                } label: {
                                    HStack(spacing: 6) {
                                        if isDownloadingMissing {
                                            ProgressView().scaleEffect(0.75).tint(p.ink)
                                        } else {
                                            Image(systemName: remainingMissing.isEmpty ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                                        }
                                        Text(remainingMissing.isEmpty ? "Saved All" : "Save \(remainingMissing.count)")
                                            .font(.caption.weight(.bold))
                                    }
                                    .foregroundStyle(remainingMissing.isEmpty ? p.stripe2 : p.ink)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 38)
                                }
                                .buttonStyle(
                                    MoldedKeycapButtonStyle(
                                        fill: p.key,
                                        border: p.line,
                                        cornerRadius: 8
                                    )
                                )
                                .disabled(isDownloadingMissing || remainingMissing.isEmpty)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 6, trailing: 16))

                    if isLoading {
                        HStack {
                            Spacer()
                            ProgressView("Building 20-song Genius Mix…")
                                .tint(p.marigold)
                                .foregroundStyle(p.inkMuted)
                            Spacer()
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                    } else {
                        Section {
                            ForEach(Array(libraryTracks.enumerated()), id: \.element.id) { idx, song in
                                Button {
                                    appState.player.play(songs: libraryTracks, startAt: idx)
                                } label: {
                                    HStack(spacing: 12) {
                                        CoverArtView(coverArtId: song.coverArt, size: 48, cornerRadius: 6)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(song.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(p.ink)
                                                .lineLimit(1)
                                            Text(song.artist)
                                                .font(.caption)
                                                .foregroundStyle(p.inkMuted)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Text(song.formattedDuration)
                                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                            .foregroundStyle(p.inkMuted)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(Color.clear)
                                .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                            }
                        } header: {
                            Text("IN YOUR LIBRARY (\(libraryTracks.count))")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(p.stripe1)
                        }

                        if !missingTracks.isEmpty {
                            Section {
                                ForEach(missingTracks) { track in
                                    let isSampling = appState.player.samplingTrackId == track.trackId
                                    let isSaved = requestedIds.contains(track.trackId)
                                    HStack(spacing: 10) {
                                        Button {
                                            appState.player.toggleSample(track: track)
                                        } label: {
                                            ZStack {
                                                AsyncImage(url: track.artworkHighResURL) { phase in
                                                    switch phase {
                                                    case .success(let img): img.resizable().scaledToFill()
                                                    default: p.key.overlay(Image(systemName: "music.note").foregroundStyle(p.inkMuted))
                                                    }
                                                }
                                                .frame(width: 42, height: 42)
                                                if isSampling {
                                                    SampleWaveRingOverlay(
                                                        progress: appState.player.sampleProgress,
                                                        isLoading: appState.player.isSampleLoading,
                                                        palette: p
                                                    )
                                                }
                                            }
                                            .frame(width: 42, height: 42)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        }
                                        .buttonStyle(.plain)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(track.trackName)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(isSampling ? p.stripe1 : p.ink)
                                                .lineLimit(1)
                                            Text(track.artistName)
                                                .font(.caption)
                                                .foregroundStyle(p.inkMuted)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 4)

                                        Button {
                                            Task {
                                                let ok = await appState.requestLemonWireDownload(
                                                    title: track.trackName,
                                                    artist: track.artistName,
                                                    album: track.collectionName ?? track.artistName,
                                                    artworkUrl: track.artworkUrl100
                                                )
                                                if ok { requestedIds.insert(track.trackId) }
                                            }
                                        } label: {
                                            Image(systemName: isSaved ? "checkmark.circle.fill" : "arrow.down.circle")
                                                .font(.title3)
                                                .foregroundStyle(isSaved ? p.stripe2 : p.marigoldSoft)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(isSaved)
                                    }
                                    .listRowBackground(Color.clear)
                                    .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                                }
                            } header: {
                                Text("NOT IN LIBRARY — TAP SAVE TO KEEP PERMANENTLY")
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(p.marigoldSoft)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                .scrollContentBackground(.hidden)
                .background(Color.clear)
            }
            .navigationTitle("Genius Mix")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !remainingMissing.isEmpty {
                        Button {
                            downloadMissingPermanently()
                        } label: {
                            Image(systemName: "arrow.down.circle.fill")
                                .foregroundStyle(p.stripe2)
                        }
                        .disabled(isDownloadingMissing)
                        .accessibilityLabel("Download missing Genius Mix tracks permanently")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(p.stripe1)
                        .fontWeight(.bold)
                }
            }
        }
        .onDisappear { appState.player.stopSample() }
        .task { await buildMix() }
    }

    private func buildMix() async {
        isLoading = true
        defer { isLoading = false }

        var inLib: [Song] = [seedSong]
        var seenSongIds: Set<String> = [seedSong.id]

        // 1. Ask Navidrome for similar songs (20)
        if let similar = try? await appState.client.fetchSimilarSongs(songId: seedSong.id, count: 20) {
            for s in similar where !appState.hiddenDeletedSongIds.contains(s.id) && seenSongIds.insert(s.id).inserted {
                inLib.append(s)
            }
        }

        // 2. Supplement from library (same genre or same artist) up to 14 owned tracks
        if inLib.count < 14, let all = try? await appState.client.fetchAllLibrarySongs(limit: 5000) {
            let seedGenre = seedSong.genre?.lowercased()
            let extra = all.filter { s in
                guard !appState.hiddenDeletedSongIds.contains(s.id), !seenSongIds.contains(s.id) else { return false }
                if s.artist.caseInsensitiveCompare(seedSong.artist) == .orderedSame { return true }
                if let g = seedGenre, !g.isEmpty, s.genre?.lowercased() == g { return true }
                return false
            }.shuffled()
            for s in extra.prefix(14 - inLib.count) {
                seenSongIds.insert(s.id)
                inLib.append(s)
            }
        }

        libraryTracks = inLib
        // Immediately shuffle & play available library songs in the Genius Mix
        if !inLib.isEmpty {
            let shuffled = [seedSong] + inLib.dropFirst().shuffled()
            appState.player.play(songs: shuffled, startAt: 0)
        }

        // 3. Flesh out remaining slots up to 20 with discoverable tracks from iTunes NOT in library
        let needed = max(0, 20 - inLib.count)
        guard needed > 0 else { return }
        let ownedKeys = Set(inLib.map { TrackMatcher.normalizedKey(title: $0.title, artist: $0.artist) })
        let query = CollectionTrack.primaryArtist(seedSong.artist)
        if let results = try? await appState.lemonWire.searchCatalog(query: query) {
            var picks: [ITunesSearchTrack] = []
            var seenTrackIds: Set<Int> = []
            for item in results {
                guard seenTrackIds.insert(item.trackId).inserted else { continue }
                let k = TrackMatcher.normalizedKey(title: item.trackName, artist: item.artistName)
                if ownedKeys.contains(k) { continue }
                picks.append(item)
                if picks.count >= needed { break }
            }
            missingTracks = picks
        }
    }

    private func downloadMissingPermanently() {
        let targets = remainingMissing
        guard !targets.isEmpty else { return }
        isDownloadingMissing = true
        Task {
            defer { isDownloadingMissing = false }
            var okCount = 0
            for t in targets {
                let ok = await appState.requestLemonWireDownload(
                    title: t.trackName,
                    artist: t.artistName,
                    album: t.collectionName ?? t.artistName,
                    artworkUrl: t.artworkUrl100
                )
                if ok {
                    requestedIds.insert(t.trackId)
                    okCount += 1
                }
            }
            appState.showToast(okCount > 0 ? "Queued \(okCount) tracks to keep permanently" : "Could not queue tracks — check LemonWire")
        }
    }
}

// MARK: - Listening Stats Sheet (Tucked inside top-left LemonWire Menu)

struct ListeningStatsSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) var dismiss
    @State private var frequentAlbums: [Album] = []
    @State private var isLoading = true

    var body: some View {
        let p = appState.palette

        NavigationStack {
            ZStack {
                BrushedChassisBackground(palette: p)

                List {
                    Section {
                        HStack {
                            statBlock(value: "\(appState.offlineStore.downloadedSongs.count)", label: "OFFLINE TRACKS", palette: p)
                            Divider().overlay(p.line)
                            statBlock(value: appState.offlineStore.formattedDownloadedSize, label: "CACHED SIZE", palette: p)
                            Divider().overlay(p.line)
                            statBlock(value: "\(appState.playlists.count)", label: "PLAYLISTS", palette: p)
                        }
                        .padding(.vertical, 6)
                        .listRowBackground(Color.clear)
                        .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                    } header: {
                        Text("TAPE COUNTER")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(p.stripe1)
                    }

                    Section {
                        if isLoading && frequentAlbums.isEmpty {
                            HStack {
                                Spacer()
                                ProgressView().tint(p.marigold)
                                Spacer()
                            }
                            .listRowBackground(Color.clear)
                            .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                        } else if frequentAlbums.isEmpty {
                            Text("Play more tracks to populate your most-played albums.")
                                .font(.caption)
                                .foregroundStyle(p.inkMuted)
                                .listRowBackground(Color.clear)
                                .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                        } else {
                            ForEach(Array(frequentAlbums.enumerated()), id: \.element.id) { idx, album in
                                HStack(spacing: 12) {
                                    Text(String(format: "%02d", idx + 1))
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(p.stripe1)
                                        .frame(width: 24)
                                    CoverArtView(coverArtId: album.coverArt, size: 48, cornerRadius: 6)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(album.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(p.ink)
                                            .lineLimit(1)
                                        Text(album.artist)
                                            .font(.caption)
                                            .foregroundStyle(p.inkMuted)
                                            .lineLimit(1)
                                    }
                                }
                                .listRowBackground(Color.clear)
                                .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                            }
                        }
                    } header: {
                        Text("MOST PLAYED ALBUMS")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(p.stripe1)
                    }
                }
                .listStyle(.plain)
                .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                .scrollContentBackground(.hidden)
                .background(Color.clear)
            }
            .navigationTitle("Listening Stats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(p.stripe1)
                        .fontWeight(.bold)
                }
            }
        }
        .task {
            isLoading = true
            frequentAlbums = (try? await appState.client.fetchAlbumList(type: "frequent", size: 15)) ?? []
            isLoading = false
        }
    }

    private func statBlock(value: String, label: String, palette p: RetroPalette) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .monospaced))
                .foregroundStyle(p.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label)
                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                .foregroundStyle(p.inkMuted)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct PodcastSyncSettings: View {
    @ObservedObject var store: PodcastStore
    @Environment(\.dismiss) private var dismiss
    @State private var host = ""
    @State private var key = ""
    @State private var errorText = ""
    @State private var connecting = false

    var body: some View {
        NavigationStack {
            Form {
                Section("OrangeWire") {
                    Text(store.syncStatus)
                    TextField("Laptop Tailscale IPv4 address", text: $host)
                        .keyboardType(.decimalPad)
                    SecureField("Podcast sync key", text: $key)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Connect") {
                        configure(PodcastPairing(host: host, secret: key))
                    }.disabled(connecting || host.isEmpty || key.isEmpty)
                    if store.pairing != nil {
                        Button("Disconnect", role: .destructive) { configure(nil) }.disabled(connecting)
                    }
                    if !errorText.isEmpty { Text(errorText).foregroundStyle(.red) }
                }
                Text("Sync follows, listening progress and played episodes while OrangeWire is open. Offline changes are kept for the next connection.")
            }
            .navigationTitle("Podcast Sync")
            .toolbar { Button("Done") { dismiss() } }
            .onAppear { host = store.pairing?.host ?? "" }
        }
    }

    private func configure(_ pairing: PodcastPairing?) {
        connecting = true
        errorText = ""
        Task {
            defer { connecting = false }
            do {
                try await store.configure(pairing)
                key = ""
            } catch {
                errorText = "Check the Tailscale address, sync key and desktop connection."
            }
        }
    }
}
