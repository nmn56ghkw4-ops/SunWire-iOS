import SwiftUI

struct CollectionBrowser: View {
    @EnvironmentObject private var app: AppState
    let kind: String
    let query: String
    @State private var results: [MusicCollection] = []
    @State private var opened: MusicCollection?
    @State private var loading = false
    @State private var failure: String?
    @State private var retries = 0
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let p = app.palette
        LazyVStack(spacing: 10) {
            if term.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: kind == "albums" ? "square.stack.fill" : "music.note.list")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(p.marigold)
                    Text("Search YouTube Music \(kind) by artist, show or movie")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(p.inkMuted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            } else if loading {
                HStack {
                    Spacer()
                    ProgressView().tint(p.marigold)
                    Spacer()
                }
                .padding(.vertical, 28)
            } else if let failure {
                VStack(spacing: 10) {
                    Text(failure)
                        .font(.subheadline)
                        .foregroundStyle(p.inkMuted)
                        .multilineTextAlignment(.center)
                    Button {
                        retries += 1
                    } label: {
                        Text("Try again")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(p.green, in: Capsule())
                            .foregroundStyle(Color(hex: 0xF2E7D3))
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else if results.isEmpty {
                Text("No \(kind) found. Try a different title.")
                    .font(.subheadline)
                    .foregroundStyle(p.inkMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 28)
            } else {
                ForEach(results) { item in
                    Button { opened = item } label: {
                        HStack(spacing: 12) {
                            AsyncImage(url: URL(string: item.art)) { phase in
                                switch phase {
                                case .success(let image):
                                    image.resizable().scaledToFill()
                                default:
                                    LinearGradient(
                                        colors: [p.crimson, p.marigold],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                    .overlay(
                                        Image(systemName: kind == "albums" ? "square.stack" : "music.note.list")
                                            .foregroundStyle(Color(hex: 0xF2E7D3))
                                    )
                                }
                            }
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(p.ink)
                                    .lineLimit(1)
                                Text(item.subtitle.isEmpty ? "YouTube Music" : item.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(p.inkMuted)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(p.inkMuted)
                        }
                        .padding(10)
                        .background(p.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .strokeBorder(p.line, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .task(id: "\(kind):\(retries):\(term)") {
            results = []
            failure = nil
            loading = !term.isEmpty
            guard !term.isEmpty else { return }
            do {
                try await Task.sleep(for: .milliseconds(380))
                let rows: [MusicCollection] = try await app.lemonWire.catalog([
                    "action": "search", "kind": kind, "query": term
                ])
                try Task.checkCancellation()
                results = rows
            } catch {
                guard !Task.isCancelled else { return }
                failure = error.localizedDescription
            }
            loading = false
        }
        .sheet(item: $opened) { item in
            CollectionSheet(item: item, kind: kind)
        }
    }
}

private struct CollectionSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss
    let item: MusicCollection
    let kind: String
    @State private var contents: CollectionContents?
    @State private var selected: Set<Int> = []
    @State private var owned: Set<Int> = []
    @State private var queued: Set<Int> = []
    @State private var sending = false
    @State private var statusBanner: String?
    @State private var statusIsError = false
    @State private var previewTask: Task<Void, Never>?
    @State private var playingTrackId: Int?
    @State private var resolvingTrackId: Int?
    @State private var resolvedSamples: [Int: ITunesSearchTrack] = [:]
    @State private var retries = 0

    private var available: Set<Int> {
        Set(contents?.tracks.map(\.id) ?? []).subtracting(owned).subtracting(queued)
    }

    var body: some View {
        let p = app.palette
        NavigationStack {
            VStack(spacing: 0) {
                RetroStripeBar(palette: p)

                if let contents {
                    ScrollView {
                        VStack(spacing: 14) {
                            // Hero header matching DiscoverPlaylistDetailView
                            VStack(spacing: 10) {
                                AsyncImage(url: URL(string: item.art)) { phase in
                                    switch phase {
                                    case .success(let image):
                                        image.resizable().scaledToFill()
                                    default:
                                        LinearGradient(
                                            colors: [p.crimson, p.marigold],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                        .overlay(
                                            Image(systemName: kind == "albums" ? "square.stack" : "music.note.list")
                                                .font(.largeTitle)
                                                .foregroundStyle(Color(hex: 0xF2E7D3))
                                        )
                                    }
                                }
                                .frame(width: 152, height: 152)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .shadow(color: .black.opacity(0.32), radius: 14, y: 8)
                                .padding(.top, 10)

                                VStack(spacing: 3) {
                                    Text(item.title)
                                        .font(.title3.weight(.heavy))
                                        .foregroundStyle(p.ink)
                                        .multilineTextAlignment(.center)
                                        .lineLimit(2)
                                    if !item.subtitle.isEmpty {
                                        Text(item.subtitle)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(p.inkMuted)
                                            .lineLimit(1)
                                    }
                                    Text("Tap cover or Sample to preview 30s")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(p.marigoldSoft)
                                }
                                .padding(.horizontal, 18)
                            }

                            // Track count + Select All bar
                            HStack {
                                Text("\(contents.tracks.count) tracks • \(owned.count) in library")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(p.inkMuted)
                                Spacer()
                                if !available.isEmpty {
                                    Button(selected == available ? "Clear" : "Select All") {
                                        selected = selected == available ? [] : available
                                    }
                                    .font(.caption.weight(.heavy))
                                    .foregroundStyle(p.marigold)
                                    .disabled(sending)
                                }
                            }
                            .padding(.horizontal, 18)

                            if let statusBanner {
                                Text(statusBanner)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(statusIsError ? p.coral : p.green)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(p.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder((statusIsError ? p.coral : p.green).opacity(0.45), lineWidth: 1)
                                    )
                                    .padding(.horizontal, 16)
                            }

                            // Uniform grouped track card matching DiscoverPlaylistDetailView & SearchResultsView
                            VStack(spacing: 0) {
                                ForEach(Array(contents.tracks.enumerated()), id: \.element.id) { idx, track in
                                    row(track, palette: p)
                                    if idx < contents.tracks.count - 1 {
                                        Divider().overlay(p.line).padding(.leading, 72)
                                    }
                                }
                            }
                            .background(p.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(p.line, lineWidth: 1)
                            )
                            .padding(.horizontal, 16)
                        }
                        .padding(.bottom, 24)
                    }

                    if !available.isEmpty {
                        VStack(spacing: 0) {
                            Divider().overlay(p.line)
                            Button {
                                let picks = selected
                                sending = true
                                Task { await submit(contents, picks) }
                            } label: {
                                HStack(spacing: 8) {
                                    if sending {
                                        ProgressView().tint(Color(hex: 0xF2E7D3))
                                    } else {
                                        Image(systemName: "arrow.down.circle.fill")
                                    }
                                    Text(selected.isEmpty ? "Select Tracks to Add" : "Add \(selected.count) to Library")
                                        .font(.subheadline.weight(.bold))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(p.green, in: Capsule())
                                .foregroundStyle(Color(hex: 0xF2E7D3))
                            }
                            .disabled(sending || selected.isEmpty)
                            .opacity(selected.isEmpty ? 0.5 : 1)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        }
                        .background(p.backgroundDeep)
                    }
                } else if let statusBanner {
                    Spacer()
                    VStack(spacing: 12) {
                        Text(statusBanner)
                            .font(.subheadline)
                            .foregroundStyle(p.inkMuted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Button {
                            retries += 1
                        } label: {
                            Text("Try Again")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .background(p.green, in: Capsule())
                                .foregroundStyle(Color(hex: 0xF2E7D3))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                } else {
                    Spacer()
                    ProgressView("Checking your library…")
                        .tint(p.marigold)
                        .foregroundStyle(p.inkMuted)
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(p.background.ignoresSafeArea())
            .navigationTitle(kind == "albums" ? "Album" : "Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .disabled(sending)
                        .foregroundStyle(p.marigold)
                        .fontWeight(.bold)
                }
            }
        }
        .interactiveDismissDisabled(sending)
        .task(id: retries) { await load() }
        .onDisappear {
            previewTask?.cancel()
            if playingTrackId != nil { app.player.stopSample() }
        }
    }

    private func row(_ track: CollectionTrack, palette p: RetroPalette) -> some View {
        let have = owned.contains(track.id)
        let pending = queued.contains(track.id)
        let isResolving = resolvingTrackId == track.id
        let isPlayingSample = playingTrackId == track.id && app.player.samplingTrackId != nil
        let isSampling = isResolving || isPlayingSample
        let isSelected = selected.contains(track.id)
        let artURL = resolvedSamples[track.id]?.artworkHighResURL ?? URL(string: item.art)

        return HStack(spacing: 10) {
            // Artwork sample button with LemonWire's circular wave animation
            Button {
                preview(track)
            } label: {
                ZStack {
                    AsyncImage(url: artURL) { phase in
                        switch phase {
                        case .success(let img):
                            img.resizable().scaledToFill()
                        default:
                            p.crimson.overlay(
                                Image(systemName: "music.note")
                                    .foregroundStyle(Color(hex: 0xF2E7D3))
                            )
                        }
                    }
                    .frame(width: 48, height: 48)

                    if isSampling {
                        SampleWaveRingOverlay(
                            progress: isResolving ? 0 : app.player.sampleProgress,
                            isLoading: isResolving || app.player.isSampleLoading,
                            palette: p
                        )
                    } else {
                        VStack {
                            Spacer()
                            HStack {
                                Spacer()
                                Image(systemName: "play.circle.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(Color(hex: 0xF2E7D3))
                                    .shadow(radius: 3)
                                    .padding(3)
                            }
                        }
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isSampling ? "Stop preview" : "Preview \(track.title)")

            // Tappable track info toggles selection
            Button {
                if !selected.insert(track.id).inserted { selected.remove(track.id) }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(isSampling ? p.marigold : p.ink)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(.caption)
                        .foregroundStyle(p.inkMuted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(have || pending || sending)

            // Uniform Sample / Stop pill matching SearchResultsView
            Button {
                preview(track)
            } label: {
                Label(isSampling ? "Stop" : "Sample", systemImage: isSampling ? "stop.fill" : "play.fill")
                    .font(.caption2.weight(.heavy))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(isSampling ? p.coral : p.coral.opacity(0.18), in: Capsule())
                    .foregroundStyle(isSampling ? Color(hex: 0xF2E7D3) : p.coral)
            }
            .buttonStyle(.plain)

            // Right selection / status badge
            if have || pending {
                Text(have ? "In Library" : "Queued")
                    .font(.caption2.weight(.heavy))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(p.greenSoft, in: Capsule())
                    .foregroundStyle(p.green)
            } else {
                Button {
                    if !selected.insert(track.id).inserted { selected.remove(track.id) }
                } label: {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(isSelected ? p.green : p.inkMuted)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .disabled(sending)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func load() async {
        statusBanner = nil
        statusIsError = false
        do {
            let data: CollectionContents = try await app.lemonWire.catalog([
                "action": "tracks", "kind": kind, "id": item.id
            ])
            owned = Set(data.tracks.filter(\.owned).map(\.id))
            queued = Set(data.tracks.filter(\.queued).map(\.id))
            contents = data
            if data.tracks.isEmpty {
                statusBanner = "No tracks are available for this collection."
                statusIsError = true
            }
        } catch {
            statusBanner = error.localizedDescription
            statusIsError = true
        }
    }

    private func preview(_ track: CollectionTrack) {
        previewTask?.cancel()
        let wasPlayingThis = (playingTrackId == track.id && app.player.samplingTrackId != nil)
            || resolvingTrackId == track.id
        app.player.stopSample()
        playingTrackId = nil
        resolvingTrackId = nil
        if wasPlayingThis { return }

        statusBanner = nil
        statusIsError = false

        // Instant replay if already resolved
        if let cached = resolvedSamples[track.id] {
            playingTrackId = track.id
            app.player.toggleSample(track: cached)
            return
        }

        resolvingTrackId = track.id
        previewTask = Task {
            var match: ITunesSearchTrack? = nil
            if let primary = try? await app.lemonWire.searchCatalog(query: track.searchQuery) {
                match = track.bestPreviewMatch(in: primary)
            }
            if match == nil, !Task.isCancelled, track.fallbackTitleQuery != track.searchQuery {
                if let fallback = try? await app.lemonWire.searchCatalog(query: track.fallbackTitleQuery) {
                    match = track.bestPreviewMatch(in: fallback)
                }
            }
            guard !Task.isCancelled else { return }
            resolvingTrackId = nil
            guard let found = match else {
                statusBanner = "No 30s preview found for “\(track.title)”."
                statusIsError = true
                return
            }
            resolvedSamples[track.id] = found
            playingTrackId = track.id
            app.player.toggleSample(track: found)
        }
    }

    private func submit(_ data: CollectionContents, _ picks: Set<Int>) async {
        defer { sending = false }
        do {
            let receipt: CollectionReceipt = try await app.lemonWire.catalog([
                "action": "add", "token": data.token,
                "picks": picks.sorted().map { String($0) }.joined(separator: ",")
            ])
            owned.formUnion(receipt.owned)
            queued.formUnion(picks.subtracting(owned))
            selected.removeAll()
            statusBanner = "\(receipt.added.count) queued • \(picks.count - receipt.added.count) already in library or queued"
            statusIsError = false
            let added = Set(receipt.added)
            if !added.isEmpty {
                app.recordCollection(data.tracks.filter { added.contains($0.id) }, from: item)
                app.scheduleOfflineSyncAfterAdd()
            }
        } catch {
            statusBanner = error.localizedDescription
            statusIsError = true
        }
    }
}
