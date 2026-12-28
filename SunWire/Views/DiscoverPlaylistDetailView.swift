import SwiftUI

/// Animated waveform bars matching desktop LemonWire's circular sample button animation.
struct SampleWaveRingOverlay: View {
    let progress: Double
    let isLoading: Bool
    let palette: RetroPalette

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animateBars = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)

            // Circular progress track + live marigold progress ring
            Circle()
                .stroke(Color.white.opacity(0.25), lineWidth: 3)
                .frame(width: 38, height: 38)

            Circle()
                .trim(from: 0, to: max(0.04, progress))
                .stroke(palette.marigold, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .frame(width: 38, height: 38)
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.12), value: progress)

            if isLoading {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(0.75)
            } else {
                HStack(spacing: 2.5) {
                    ForEach(0..<4, id: \.self) { idx in
                        Capsule()
                            .fill(Color(hex: 0xF2E7D3))
                            .frame(
                                width: 3,
                                height: reduceMotion
                                    ? barHeight(idx, high: false) + 4
                                    : (animateBars ? barHeight(idx, high: true) : barHeight(idx, high: false))
                            )
                            .animation(
                                reduceMotion
                                    ? nil
                                    : .easeInOut(duration: 0.36 + Double(idx) * 0.08)
                                        .repeatForever(autoreverses: true),
                                value: animateBars
                            )
                    }
                }
                .onAppear {
                    if !reduceMotion {
                        animateBars = true
                    }
                }
            }
        }
    }

    private func barHeight(_ idx: Int, high: Bool) -> CGFloat {
        let highs: [CGFloat] = [14, 20, 16, 12]
        let lows: [CGFloat] = [5, 8, 6, 4]
        return high ? highs[idx % highs.count] : lows[idx % lows.count]
    }
}

struct DiscoverPlaylistDetailView: View {
    @EnvironmentObject var appState: AppState
    let playlist: DiscoverPlaylist

    @State private var requestedTrackIds: Set<Int> = []
    @State private var requestingTrackIds: Set<Int> = []
    @State private var isDownloadingAll = false
    @State private var downloadedAll = false
    @State private var playlistPickTrack: DiscoverTrack? = nil

    var body: some View {
        let p = appState.palette

        ScrollView {
            VStack(spacing: 16) {
                // Playlist Hero Header
                MixCover(mix: playlist, side: 210)
                .shadow(color: .black.opacity(0.38), radius: 18, y: 10)
                .padding(.top, 8)

                VStack(spacing: 4) {
                    Text(playlist.title)
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(p.ink)
                        .multilineTextAlignment(.center)
                    Text(playlist.artistLine)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(p.inkMuted)
                    Text("Tap a cover for a 30-second preview")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(p.marigoldSoft)
                }
                .padding(.horizontal, 18)

                // Save playlist & request downloads button
                Button {
                    downloadAllAsPlaylist()
                } label: {
                    HStack(spacing: 8) {
                        if isDownloadingAll {
                            ProgressView().tint(Color(hex: 0xF2E7D3))
                        } else {
                            Image(systemName: downloadedAll ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                        }
                        Text(downloadedAll ? "Playlist requested" : "Save playlist & request downloads")
                            .font(.subheadline.weight(.bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(downloadedAll ? p.greenSoft : p.green, in: Capsule())
                    .foregroundStyle(downloadedAll ? p.green : Color(hex: 0xF2E7D3))
                }
                .disabled(isDownloadingAll || downloadedAll)
                .padding(.horizontal, 20)

                // Individual Tracks List
                VStack(spacing: 0) {
                    ForEach(Array(playlist.tracks.enumerated()), id: \.element.id) { idx, track in
                        let isSampling = appState.player.samplingTrackId == track.id
                        let isRequested = requestedTrackIds.contains(track.id)
                        let isRequesting = requestingTrackIds.contains(track.id)

                        HStack(spacing: 12) {
                            // Tapping the album art launches the 30s sample with LemonWire's wave-circle animation
                            Button {
                                appState.player.toggleSample(discoverTrack: track)
                            } label: {
                                ZStack {
                                    AsyncImage(url: track.artworkHighResURL) { phase in
                                        switch phase {
                                        case .success(let img):
                                            img.resizable().scaledToFill()
                                        default:
                                            p.crimson.overlay(Image(systemName: "music.note").foregroundStyle(.white))
                                        }
                                    }
                                    .frame(width: 54, height: 54)

                                    if isSampling {
                                        SampleWaveRingOverlay(
                                            progress: appState.player.sampleProgress,
                                            isLoading: appState.player.isSampleLoading,
                                            palette: p
                                        )
                                    } else {
                                        VStack {
                                            Spacer()
                                            HStack {
                                                Spacer()
                                                Image(systemName: "play.circle.fill")
                                                    .font(.system(size: 16, weight: .bold))
                                                    .foregroundStyle(Color(hex: 0xF2E7D3))
                                                    .shadow(radius: 3)
                                                    .padding(4)
                                            }
                                        }
                                    }
                                }
                                .frame(width: 54, height: 54)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(isSampling ? "Stop preview" : "Preview \(track.title)")

                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(isSampling ? p.marigold : p.ink)
                                    .lineLimit(1)
                                Text("\(track.artist) • \(track.album)")
                                    .font(.caption)
                                    .foregroundStyle(p.inkMuted)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)

                            // Individual download icon
                            Button {
                                requestSingleTrack(track)
                            } label: {
                                Group {
                                    if isRequesting {
                                        ProgressView().scaleEffect(0.8)
                                    } else {
                                        Image(systemName: isRequested ? "checkmark.circle.fill" : "arrow.down.circle")
                                            .font(.title3.weight(.semibold))
                                            .foregroundStyle(isRequested ? p.green : p.marigold)
                                    }
                                }
                                .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(isRequested ? "Requested" : "Request download of \(track.title)")
                            .disabled(isRequesting || isRequested)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                        .contextMenu {
                            Button {
                                playlistPickTrack = track
                            } label: {
                                Label("Add to Playlist (+ Download)", systemImage: "text.badge.plus")
                            }

                            Divider()

                            Button {
                                appState.player.toggleSample(discoverTrack: track)
                            } label: {
                                Label(isSampling ? "Stop Sample" : "Play 30s Sample", systemImage: isSampling ? "stop.fill" : "play.fill")
                            }
                        }

                        if idx < playlist.tracks.count - 1 {
                            Divider().overlay(p.line).padding(.leading, 78)
                        }
                    }
                }
                .background(p.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 120)
        }
        .background(p.background)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            appState.player.stopSample()
        }
        .sheet(isPresented: Binding(get: { playlistPickTrack != nil }, set: { if !$0 { playlistPickTrack = nil } })) {
            if let track = playlistPickTrack {
                DiscoverAddToPlaylistSheet(
                    track: track,
                    alreadyRequested: requestedTrackIds.contains(track.id),
                    onRequested: { id in requestedTrackIds.insert(id) }
                )
            }
        }
    }

    private func requestSingleTrack(_ track: DiscoverTrack) {
        requestingTrackIds.insert(track.id)
        Task {
            defer { requestingTrackIds.remove(track.id) }
            let ok = await appState.requestDiscoverTrack(track)
            if ok {
                requestedTrackIds.insert(track.id)
            }
        }
    }

    private func downloadAllAsPlaylist() {
        isDownloadingAll = true
        Task {
            defer { isDownloadingAll = false }
            // Reuse an existing playlist with the same title instead of creating duplicates on retry
            await appState.refreshPlaylists()
            let existing = appState.playlists.first(where: {
                $0.name.caseInsensitiveCompare(playlist.title) == .orderedSame
            })
            let created: Playlist?
            if let existing {
                created = existing
            } else {
                do {
                    created = try await appState.client.createPlaylist(name: playlist.title)
                } catch {
                    appState.showToast("Could not create playlist — check Navidrome")
                    return
                }
                await appState.refreshPlaylists()
            }
            let playlistId = created?.id ?? appState.playlists.first(where: { $0.name == playlist.title })?.id

            var queuedCount = 0
            for track in playlist.tracks {
                if requestedTrackIds.contains(track.id) {
                    queuedCount += 1
                } else {
                    let ok = await appState.requestDiscoverTrack(track)
                    if ok {
                        requestedTrackIds.insert(track.id)
                        queuedCount += 1
                    }
                }
                if requestedTrackIds.contains(track.id), let pid = playlistId {
                    appState.queuePendingPlaylistAddition(
                        playlistId: pid,
                        playlistName: playlist.title,
                        title: track.title,
                        artist: track.artist
                    )
                }
            }

            downloadedAll = (queuedCount == playlist.tracks.count && !playlist.tracks.isEmpty)
            if downloadedAll {
                appState.showToast("Queued \(queuedCount) tracks for \"\(playlist.title)\"")
            } else if queuedCount > 0 {
                appState.showToast("Queued \(queuedCount) of \(playlist.tracks.count) tracks")
            } else {
                appState.showToast("Could not queue tracks — check LemonWire")
            }
        }
    }
}

private struct DiscoverAddToPlaylistSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) var dismiss
    let track: DiscoverTrack
    let alreadyRequested: Bool
    let onRequested: (Int) -> Void
    @State private var isWorking = false

    var body: some View {
        let p = appState.palette
        NavigationStack {
            List {
                Section("Pick a playlist — downloads via LemonWire & adds once indexed") {
                    ForEach(appState.playlists) { pl in
                        Button {
                            guard !isWorking else { return }
                            isWorking = true
                            Task {
                                if !alreadyRequested {
                                    let ok = await appState.requestDiscoverTrack(track)
                                    if !ok {
                                        isWorking = false
                                        return
                                    }
                                }
                                onRequested(track.id)
                                appState.queuePendingPlaylistAddition(
                                    playlistId: pl.id,
                                    playlistName: pl.name,
                                    title: track.title,
                                    artist: track.artist
                                )
                                appState.showToast("Will add to \(pl.name) once indexed")
                                dismiss()
                            }
                        } label: {
                            HStack {
                                CoverArtView(coverArtId: pl.coverArt, size: 40, cornerRadius: 8)
                                Text(pl.name).foregroundStyle(p.ink)
                                Spacer()
                                if isWorking {
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(isWorking)
                        .listRowBackground(p.card)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(p.background)
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
