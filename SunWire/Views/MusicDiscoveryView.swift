import SwiftUI

extension DiscoverPlaylist {
    var artistLine: String {
        var seen = Set<String>()
        let artists = tracks.compactMap { track -> String? in
            let name = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            return !name.isEmpty && seen.insert(name.lowercased()).inserted ? name : nil
        }
        return artists.isEmpty ? subtitle : artists.prefix(3).joined(separator: ", ")
    }

    var coverTiles: [URL] {
        var seen = Set<URL>()
        let covers = tracks.compactMap(\.artworkHighResURL).filter { seen.insert($0).inserted }
        if id.hasPrefix("mix-"), covers.count >= 4 { return Array(covers.prefix(4)) }
        return [coverURL ?? covers.first].compactMap { $0 }
    }
}

struct MixCover: View {
    let mix: DiscoverPlaylist
    let side: CGFloat
    @EnvironmentObject private var app: AppState

    var body: some View {
        let tiles = mix.coverTiles
        let p = app.palette
        let dimension = tiles.count == 4 ? 2 : 1
        let unit = side / CGFloat(dimension)
        VStack(spacing: 0) {
            ForEach(0..<dimension, id: \.self) { y in
                HStack(spacing: 0) {
                    ForEach(0..<dimension, id: \.self) { x in
                        let index = y * dimension + x
                        AsyncImage(url: tiles.indices.contains(index) ? tiles[index] : nil) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else {
                                LinearGradient(colors: [p.stripe3, p.miniPlayer], startPoint: .topLeading, endPoint: .bottomTrailing)
                                    .overlay(Image(systemName: "waveform").font(.title2).foregroundStyle(.white.opacity(0.85)))
                            }
                        }
                        .frame(width: unit, height: unit).clipped()
                    }
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.075, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: side * 0.075, style: .continuous).strokeBorder(p.lineSoft.opacity(0.6), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

struct MusicDiscoveryView: View {
    @EnvironmentObject private var app: AppState
    @State private var query = ""
    @State private var previewID: Int?
    @Environment(\.dynamicTypeSize) private var typeSize
    private var p: RetroPalette { app.palette }

    var body: some View {
        let picks = app.discoverCache.todaysPlaylists
        let featured = picks.first(where: { $0.id.hasPrefix("mix-lib-") })
            ?? picks.first(where: { $0.id.hasPrefix("mix-") }) ?? picks.first
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    SearchResultsView(scope: .lemonWire, query: query) { query = $0 }
                } else if let featured {
                    feature(featured)
                    let more = picks.filter { $0.id != featured.id }
                    if !more.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("More for You").font(.title3.bold()).padding(.bottom, 6)
                            ForEach(more) { mix in
                                NavigationLink {
                                    DiscoverPlaylistDetailView(playlist: mix)
                                } label: {
                                    HStack(spacing: 14) {
                                        MixCover(mix: mix, side: 68)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(mix.title).font(.headline).lineLimit(2)
                                            Text(mix.artistLine).font(.subheadline).foregroundStyle(p.inkMuted).lineLimit(2)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(p.inkMuted)
                                    }
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if mix.id != more.last?.id { Divider().padding(.leading, 82) }
                            }
                        }
                    }
                } else if app.discoverCache.isRefreshing {
                    ProgressView("Finding music…").frame(maxWidth: .infinity).padding(.top, 70)
                } else {
                    ContentUnavailableView {
                        Label("No mixes yet", systemImage: "music.note.list")
                    } description: {
                        Text("Search for a song, or reconnect to refresh your mixes.")
                    } actions: {
                        Button("Try Again") {
                            Task {
                                await app.discoverCache.ensureSevenDaysCached(using: app.client, catalog: app.lemonWire, forceTodayRefresh: true)
                            }
                        }
                    }
                }
            }
            .foregroundStyle(p.ink)
            .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 116)
        }
        .background(p.background)
        .navigationTitle("Discover Music")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Songs, albums and playlists")
        .toolbar {
            if query.isEmpty && app.discoverCache.cachedPoolCount > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        stopPreview()
                        app.discoverCache.cyclePicksNow()
                    } label: { Image(systemName: "shuffle") }
                    .accessibilityLabel("Show different mixes")
                }
            }
        }
        .onChange(of: query) { _, _ in stopPreview() }
        .onDisappear { stopPreview() }
    }

    private func stopPreview() {
        if let previewID, app.player.samplingTrackId == previewID { app.player.stopSample() }
        previewID = nil
    }

    private func feature(_ mix: DiscoverPlaylist) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            NavigationLink {
                DiscoverPlaylistDetailView(playlist: mix)
            } label: {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        MixCover(mix: mix, side: 132)
                        featureText(mix).frame(minWidth: 140)
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        MixCover(mix: mix, side: 180)
                        featureText(mix)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let track = mix.tracks.first {
                let active = app.player.samplingTrackId == track.id
                Button {
                    previewID = track.id
                    app.player.toggleSample(discoverTrack: track)
                } label: {
                    HStack(spacing: 9) {
                        if active && app.player.isSampleLoading { ProgressView().tint(p.accentInk) }
                        else { Image(systemName: active ? "stop.fill" : "play.fill") }
                        Text(active ? "Stop preview" : "Preview · \(track.title)")
                            .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    }
                    .font(.subheadline.bold())
                    .padding(.horizontal, 14).padding(.vertical, 5)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(p.accentInk)
                    .background(p.playKey, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(LinearGradient(colors: [p.cardElevated, p.deck], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func featureText(_ mix: DiscoverPlaylist) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("TODAY’S PICK").tracking(1.1).font(.caption2.bold()).foregroundStyle(p.inkMuted)
            Text(mix.title).font(.title3.bold()).lineLimit(3)
            Text(mix.artistLine).font(.subheadline).foregroundStyle(p.inkMuted).lineLimit(3)
            HStack(spacing: 4) {
                Text("\(mix.tracks.count) tracks")
                Image(systemName: "chevron.right")
            }.font(.caption.weight(.semibold))
        }
    }
}
