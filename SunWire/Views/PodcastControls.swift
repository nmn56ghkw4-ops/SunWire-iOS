import SwiftUI

struct PodcastActions: View {
    @EnvironmentObject private var app: AppState
    let episode: PodcastEpisode
    var body: some View {
        let store = app.podcastStore
        let saved = store.saved(episode)
        Button { store.bookmark(episode) } label: {
            Label(saved ? "Remove from Saved" : "Save Episode", systemImage: saved ? "bookmark.slash" : "bookmark")
        }
        PodcastDownloadAction(episode: episode)
        if app.player.currentPodcast?.id != episode.id {
            Button { store.enqueue(episode, first: true) } label: { Label("Play Next", systemImage: "text.insert") }
            Button { store.enqueue(episode, first: false) } label: { Label("Play Last", systemImage: "text.append") }
        }
        if store.upcoming.contains(where: { $0.id == episode.id }) {
            Button("Remove from Queue") { store.replaceQueue(store.upcoming.filter { $0.id != episode.id }) }
        }
    }
}

struct PodcastLibrarySheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Int

    init(initialTab: Int = 0) {
        _tab = State(initialValue: initialTab)
    }

    private func formattedDuration(_ seconds: Int) -> String? {
        guard seconds > 0 else { return nil }
        let minutes = max(1, Int(ceil(Double(seconds) / 60)))
        return minutes >= 60 ? "\(minutes / 60) hr \(minutes % 60) min" : "\(minutes) min"
    }

    var body: some View {
        let p = app.palette
        let store = app.podcastStore
        let files = store.offline.files.values.sorted { $0.title < $1.title }
        let items = tab == 2 ? files : (tab == 1 ? store.savedEpisodes : store.upcoming)
        let titles = ["Up Next", "Saved", "Downloads"]
        let emptyCopy = [
            "Your Up Next queue is empty. Tap ••• on any episode to play it next or last.",
            "No saved episodes yet. Bookmark episodes to come back to them anytime.",
            "No downloaded episodes yet. Download episodes to listen offline."
        ]

        NavigationStack {
            ZStack {
                BrushedChassisBackground(palette: p)

                VStack(spacing: 0) {
                    Picker("Library", selection: $tab) {
                        Text("Up Next (\(store.upcoming.count))").tag(0)
                        Text("Saved (\(store.savedEpisodes.count))").tag(1)
                        Text("Downloads (\(files.count))").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)

                    if let problem = store.downloadProblem {
                        Text(problem)
                            .font(.caption)
                            .foregroundStyle(p.coral)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 6)
                    }

                    if items.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: ["list.bullet", "bookmark", "arrow.down.circle"][tab])
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(p.marigoldSoft)
                            Text(titles[tab])
                                .font(.headline.weight(.bold))
                                .foregroundStyle(p.ink)
                            Text(emptyCopy[tab])
                                .font(.subheadline)
                                .foregroundStyle(p.inkMuted)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 32)
                    } else {
                        List {
                            ForEach(items) { episode in
                                Button {
                                    app.player.playPodcast(episode)
                                    dismiss()
                                } label: {
                                    HStack(spacing: 12) {
                                        PodcastCover(
                                            url: episode.artworkUrl.flatMap { URL(string: $0) },
                                            side: 52,
                                            cornerRadius: 9
                                        )
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(episode.showTitle)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(p.marigoldSoft)
                                                .lineLimit(1)
                                            Text(episode.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(p.ink)
                                                .lineLimit(2)
                                            if let dur = formattedDuration(episode.durationSeconds) {
                                                Text(dur)
                                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                                    .foregroundStyle(p.inkMuted)
                                            }
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.vertical, 2)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(p.card)
                                .listRowSeparatorTint(p.lineSoft.opacity(0.6))
                                .contextMenu { PodcastActions(episode: episode) }
                            }
                            .onDelete { offsets in
                                if tab == 2 {
                                    for index in offsets where items.indices.contains(index) { store.removeEpisode(items[index]) }
                                } else if tab == 1 {
                                    for index in offsets where items.indices.contains(index) { store.bookmark(items[index]) }
                                } else {
                                    var rows = items
                                    rows.remove(atOffsets: offsets)
                                    store.replaceQueue(rows)
                                }
                            }
                            .onMove { from, to in
                                guard tab == 0 else { return }
                                var rows = items
                                rows.move(fromOffsets: from, toOffset: to)
                                store.replaceQueue(rows)
                            }
                            .moveDisabled(tab != 0)
                        }
                        .listStyle(.insetGrouped)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .navigationTitle(titles[tab])
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { if tab == 0 && !items.isEmpty { EditButton().foregroundStyle(p.marigoldSoft) } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(p.marigoldSoft)
                }
            }
        }
    }
}

struct PodcastNotes: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss
    let episode: PodcastEpisode
    @State private var lines: [TranscriptLine] = []
    @State private var loaded = false
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                Section(episode.title) { Text(episode.summary).textSelection(.enabled) }
                Section("Transcript") {
                    if episode.transcriptURL?.isEmpty != false { Text("No transcript provided by this show.") }
                    else if !loaded { ProgressView() }
                    else if lines.isEmpty { Text("Transcript unavailable.") }
                    ForEach(lines.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) }) { line in
                        if let seconds = line.start, seconds.isFinite, seconds >= 0, seconds < 10000000 {
                            Button {
                                guard app.player.currentPodcast?.id == episode.id else { return }
                                app.player.seek(to: seconds)
                                app.player.persistSpokenPositionIfNeeded()
                                dismiss()
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(String(format: "%d:%02d", Int(seconds)/60, Int(seconds)%60)).font(.caption.monospacedDigit())
                                    Text(line.text).foregroundStyle(.primary)
                                }
                            }
                        } else { Text(line.text).textSelection(.enabled) }
                    }
                }
            }
            .searchable(text: $query, prompt: "Find in transcript")
            .navigationTitle("Episode Notes")
            .toolbar { Button("Done") { dismiss() } }
            .task(id: episode.id) {
                lines = []
                loaded = false
                if let url = episode.transcriptURL, !url.isEmpty {
                    lines = (try? await PodcastExtras.transcript(url)) ?? []
                }
                loaded = true
            }
        }
    }
}

struct PodcastDownloadAction: View {
    @EnvironmentObject private var app: AppState
    let episode: PodcastEpisode
    var body: some View {
        let store = app.podcastStore
        if store.localPodcast(episode.id) != nil {
            Button("Remove Download", role: .destructive) { store.removeEpisode(episode) }
        } else if store.downloading.contains(episode.id) {
            Text("Downloading…")
        } else {
            Button {
                Task {
                    await store.downloadEpisode(episode)
                    app.showToast(store.localPodcast(episode.id) == nil ? "Download failed" : "Available offline")
                }
            } label: { Label("Download", systemImage: "arrow.down.circle") }
        }
    }
}

struct PodcastRules: View {
    @ObservedObject var store: PodcastStore
    let show: PodcastShow
    var body: some View {
        let count = store.offline.limits[show.feedKey] ?? 0
        let enabled = store.offline.alerts.contains(show.feedKey)
        Menu {
            Picker("Keep the latest unplayed episodes on Wi-Fi", selection: Binding(
                get: { count }, set: { store.setAuto($0, show: show) })) {
                Text("Off").tag(0)
                ForEach([1,3,5], id: \.self) { n in Text("Latest \(n)").tag(n) }
            }
            Button(enabled ? "Turn Off Notifications" : "Notify Me of New Episodes") {
                Task { await store.setAlerts(!enabled, show: show) }
            }
        } label: {
            Label(count == 0 ? "Downloads & Alerts" : "Auto-download · Latest \(count)",
                  systemImage: enabled ? "bell.fill" : "arrow.down.circle").font(.subheadline.bold())
        }
    }
}

struct PodcastDiscovery: View {
    @ObservedObject var store: PodcastStore
    let p: RetroPalette
    @State private var category = "Top Shows"
    @State private var rows: [PodcastShow] = []
    @State private var loading = false

    private let categories = [
        "Top Shows", "Science", "Comedy", "History", "True Crime", "News", "Technology", "Arts", "Sports"
    ]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(categories, id: \.self) { item in
                            let active = category == item
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                withAnimation(.easeInOut(duration: 0.16)) { category = item }
                            } label: {
                                Text(item)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(active ? p.accentInk : p.inkMuted)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 7)
                                    .background(active ? p.playKey : p.key, in: Capsule())
                                    .overlay(Capsule().strokeBorder(p.line.opacity(active ? 0 : 0.9), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollClipDisabled()

                HStack {
                    Text(category.uppercased())
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .tracking(0.9)
                        .foregroundStyle(p.inkMuted)
                    Spacer()
                    if !loading && !rows.isEmpty {
                        Text("\(rows.count) SHOWS")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(p.inkMuted)
                    }
                }
                .padding(.top, 2)

                if loading {
                    HStack {
                        Spacer()
                        ProgressView().tint(p.marigold)
                        Spacer()
                    }
                    .padding(.vertical, 36)
                } else if rows.isEmpty {
                    Text("No shows available right now. Try another category.")
                        .font(.subheadline)
                        .foregroundStyle(p.inkMuted)
                        .padding(.vertical, 20)
                } else {
                    ForEach(rows) { show in
                        let followed = store.isSubscribed(show)
                        HStack(spacing: 12) {
                            NavigationLink {
                                PodcastShowDetailView(show: show, store: store, p: p)
                            } label: {
                                HStack(spacing: 12) {
                                    PodcastCover(
                                        url: show.artworkURL,
                                        side: 66,
                                        cornerRadius: 10,
                                        showShadow: true
                                    )
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(show.title)
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(p.ink)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        if !show.author.isEmpty {
                                            Text(show.author)
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(p.marigoldSoft)
                                                .lineLimit(1)
                                        }
                                        if let genre = show.genre, !genre.isEmpty {
                                            Text(genre)
                                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                                .foregroundStyle(p.inkMuted)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                store.toggleSubscribe(show)
                            } label: {
                                Label(followed ? "Following" : "Follow", systemImage: followed ? "checkmark" : "plus")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(followed ? p.ink : p.accentInk)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(followed ? p.key : p.playKey, in: Capsule())
                                    .overlay(
                                        Capsule().strokeBorder(p.line.opacity(followed ? 0.9 : 0), lineWidth: 1)
                                    )
                                    .fixedSize()
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(11)
                        .background(p.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(p.lineSoft.opacity(0.8), lineWidth: 0.75)
                        )
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 108)
        }
        .foregroundStyle(p.ink)
        .background(BrushedChassisBackground(palette: p))
        .navigationTitle("Discover Podcasts")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: category) {
            loading = true
            rows = []
            do {
                let found: [PodcastShow]
                if category == "Top Shows" { found = try await store.charts() }
                else { found = try await store.searchDirectory(query: category) }
                if !Task.isCancelled { rows = found }
            } catch { }
            if !Task.isCancelled { loading = false }
        }
    }
}
