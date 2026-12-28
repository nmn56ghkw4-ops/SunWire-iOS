import SwiftUI

struct SearchResultsView: View {
    @EnvironmentObject var appState: AppState
    let scope: SearchScope
    let query: String
    var onSelectRecentQuery: ((String) -> Void)? = nil

    private let recentSearchesKey = "lemonwire_recent_searches_v1"
    @State private var recentSearches: [String] = []

    @State private var catalogTab = "Songs"
    @State private var librarySongs: [Song] = []
    @State private var libraryAlbums: [Album] = []
    @State private var libraryArtists: [Artist] = []
    @State private var catalogTracks: [ITunesSearchTrack] = []
    @State private var addedTrackIds: Set<Int> = []
    @State private var addingTrackIds: Set<Int> = []
    @State private var isLoading = false
    @State private var catalogFailed = false
    @State private var playlistSongsTarget: [Song]? = nil
    @State private var searchTask: Task<Void, Never>? = nil

    var body: some View {
        let p = appState.palette
        VStack(alignment: .leading, spacing: 14) {
            if scope != .library {
                Picker("Search category", selection: $catalogTab) {
                    ForEach(["Songs", "Albums", "Playlists"], id: \.self) { Text($0) }
                }
                .pickerStyle(.segmented)
            }
            if scope != .library && catalogTab != "Songs" {
                CollectionBrowser(kind: catalogTab.lowercased(), query: query)
            } else if isLoading {
                HStack {
                    Spacer()
                    ProgressView()
                        .tint(p.marigold)
                    Spacer()
                }
                .padding(.vertical, 28)
            } else if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(spacing: 14) {
                    VStack(spacing: 8) {
                        Image(systemName: scope == .library ? "music.note.list" : "sparkles")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(p.marigold)
                        Text(scope == .library ? "Search your Navidrome library" : "Search any song to sample 30s & add via LemonWire")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(p.inkMuted)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)

                    if !recentSearches.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("RECENT SEARCHES")
                                    .font(.caption.weight(.heavy))
                                    .foregroundStyle(p.inkMuted)
                                Spacer()
                                Button("Clear") {
                                    clearRecentSearches()
                                }
                                .font(.caption.weight(.bold))
                                .foregroundStyle(p.coral)
                                .buttonStyle(.plain)
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(recentSearches, id: \.self) { term in
                                        Button {
                                            onSelectRecentQuery?(term)
                                        } label: {
                                            Text(term)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(p.ink)
                                                .lineLimit(1)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 7)
                                                .background(p.card, in: Capsule())
                                                .overlay(Capsule().strokeBorder(p.line, lineWidth: 1))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else if scope == .library {
                libraryResultsSection(palette: p)
            } else {
                lemonWireResultsSection(palette: p)
            }
        }
        .onDisappear { searchTask?.cancel() }
        .onChange(of: catalogTab) { _, _ in scheduleSearch() }
        .onChange(of: query) { _, _ in scheduleSearch() }
        .onChange(of: scope) { _, _ in scheduleSearch() }
        .onAppear {
            loadRecentSearches()
            scheduleSearch()
        }
        .sheet(isPresented: Binding(
            get: { playlistSongsTarget != nil },
            set: { if !$0 { playlistSongsTarget = nil } }
        )) {
            if let songs = playlistSongsTarget {
                AddToPlaylistSheet(songs: songs)
            }
        }
    }

    @ViewBuilder
    private func libraryResultsSection(palette p: RetroPalette) -> some View {
        if librarySongs.isEmpty && libraryAlbums.isEmpty && libraryArtists.isEmpty {
            Text("No matches in your library.")
                .font(.subheadline)
                .foregroundStyle(p.inkMuted)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 28)
        } else {
            if !librarySongs.isEmpty {
                Text("SONGS")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(p.inkMuted)
                VStack(spacing: 0) {
                    ForEach(Array(librarySongs.enumerated()), id: \.element.id) { idx, song in
                        Button {
                            appState.player.play(songs: librarySongs, startAt: idx)
                        } label: {
                            HStack(spacing: 12) {
                                CoverArtView(coverArtId: song.coverArt, size: 46, cornerRadius: 9)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(song.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(p.ink)
                                        .lineLimit(1)
                                    Text("\(song.artist) • \(song.album)")
                                        .font(.caption)
                                        .foregroundStyle(p.inkMuted)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(song.formattedDuration)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(p.inkMuted)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            SongContextMenuItems(
                                song: song,
                                onAddToPlaylist: { playlistSongsTarget = [song] }
                            )
                        }
                        if idx < librarySongs.count - 1 {
                            Divider().overlay(p.line).padding(.leading, 70)
                        }
                    }
                }
                .background(p.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(p.line, lineWidth: 1))
            }

            if !libraryArtists.isEmpty {
                Text("ARTISTS")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(p.inkMuted)
                    .padding(.top, 4)
                VStack(spacing: 0) {
                    ForEach(Array(libraryArtists.enumerated()), id: \.element.id) { idx, artist in
                        NavigationLink {
                            ArtistDetailView(artist: artist)
                        } label: {
                            HStack(spacing: 12) {
                                CoverArtView(coverArtId: artist.coverArt, size: 44, cornerRadius: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(artist.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(p.ink)
                                        .lineLimit(1)
                                    Text("\(artist.albumCount) album\(artist.albumCount == 1 ? "" : "s")")
                                        .font(.caption)
                                        .foregroundStyle(p.inkMuted)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(p.inkMuted)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if idx < libraryArtists.count - 1 {
                            Divider().overlay(p.line).padding(.leading, 68)
                        }
                    }
                }
                .background(p.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(p.line, lineWidth: 1))
            }

            if !libraryAlbums.isEmpty {
                Text("ALBUMS")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(p.inkMuted)
                    .padding(.top, 4)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(libraryAlbums) { album in
                            NavigationLink {
                                AlbumDetailView(album: album)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    CoverArtView(coverArtId: album.coverArt, size: 112, cornerRadius: 14)
                                    Text(album.name)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(p.ink)
                                        .lineLimit(1)
                                    Text(album.artist)
                                        .font(.caption2)
                                        .foregroundStyle(p.inkMuted)
                                        .lineLimit(1)
                                }
                                .frame(width: 112)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                AlbumContextMenuItems(album: album) { songs in
                                    playlistSongsTarget = songs
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func lemonWireResultsSection(palette p: RetroPalette) -> some View {
        if catalogFailed {
            ContentUnavailableView {
                Label("Search unavailable", systemImage: "wifi.exclamationmark")
            } description: {
                Text("Check your connection and try again.")
            } actions: {
                Button("Try Again") { scheduleSearch() }
            }
        } else if catalogTracks.isEmpty {
            Text("No tracks found to sample.")
                .font(.subheadline)
                .foregroundStyle(p.inkMuted)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 28)
        } else {
            VStack(spacing: 10) {
                ForEach(catalogTracks) { track in
                    let isSampling = appState.player.samplingTrackId == track.trackId
                    let isAdded = addedTrackIds.contains(track.trackId)
                    let isAdding = addingTrackIds.contains(track.trackId)

                    HStack(spacing: 10) {
                        Button {
                            appState.player.toggleSample(track: track)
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
                                .frame(width: 48, height: 48)

                                if isSampling {
                                    SampleWaveRingOverlay(
                                        progress: appState.player.sampleProgress,
                                        isLoading: appState.player.isSampleLoading,
                                        palette: p
                                    )
                                }
                            }
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.trackName)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(p.ink)
                                .lineLimit(1)
                            Text("\(track.artistName)\(track.collectionName.map { " • \($0)" } ?? "")")
                                .font(.caption)
                                .foregroundStyle(p.inkMuted)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        if track.previewUrl != nil {
                            Button {
                                appState.player.toggleSample(track: track)
                            } label: {
                                Label(isSampling ? "Stop" : "Sample", systemImage: isSampling ? "stop.fill" : "play.fill")
                                    .font(.caption2.weight(.heavy))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .background(isSampling ? p.coral : p.coral.opacity(0.18), in: Capsule())
                                    .foregroundStyle(isSampling ? Color(hex: 0xF2E7D3) : p.coral)
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            requestAdd(track)
                        } label: {
                            Group {
                                if isAdding {
                                    ProgressView().scaleEffect(0.75)
                                } else {
                                    Text(isAdded ? "Added ✓" : "+ Add")
                                        .font(.caption2.weight(.heavy))
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(isAdded ? p.greenSoft : p.green, in: Capsule())
                            .foregroundStyle(isAdded ? p.green : Color(hex: 0xF2E7D3))
                        }
                        .buttonStyle(.plain)
                        .disabled(isAdding || isAdded)
                    }
                    .padding(10)
                    .background(p.card, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                }
            }
        }
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        catalogFailed = false
        guard scope == .library || catalogTab == "Songs" else {
            isLoading = false
            return
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            librarySongs = []
            libraryAlbums = []
            libraryArtists = []
            catalogTracks = []
            isLoading = false
            return
        }
        isLoading = true
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard !Task.isCancelled else { return }
            defer { if !Task.isCancelled { isLoading = false } }
            if scope == .library {
                if let res = try? await appState.client.searchLibrary(query: q) {
                    librarySongs = res.songs.filter { !appState.hiddenDeletedSongIds.contains($0.id) }
                    libraryAlbums = res.albums
                    libraryArtists = res.artists
                } else {
                    let deletedIds = appState.hiddenDeletedSongIds
                    librarySongs = appState.offlineStore.offlineAllSongs(excluding: deletedIds)
                        .filter {
                            $0.title.localizedCaseInsensitiveContains(q) ||
                            $0.artist.localizedCaseInsensitiveContains(q) ||
                            $0.album.localizedCaseInsensitiveContains(q)
                        }
                    libraryAlbums = appState.offlineStore.offlineAlbums(excluding: deletedIds)
                        .filter {
                            $0.name.localizedCaseInsensitiveContains(q) ||
                            $0.artist.localizedCaseInsensitiveContains(q)
                        }
                    libraryArtists = appState.offlineStore.offlineArtists(excluding: deletedIds)
                        .filter { $0.name.localizedCaseInsensitiveContains(q) }
                }
                if (!librarySongs.isEmpty || !libraryAlbums.isEmpty || !libraryArtists.isEmpty), q.count >= 2 {
                    recordRecentSearch(q)
                }
            } else {
                let tracks = try? await appState.lemonWire.searchCatalog(query: q)
                guard !Task.isCancelled else { return }
                catalogFailed = tracks == nil
                catalogTracks = tracks ?? []
                if !catalogTracks.isEmpty, q.count >= 2 {
                    recordRecentSearch(q)
                }
            }
        }
    }

    private func loadRecentSearches() {
        recentSearches = UserDefaults.standard.stringArray(forKey: recentSearchesKey) ?? []
    }

    private func recordRecentSearch(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = recentSearches.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        updated.insert(trimmed, at: 0)
        if updated.count > 8 {
            updated = Array(updated.prefix(8))
        }
        recentSearches = updated
        UserDefaults.standard.set(updated, forKey: recentSearchesKey)
    }

    private func clearRecentSearches() {
        recentSearches = []
        UserDefaults.standard.removeObject(forKey: recentSearchesKey)
    }

    private func requestAdd(_ track: ITunesSearchTrack) {
        addingTrackIds.insert(track.trackId)
        Task {
            defer { addingTrackIds.remove(track.trackId) }
            let ok = await appState.requestLemonWireDownload(
                title: track.trackName,
                artist: track.artistName,
                album: track.collectionName ?? track.artistName,
                artworkUrl: track.artworkUrl100
            )
            if ok {
                addedTrackIds.insert(track.trackId)
            }
        }
    }
}
