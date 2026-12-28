import SwiftUI
import UIKit

// MARK: - Shared Helpers & Hardware Tab Primitives

// Palettes with a dedicated lineSoft color use their own value.
protocol LibrarySeparatorPalette {
    var line: Color { get }
}

extension LibrarySeparatorPalette {
    var lineSoft: Color { line.opacity(0.75) }
}

extension RetroPalette: LibrarySeparatorPalette {}

private func sectionLetter(for text: String) -> String {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = trimmed.first else { return "#" }
    let upper = String(first).uppercased()
    return ("A"..."Z").contains(upper) ? upper : "#"
}

private func formatTotalRuntime(_ totalSeconds: Int) -> String {
    guard totalSeconds > 0 else { return "0m" }
    let hours = totalSeconds / 3600
    let mins = (totalSeconds % 3600) / 60
    if hours > 0 {
        return "\(hours)h \(mins)m"
    }
    return "\(max(1, mins))m"
}

private struct IndexSectionHeader: View {
    let letter: String
    let palette: RetroPalette

    var body: some View {
        HStack(spacing: 10) {
            Text(letter)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(palette.marigold)
            Rectangle()
                .fill(palette.lineSoft.opacity(0.5))
                .frame(height: 0.5)
        }
        .textCase(nil)
        .listRowBackground(Color.clear)
    }
}

private struct MoldedPlayShuffleRow: View {
    let palette: RetroPalette
    let onPlay: () -> Void
    let onShuffle: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onPlay) {
                Label("Play", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accentInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
            }
            .buttonStyle(
                MoldedKeycapButtonStyle(
                    fill: palette.playKey,
                    border: palette.line,
                    cornerRadius: 8,
                    hapticStyle: .medium
                )
            )

            Button(action: onShuffle) {
                Label("Shuffle", systemImage: "shuffle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
            }
            .buttonStyle(
                MoldedKeycapButtonStyle(
                    fill: palette.key,
                    border: palette.line,
                    cornerRadius: 8
                )
            )
        }
    }
}

private struct TabDeckHeaderCard<Footer: View>: View {
    let icon: String
    let iconTint: Color
    let headline: String
    let readout: String
    let isLit: Bool
    let statusLabel: String
    let palette: RetroPalette
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text(readout)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                VintageIndicatorLamp(isLit: isLit, palette: palette, size: 5)
                Text(statusLabel)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .fixedSize()
            }
            .foregroundStyle(palette.inkMuted)
            footer()
        }
    }
}

private struct LibraryTrackRow: View {
    @EnvironmentObject private var appState: AppState
    let song: Song
    let onPlay: () -> Void
    let onAdd: () -> Void
    var onMix: (() -> Void)? = nil

    private var actions: some View {
        SongContextMenuItems(song: song, onAddToPlaylist: onAdd, onStartGeniusMix: onMix)
    }

    var body: some View {
        let p = appState.palette
        let isCurrent = appState.player.currentSong?.id == song.id
        HStack(spacing: 12) {
            Button(action: onPlay) {
                HStack(spacing: 12) {
                    CoverArtView(coverArtId: song.coverArt, size: 48, cornerRadius: 6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(isCurrent ? p.marigold : p.lineSoft, lineWidth: isCurrent ? 1.5 : 0.5)
                        )
                    VStack(alignment: .leading, spacing: 3) {
                        Text(song.title)
                            .font(.system(size: 15, weight: isCurrent ? .bold : .semibold))
                            .foregroundStyle(isCurrent ? p.ledActive : p.ink)
                            .lineLimit(1)
                        Text(song.artist)
                            .font(.system(size: 13))
                            .foregroundStyle(isCurrent ? p.marigoldSoft : p.inkMuted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if isCurrent {
                        VintageIndicatorLamp(isLit: appState.player.isPlaying, palette: p, size: 5)
                    }
                    if appState.offlineStore.isDownloaded(song.id) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(p.green)
                    }
                    Text(song.formattedDuration)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(p.inkMuted)
                        .fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { actions }

            Menu {
                actions
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(p.inkMuted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("More options for \(song.title)")
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 10))
        .listRowBackground(isCurrent ? p.key.opacity(0.65) : Color.clear)
        .listRowSeparatorTint(p.lineSoft.opacity(0.5))
    }
}

/// Floating A-Z drag-and-drop scrubber on the right side that appears when scrolling and vanishes when static.
struct AlphabetIndexScrubber: View {
    let letters: [String]
    let isVisible: Bool
    let palette: RetroPalette
    let onSelect: (String) -> Void

    @State private var activeLetter: String? = nil
    private let haptic = UISelectionFeedbackGenerator()

    var body: some View {
        HStack {
            Spacer()
            if !letters.isEmpty {
                VStack(spacing: 1) {
                    ForEach(letters, id: \.self) { letter in
                        Text(letter)
                            .font(.system(size: 10, weight: activeLetter == letter ? .black : .bold, design: .monospaced))
                            .foregroundStyle(activeLetter == letter ? palette.stripe1 : palette.inkMuted)
                            .frame(width: 22, height: 14)
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 2)
                .background(palette.miniPlayer.opacity(0.92), in: Capsule())
                .overlay(Capsule().strokeBorder(palette.line.opacity(0.8), lineWidth: 0.9))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let itemHeight: CGFloat = 15
                            let idx = max(0, min(letters.count - 1, Int((value.location.y - 6) / itemHeight)))
                            let letter = letters[idx]
                            if activeLetter != letter {
                                activeLetter = letter
                                haptic.selectionChanged()
                                onSelect(letter)
                            }
                        }
                        .onEnded { _ in
                            activeLetter = nil
                        }
                )
                .allowsHitTesting(isVisible || activeLetter != nil)
                .opacity((isVisible || activeLetter != nil) ? 1 : 0)
                .animation(.easeInOut(duration: 0.25), value: isVisible)
                .padding(.trailing, 4)
            }
        }
    }
}

// MARK: - Songs / Favorites / Downloaded Library View

struct SongsLibraryView: View {
    @EnvironmentObject var appState: AppState
    let title: String
    let mode: Mode

    enum Mode {
        case allLibrary
        case favorites
        case downloaded
    }

    enum SongSortOrder: String, CaseIterable {
        case title = "Title"
        case artist = "Artist"
        case album = "Album"
        case duration = "Duration"
        case year = "Year"
    }

    enum LibraryBrowseTab: String, CaseIterable {
        case songs = "Songs"
        case artists = "Artists"
        case albums = "Albums"
    }

    @State private var browseTab: LibraryBrowseTab = .songs
    @State private var songs: [Song] = []
    @State private var isLoading = false
    @State private var sortOrder: SongSortOrder = .title
    @State private var selectedGenre: String? = nil
    @State private var playlistTarget: [Song]? = nil
    @State private var geniusSeedSong: Song? = nil
    @State private var songPendingDelete: Song? = nil
    @State private var showAddFavoritesPicker = false
    @State private var showResetRedownloadAlert = false
    @State private var editMode: EditMode = .inactive

    // Auto-hiding A-Z scrubber visibility
    @State private var showScrubber = false
    @State private var hideScrubberTask: Task<Void, Never>? = nil

    // Toolbar-toggled library search bar (Songs page only)
    @State private var isSongSearchVisible = false
    @State private var songSearchQuery = ""
    @FocusState private var isSongSearchFocused: Bool

    private var availableGenres: [String] {
        let base = (mode == .downloaded ? appState.offlineStore.downloadedSongs : songs)
            .filter { !appState.hiddenDeletedSongIds.contains($0.id) }
        let genres = base.compactMap { song -> String? in
            guard let g = song.genre?.trimmingCharacters(in: .whitespacesAndNewlines), !g.isEmpty else {
                return nil
            }
            return g
        }
        return Array(Set(genres)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var isFlatSorted: Bool {
        mode == .allLibrary && sortOrder != .title
    }

    private var displayedSongs: [Song] {
        var base = (mode == .downloaded ? appState.offlineStore.downloadedSongs : songs)
            .filter { !appState.hiddenDeletedSongIds.contains($0.id) }
        guard mode == .allLibrary else { return base }
        if let genre = selectedGenre {
            base = base.filter {
                $0.genre?.trimmingCharacters(in: .whitespacesAndNewlines) == genre
            }
        }
        let q = songSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            base = base.filter {
                $0.title.localizedCaseInsensitiveContains(q) ||
                $0.artist.localizedCaseInsensitiveContains(q) ||
                $0.album.localizedCaseInsensitiveContains(q)
            }
        }
        switch sortOrder {
        case .title:
            base.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .artist:
            base.sort {
                let cmp = $0.artist.localizedCaseInsensitiveCompare($1.artist)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .album:
            base.sort {
                let cmp = $0.album.localizedCaseInsensitiveCompare($1.album)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                let ta = $0.track ?? Int.max
                let tb = $1.track ?? Int.max
                if ta != tb { return ta < tb }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .duration:
            base.sort {
                if $0.duration != $1.duration { return $0.duration < $1.duration }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .year:
            base.sort {
                let ya = $0.year ?? 0
                let yb = $1.year ?? 0
                if ya != yb { return ya > yb }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        }
        return base
    }

    private var groupedSections: [(letter: String, songs: [Song])] {
        let dict = Dictionary(grouping: displayedSongs) { sectionLetter(for: $0.title) }
        let sortedKeys = dict.keys.sorted { a, b in
            if a == "#" { return false }
            if b == "#" { return true }
            return a < b
        }
        return sortedKeys.map { ($0, dict[$0] ?? []) }
    }

    private var headerMetaText: String {
        let totalSecs = displayedSongs.reduce(0) { $0 + $1.duration }
        let runtime = formatTotalRuntime(totalSecs)
        switch mode {
        case .allLibrary:
            let sortTag = sortOrder.rawValue.uppercased()
            if let g = selectedGenre {
                return "\(displayedSongs.count) TRACKS · \(runtime) · \(g.uppercased())"
            }
            return "\(displayedSongs.count) TRACKS · \(runtime) · \(sortTag)"
        case .favorites:
            return "\(displayedSongs.count) STARRED · \(runtime)"
        case .downloaded:
            return "\(displayedSongs.count) TRACKS · \(appState.offlineStore.formattedDownloadedSize)"
        }
    }

    var body: some View {
        let p = appState.palette
        let sections = groupedSections

        ZStack {
            BrushedChassisBackground(palette: p)

            VStack(spacing: 0) {
                // Songs | Artists | Albums toggle inside Songs view (no separate deck buttons)
                if mode == .allLibrary {
                    HStack(spacing: 4) {
                        ForEach(LibraryBrowseTab.allCases, id: \.self) { tab in
                            let selected = browseTab == tab
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    browseTab = tab
                                }
                            } label: {
                                Text(tab.rawValue)
                                    .font(.caption.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        selected ? p.playKey : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    )
                                    .foregroundStyle(selected ? p.accentInk : p.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(p.deck.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.lineSoft, lineWidth: 0.75))
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                }

                if mode == .allLibrary && browseTab == .artists {
                    ArtistsLibraryView(embedded: true)
                } else if mode == .allLibrary && browseTab == .albums {
                    AlbumsLibraryView(title: "Albums", listType: "alphabeticalByName", embedded: true)
                } else {
                    ScrollViewReader { proxy in
                        List {
                            // Library search bar (Songs page only)
                    if mode == .allLibrary && (isSongSearchVisible || isSongSearchFocused || !songSearchQuery.isEmpty) {
                        HStack(spacing: 9) {
                            Image(systemName: "magnifyingglass")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(p.marigoldSoft)

                            TextField("Search library songs…", text: $songSearchQuery)
                                .focused($isSongSearchFocused)
                                .submitLabel(.search)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .foregroundStyle(p.ink)

                            if !songSearchQuery.isEmpty {
                                Button {
                                    songSearchQuery = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(p.inkMuted)
                                }
                                .buttonStyle(.plain)
                            }

                            Button("Done") {
                                if songSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    isSongSearchFocused = false
                                    songSearchQuery = ""
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                        isSongSearchVisible = false
                                    }
                                } else {
                                    isSongSearchFocused = false
                                }
                            }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(p.marigold)
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(p.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(p.line, lineWidth: 1)
                        )
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 4, trailing: 16))
                    }

                    // Library summary and playback controls
                    TabDeckHeaderCard(
                        icon: mode == .favorites ? "heart.fill" : (mode == .downloaded ? "arrow.down.circle.fill" : "music.note"),
                        iconTint: mode == .downloaded ? p.stripe2 : p.stripe4,
                        headline: mode == .downloaded ? "Offline Deck" : (mode == .favorites ? "Favorites Deck" : "Songs Deck"),
                        readout: mode == .downloaded && appState.offlineStore.isDownloadingLibrary
                            ? (appState.offlineStore.downloadStatusText.isEmpty
                               ? "DOWNLOADING \(appState.offlineStore.libraryCompletedCount)/\(appState.offlineStore.libraryTotalCount)"
                               : appState.offlineStore.downloadStatusText.uppercased())
                            : headerMetaText,
                        isLit: mode == .downloaded
                            ? (appState.offlineStore.isDownloadingLibrary || !displayedSongs.isEmpty)
                            : appState.isServerReachable,
                        statusLabel: mode == .downloaded
                            ? (appState.offlineStore.isDownloadingLibrary ? "SYNCING" : "LOCAL")
                            : (appState.isServerReachable ? "ONLINE" : "OFFLINE"),
                        palette: p
                    ) {
                        VStack(spacing: 10) {
                            if !displayedSongs.isEmpty {
                                MoldedPlayShuffleRow(
                                    palette: p,
                                    onPlay: { appState.player.play(songs: displayedSongs, startAt: 0) },
                                    onShuffle: { appState.player.play(songs: displayedSongs.shuffled(), startAt: 0) }
                                )
                            }

                            if mode == .downloaded {
                                offlineControlsStrip(palette: p)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 6, trailing: 16))

                    // Tactile genre filter chips (Songs page only)
                    if mode == .allLibrary && availableGenres.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                genreChip(label: "All", isSelected: selectedGenre == nil, palette: p) {
                                    selectedGenre = nil
                                }
                                ForEach(availableGenres, id: \.self) { genre in
                                    genreChip(label: genre, isSelected: selectedGenre == genre, palette: p) {
                                        selectedGenre = genre
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 4, trailing: 16))
                    }

                    // Grouped A-Z Sections or flat sorted list
                    if isFlatSorted {
                        Section {
                            ForEach(displayedSongs) { song in
                                songRow(song)
                            }
                        } header: {
                            IndexSectionHeader(letter: "SORTED BY \(sortOrder.rawValue.uppercased())", palette: p)
                        }
                    } else {
                        ForEach(sections, id: \.letter) { section in
                            Section {
                                ForEach(section.songs) { song in
                                    songRow(song)
                                }
                                .onDelete { offsets in
                                    if mode == .favorites {
                                        for idx in offsets {
                                            if section.songs.indices.contains(idx) {
                                                removeFavorite(section.songs[idx])
                                            }
                                        }
                                    }
                                }
                            } header: {
                                IndexSectionHeader(letter: section.letter, palette: p)
                                    .id(section.letter)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                .environment(\.editMode, $editMode)
                .scrollContentBackground(.hidden)
                .background(Color.clear)
                .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 92) }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 18)
                        .onChanged { value in
                            if abs(value.translation.height) > 18 {
                                triggerScrubberVisibility()
                            }
                        }
                )
                .overlay {
                    if !isFlatSorted {
                        AlphabetIndexScrubber(
                            letters: sections.map(\.letter),
                            isVisible: showScrubber,
                            palette: p
                        ) { letter in
                            proxy.scrollTo(letter, anchor: .top)
                        }
                    }
                }
            }
                }
            }
        }
        .navigationTitle(mode == .allLibrary ? browseTab.rawValue : title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if mode == .favorites {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(editMode == .active ? "Done" : "Edit") {
                        withAnimation {
                            editMode = (editMode == .active) ? .inactive : .active
                        }
                    }
                    Button {
                        showAddFavoritesPicker = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            if mode == .allLibrary && browseTab == .songs {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        ForEach(SongSortOrder.allCases, id: \.rawValue) { order in
                            Button {
                                sortOrder = order
                            } label: {
                                if sortOrder == order {
                                    Label(order.rawValue, systemImage: "checkmark")
                                } else {
                                    Text(order.rawValue)
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .accessibilityLabel("Sort Songs")

                    Button {
                        if isSongSearchVisible {
                            isSongSearchFocused = false
                            songSearchQuery = ""
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                isSongSearchVisible = false
                            }
                        } else {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                isSongSearchVisible = true
                            }
                            isSongSearchFocused = true
                        }
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("Search Songs")
                }
            }
        }
        .overlay {
            if isLoading && displayedSongs.isEmpty {
                ProgressView().tint(p.marigold)
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .alert(
            "Hide this song on this device?",
            isPresented: Binding(get: { songPendingDelete != nil }, set: { if !$0 { songPendingDelete = nil } })
        ) {
            Button("No", role: .cancel) {
                songPendingDelete = nil
            }
            Button("Hide", role: .destructive) {
                if let target = songPendingDelete {
                    appState.permanentlyDeleteSong(target)
                    songs.removeAll { $0.id == target.id }
                }
                songPendingDelete = nil
            }
        } message: {
            if let s = songPendingDelete {
                Text("\(s.title) — \(s.artist)\nRemoves any offline copy and hides it in this app. Files in Navidrome are not deleted.")
            }
        }
        .sheet(isPresented: Binding(get: { playlistTarget != nil }, set: { if !$0 { playlistTarget = nil } })) {
            if let songs = playlistTarget { AddToPlaylistSheet(songs: songs) }
        }
        .sheet(item: $geniusSeedSong) { seed in
            GeniusMixSheet(seedSong: seed)
        }
        .alert(
            "Delete & Re-download Entire Library?",
            isPresented: $showResetRedownloadAlert
        ) {
            Button("Cancel", role: .cancel) {}
            Button("Delete & Re-download", role: .destructive) {
                appState.offlineStore.resetAndRedownloadEntireLibrary(using: appState.client)
                appState.showToast("Wiped downloads — re-downloading everything…")
            }
        } message: {
            Text("This deletes all downloaded songs, album art, and lyrics on this iPhone, then re-downloads your entire library fresh.")
        }
        .sheet(isPresented: $showAddFavoritesPicker, onDismiss: {
            Task { await load() }
        }) {
            MultiSelectFavoritesSheet(alreadyFavoritedIds: Set(songs.map(\.id)))
        }
    }

    @ViewBuilder
    private func offlineControlsStrip(palette p: RetroPalette) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                if appState.offlineStore.isDownloadingLibrary {
                    Button {
                        appState.offlineStore.cancelLibraryDownload()
                    } label: {
                        Label("Stop Sync", systemImage: "stop.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(p.coral)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(p.key, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.coral.opacity(0.5), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        if appState.offlineStore.hasLowDiskSpaceForLibraryDownload {
                            appState.showToast("Low storage (<500 MB free) — free up space first")
                        } else {
                            appState.offlineStore.downloadEntireLibrary(using: appState.client)
                        }
                    } label: {
                        Label("Sync Full Library", systemImage: "arrow.down.circle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(p.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(p.key, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    if !appState.offlineStore.downloadedSongs.isEmpty {
                        Button {
                            showResetRedownloadAlert = true
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(p.coral)
                                .frame(width: 36, height: 32)
                                .background(p.key, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Delete and re-download all")
                    }
                }
            }

            if !appState.offlineStore.isDownloadingLibrary && !appState.offlineStore.libraryFailedSongs.isEmpty {
                HStack(spacing: 10) {
                    Text("\(appState.offlineStore.libraryFailedSongs.count) track(s) failed")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(p.coral)
                    Spacer()
                    Button {
                        appState.offlineStore.retryFailedLibraryDownloads(using: appState.client)
                    } label: {
                        Text("Retry Failed")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(p.coral, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .foregroundStyle(Color(hex: 0xF3EFE8))
                    }
                    .buttonStyle(.plain)
                }
            }

            if appState.offlineStore.isDownloadingLibrary && appState.offlineStore.libraryTotalCount > 0 {
                ProgressView(
                    value: Double(appState.offlineStore.libraryCompletedCount),
                    total: Double(appState.offlineStore.libraryTotalCount)
                )
                .tint(p.stripe1)
            }
        }
    }

    private func genreChip(label: String, isSelected: Bool, palette p: RetroPalette, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(isSelected ? p.playKey : p.deck.opacity(0.8), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isSelected ? p.marigold : p.lineSoft, lineWidth: 1)
                )
                .foregroundStyle(isSelected ? p.accentInk : p.ink)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func songRow(_ song: Song) -> some View {
        LibraryTrackRow(
            song: song,
            onPlay: {
                if let idx = displayedSongs.firstIndex(of: song) {
                    appState.player.play(songs: displayedSongs, startAt: idx)
                }
            },
            onAdd: { playlistTarget = [song] },
            onMix: { geniusSeedSong = song }
        )
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            SongQueueActions(song: song)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if mode == .favorites {
                Button(role: .destructive) {
                    removeFavorite(song)
                } label: {
                    Label("Remove", systemImage: "heart.slash")
                }
            } else if mode == .downloaded {
                Button(role: .destructive) {
                    appState.offlineStore.removeDownload(songId: song.id)
                } label: {
                    Label("Remove", systemImage: "trash")
                }
            } else {
                Button(role: .destructive) {
                    songPendingDelete = song
                } label: {
                    Label("Hide", systemImage: "eye.slash")
                }
            }
        }
    }

    private func triggerScrubberVisibility() {
        showScrubber = true
        hideScrubberTask?.cancel()
        hideScrubberTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if !Task.isCancelled {
                showScrubber = false
            }
        }
    }

    private func removeFavorite(_ song: Song) {
        songs.removeAll { $0.id == song.id }
        Task {
            do {
                try await appState.client.setStarred(id: song.id, isAlbum: false, starred: false)
                appState.player.updateStarredState(songId: song.id, starred: false)
                appState.offlineStore.updateStarredState(songId: song.id, starred: false)
            } catch {
                if !songs.contains(where: { $0.id == song.id }) {
                    songs.append(song)
                }
                appState.showToast("Could not update favorite")
            }
        }
    }

    private func load() async {
        guard mode != .downloaded else { return }
        isLoading = true
        defer { isLoading = false }
        switch mode {
        case .allLibrary:
            if let fetched = try? await appState.client.fetchAllLibrarySongs(limit: 5000) {
                songs = fetched
            } else if songs.isEmpty {
                songs = appState.offlineStore.offlineAllSongs(excluding: appState.hiddenDeletedSongIds)
            }
        case .favorites:
            if let starred = try? await appState.client.fetchStarred() {
                songs = starred.songs.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                appState.offlineStore.saveStarredSongIds(Set(starred.songs.map(\.id)))
            } else if songs.isEmpty {
                songs = appState.offlineStore.offlineFavoriteSongs(excluding: appState.hiddenDeletedSongIds)
            }
        case .downloaded:
            break
        }
    }
}

// MARK: - Multi-Select Library Picker for Favorites (+)

struct MultiSelectFavoritesSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) var dismiss
    let alreadyFavoritedIds: Set<String>

    @State private var allSongs: [Song] = []
    @State private var selectedIds: Set<String> = []
    @State private var filterText = ""
    @State private var isLoading = true
    @State private var isSaving = false

    private var filteredSongs: [Song] {
        let base = allSongs.filter { !alreadyFavoritedIds.contains($0.id) && !appState.hiddenDeletedSongIds.contains($0.id) }
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            $0.artist.localizedCaseInsensitiveContains(q) ||
            $0.album.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        let p = appState.palette
        NavigationStack {
            List(filteredSongs) { song in
                let isSelected = selectedIds.contains(song.id)
                Button {
                    if isSelected { selectedIds.remove(song.id) } else { selectedIds.insert(song.id) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(isSelected ? p.stripe1 : p.inkMuted)
                        CoverArtView(coverArtId: song.coverArt, size: 48, cornerRadius: 6)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title).font(.body.weight(.semibold)).foregroundStyle(p.ink).lineLimit(1)
                            Text(song.artist).font(.caption).foregroundStyle(p.inkMuted).lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(p.lineSoft.opacity(0.5))
            }
            .listStyle(.plain)
            .listRowSeparatorTint(p.lineSoft.opacity(0.5))
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            .background(p.background.ignoresSafeArea())
            .searchable(text: $filterText, prompt: "Filter library songs")
            .navigationTitle("Add to Favorites")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add (\(selectedIds.count))") {
                        saveSelected()
                    }
                    .disabled(selectedIds.isEmpty || isSaving)
                    .fontWeight(.bold)
                }
            }
            .overlay {
                if isLoading { ProgressView().tint(p.marigold) }
            }
            .task {
                isLoading = true
                allSongs = (try? await appState.client.fetchAllLibrarySongs(limit: 5000)) ?? []
                isLoading = false
            }
        }
    }

    private func saveSelected() {
        isSaving = true
        let ids = Array(selectedIds)
        Task {
            for id in ids {
                try? await appState.client.setStarred(id: id, isAlbum: false, starred: true)
            }
            appState.showToast("Added \(ids.count) song\(ids.count == 1 ? "" : "s") to Favorites")
            dismiss()
        }
    }
}

// MARK: - Albums Grid

struct AlbumsLibraryView: View {
    @EnvironmentObject var appState: AppState
    let title: String
    let listType: String
    var embedded: Bool = false

    @State private var currentListType: String
    @State private var albums: [Album] = []
    @State private var isLoading = false
    @State private var playlistTarget: [Song]? = nil
    @State private var showScrubber = false
    @State private var hideScrubberTask: Task<Void, Never>? = nil

    init(title: String, listType: String, embedded: Bool = false) {
        self.title = title
        self.listType = listType
        self.embedded = embedded
        _currentListType = State(initialValue: listType)
    }

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    private var groupedSections: [(letter: String, albums: [Album])] {
        let dict = Dictionary(grouping: albums) { sectionLetter(for: $0.name) }
        let sortedKeys = dict.keys.sorted { a, b in
            if a == "#" { return false }
            if b == "#" { return true }
            return a < b
        }
        return sortedKeys.map { ($0, dict[$0] ?? []) }
    }

    private var sortLabel: String {
        switch currentListType {
        case "newest": return "RECENTLY ADDED"
        case "recent": return "RECENTLY PLAYED"
        case "frequent": return "MOST PLAYED"
        default: return "A–Z CATALOG"
        }
    }

    var body: some View {
        let p = appState.palette
        let sections = groupedSections

        ZStack {
            BrushedChassisBackground(palette: p)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        TabDeckHeaderCard(
                            icon: "square.stack.fill",
                            iconTint: p.stripe3,
                            headline: "Albums Catalog",
                            readout: "\(albums.count) ALBUMS · \(sortLabel)",
                            isLit: appState.isServerReachable,
                            statusLabel: appState.isServerReachable ? "ONLINE" : "OFFLINE",
                            palette: p
                        ) { EmptyView() }

                        if currentListType == "alphabeticalByName" {
                            LazyVStack(alignment: .leading, spacing: 18) {
                                ForEach(sections, id: \.letter) { section in
                                    VStack(alignment: .leading, spacing: 10) {
                                        IndexSectionHeader(letter: section.letter, palette: p)
                                            .id(section.letter)

                                        LazyVGrid(columns: columns, spacing: 14) {
                                            ForEach(section.albums) { album in
                                                albumTile(album, palette: p)
                                            }
                                        }
                                    }
                                }
                            }
                        } else {
                            LazyVGrid(columns: columns, spacing: 14) {
                                ForEach(albums) { album in
                                    albumTile(album, palette: p)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 112)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 18)
                        .onChanged { value in
                            if currentListType == "alphabeticalByName" && abs(value.translation.height) > 18 {
                                showScrubber = true
                                hideScrubberTask?.cancel()
                                hideScrubberTask = Task {
                                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                                    if !Task.isCancelled { showScrubber = false }
                                }
                            }
                        }
                )
                .overlay {
                    if currentListType == "alphabeticalByName" {
                        AlphabetIndexScrubber(
                            letters: sections.map(\.letter),
                            isVisible: showScrubber,
                            palette: p
                        ) { letter in
                            proxy.scrollTo(letter, anchor: .top)
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        currentListType = "alphabeticalByName"
                    } label: {
                        if currentListType == "alphabeticalByName" {
                            Label("A–Z", systemImage: "checkmark")
                        } else {
                            Text("A–Z")
                        }
                    }
                    Button {
                        currentListType = "newest"
                    } label: {
                        if currentListType == "newest" {
                            Label("Recently Added", systemImage: "checkmark")
                        } else {
                            Text("Recently Added")
                        }
                    }
                    Button {
                        currentListType = "recent"
                    } label: {
                        if currentListType == "recent" {
                            Label("Recently Played", systemImage: "checkmark")
                        } else {
                            Text("Recently Played")
                        }
                    }
                    Button {
                        currentListType = "frequent"
                    } label: {
                        if currentListType == "frequent" {
                            Label("Most Played", systemImage: "checkmark")
                        } else {
                            Text("Most Played")
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("Sort Albums")
            }
        }
        .overlay { if isLoading && albums.isEmpty { ProgressView().tint(p.marigold) } }
        .task(id: currentListType) { await load() }
        .refreshable { await load() }
        .sheet(isPresented: Binding(get: { playlistTarget != nil }, set: { if !$0 { playlistTarget = nil } })) {
            if let songs = playlistTarget { AddToPlaylistSheet(songs: songs) }
        }
    }

    private func albumTile(_ album: Album, palette p: RetroPalette) -> some View {
        NavigationLink {
            AlbumDetailView(album: album)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        GeometryReader { proxy in
                            CoverArtView(coverArtId: album.coverArt, size: proxy.size.width, cornerRadius: 8)
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(p.lineSoft.opacity(0.7), lineWidth: 0.75))
                        }
                    }
                Text(album.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(p.ink)
                    .lineLimit(1)
                Text(album.artist)
                    .font(.system(size: 12))
                    .foregroundStyle(p.inkMuted)
                    .lineLimit(1)
            }
            .accessibilityHint("\(album.songCount) tracks")
        }
        .buttonStyle(.plain)
        .contextMenu {
            AlbumContextMenuItems(album: album) { songs in
                playlistTarget = songs
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        if let fetched = try? await appState.client.fetchAlbumList(type: currentListType, size: 500) {
            albums = fetched
        } else if albums.isEmpty {
            albums = appState.offlineStore.offlineAlbums(excluding: appState.hiddenDeletedSongIds)
        }
    }
}

// MARK: - Album Detail (Printed Sleeve Hero + Molded Keycaps)

struct AlbumDetailView: View {
    @EnvironmentObject var appState: AppState
    let album: Album

    @State private var songs: [Song] = []
    @State private var isLoading = false
    @State private var playlistTarget: [Song]? = nil

    var body: some View {
        let p = appState.palette
        let totalRuntime = formatTotalRuntime(songs.reduce(0) { $0 + $1.duration })

        ZStack {
            BrushedChassisBackground(palette: p)

            ScrollView {
                VStack(spacing: 16) {
                    CoverArtView(coverArtId: album.coverArt, size: 206, cornerRadius: 8)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(p.lineSoft.opacity(0.7), lineWidth: 0.75))
                        .padding(.top, 10)
                        .contextMenu {
                            AlbumContextMenuItems(album: album) { s in playlistTarget = s }
                        }

                    VStack(spacing: 4) {
                        Text(album.name)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(p.ink)
                            .multilineTextAlignment(.center)
                        Text(album.artist)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(p.marigoldSoft)
                        HStack(spacing: 6) {
                            if let year = album.year, year > 0 {
                                Text("\(String(year)) ·")
                            }
                            Text("\(songs.isEmpty ? album.songCount : songs.count) tracks · \(totalRuntime)")
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(p.inkMuted)
                    }
                    .padding(.horizontal, 18)

                    MoldedPlayShuffleRow(
                        palette: p,
                        onPlay: { appState.player.play(songs: songs, startAt: 0) },
                        onShuffle: { appState.player.play(songs: songs.shuffled(), startAt: 0) }
                    )
                    .padding(.horizontal, 18)

                    if isLoading && songs.isEmpty {
                        ProgressView().tint(p.marigold).padding(.top, 20)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(songs.enumerated()), id: \.offset) { idx, song in
                                let isCurrent = appState.player.currentSong?.id == song.id
                                LibraryTrackRow(
                                    song: song,
                                    onPlay: { appState.player.play(songs: songs, startAt: idx) },
                                    onAdd: { playlistTarget = [song] }
                                )
                                .padding(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 10))
                                .background(isCurrent ? p.key.opacity(0.65) : Color.clear)
                                if idx < songs.count - 1 {
                                    p.lineSoft.opacity(0.55).frame(height: 0.5).padding(.leading, 76)
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 116)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            isLoading = true
            defer { isLoading = false }
            if let (_, fetched) = try? await appState.client.fetchAlbumSongs(albumId: album.id) {
                songs = fetched.filter { !appState.hiddenDeletedSongIds.contains($0.id) }
            } else if songs.isEmpty {
                songs = appState.offlineStore.offlineSongs(forAlbum: album, excluding: appState.hiddenDeletedSongIds)
            }
        }
        .sheet(isPresented: Binding(get: { playlistTarget != nil }, set: { if !$0 { playlistTarget = nil } })) {
            if let s = playlistTarget { AddToPlaylistSheet(songs: s) }
        }
    }
}

// MARK: - Artists & Artist Detail

struct ArtistsLibraryView: View {
    @EnvironmentObject var appState: AppState
    var embedded: Bool = false
    @State private var artists: [Artist] = []
    @State private var isLoading = false
    @State private var showScrubber = false
    @State private var hideScrubberTask: Task<Void, Never>? = nil

    private var groupedSections: [(letter: String, artists: [Artist])] {
        let dict = Dictionary(grouping: artists) { sectionLetter(for: $0.name) }
        let sortedKeys = dict.keys.sorted { a, b in
            if a == "#" { return false }
            if b == "#" { return true }
            return a < b
        }
        return sortedKeys.map { ($0, dict[$0] ?? []) }
    }

    var body: some View {
        let p = appState.palette
        let sections = groupedSections

        ZStack {
            BrushedChassisBackground(palette: p)

            ScrollViewReader { proxy in
                List {
                    TabDeckHeaderCard(
                        icon: "person.2.fill",
                        iconTint: p.stripe2,
                        headline: "Artists Roster",
                        readout: "\(artists.count) ARTISTS · A–Z INDEX",
                        isLit: appState.isServerReachable,
                        statusLabel: appState.isServerReachable ? "ONLINE" : "OFFLINE",
                        palette: p
                    ) { EmptyView() }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))

                    ForEach(sections, id: \.letter) { section in
                        Section {
                            ForEach(section.artists) { artist in
                                NavigationLink {
                                    ArtistDetailView(artist: artist)
                                } label: {
                                    HStack(spacing: 12) {
                                        CoverArtView(coverArtId: artist.coverArt, size: 48, cornerRadius: 6)
                                            .overlay(Circle().strokeBorder(p.line.opacity(0.65), lineWidth: 0.9))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(artist.name)
                                                .font(.body.weight(.semibold))
                                                .foregroundStyle(p.ink)
                                            Text("\(artist.albumCount) ALBUM\(artist.albumCount == 1 ? "" : "S")")
                                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                                .foregroundStyle(p.inkMuted)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                                .listRowBackground(Color.clear)
                                .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                            }
                        } header: {
                            IndexSectionHeader(letter: section.letter, palette: p)
                                .id(section.letter)
                        }
                    }
                }
                .listStyle(.plain)
                .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                .scrollContentBackground(.hidden)
                .background(Color.clear)
                .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 92) }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 18)
                        .onChanged { value in
                            if abs(value.translation.height) > 18 {
                                showScrubber = true
                                hideScrubberTask?.cancel()
                                hideScrubberTask = Task {
                                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                                    if !Task.isCancelled { showScrubber = false }
                                }
                            }
                        }
                )
                .overlay {
                    AlphabetIndexScrubber(
                        letters: sections.map(\.letter),
                        isVisible: showScrubber,
                        palette: p
                    ) { letter in
                        proxy.scrollTo(letter, anchor: .top)
                    }
                }
            }
        }
        .navigationTitle("Artists")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if isLoading && artists.isEmpty { ProgressView().tint(p.marigold) } }
        .task {
            isLoading = true
            defer { isLoading = false }
            if let fetched = try? await appState.client.fetchArtists() {
                artists = fetched
            } else if artists.isEmpty {
                artists = appState.offlineStore.offlineArtists(excluding: appState.hiddenDeletedSongIds)
            }
        }
    }
}

struct ArtistDetailView: View {
    @EnvironmentObject var appState: AppState
    let artist: Artist
    @State private var albums: [Album] = []
    @State private var playlistTarget: [Song]? = nil

    var body: some View {
        let p = appState.palette
        ZStack {
            BrushedChassisBackground(palette: p)

            List {
                TabDeckHeaderCard(
                    icon: "person.wave.2.fill",
                    iconTint: p.stripe2,
                    headline: artist.name,
                    readout: "\(albums.count) ALBUM\(albums.count == 1 ? "" : "S") IN LIBRARY",
                    isLit: appState.isServerReachable,
                    statusLabel: "DISCOGRAPHY",
                    palette: p
                ) { EmptyView() }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))

                Section {
                    ForEach(albums) { album in
                        NavigationLink {
                            AlbumDetailView(album: album)
                        } label: {
                            HStack(spacing: 12) {
                                CoverArtView(coverArtId: album.coverArt, size: 48, cornerRadius: 6)
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(p.lineSoft, lineWidth: 0.5))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(album.name)
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(p.ink)
                                    HStack(spacing: 5) {
                                        if let yr = album.year, yr > 0 {
                                            Text(String(yr))
                                            Text("·")
                                        }
                                        Text("\(album.songCount) TRACKS")
                                    }
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(p.inkMuted)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                        .contextMenu {
                            AlbumContextMenuItems(album: album) { s in playlistTarget = s }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .listRowSeparatorTint(p.lineSoft.opacity(0.5))
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 92) }
        }
        .navigationTitle(artist.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let fetched = try? await appState.client.fetchArtistAlbums(artistId: artist.id) {
                albums = fetched
            } else if albums.isEmpty {
                albums = appState.offlineStore.offlineAlbums(forArtist: artist, excluding: appState.hiddenDeletedSongIds)
            }
        }
        .sheet(isPresented: Binding(get: { playlistTarget != nil }, set: { if !$0 { playlistTarget = nil } })) {
            if let s = playlistTarget { AddToPlaylistSheet(songs: s) }
        }
    }
}

// MARK: - Playlists & Playlist Detail

struct PlaylistsLibraryView: View {
    @EnvironmentObject var appState: AppState
    @State private var showingNewAlert = false
    @State private var newName = ""

    var body: some View {
        let p = appState.palette
        ZStack {
            BrushedChassisBackground(palette: p)

            List {
                TabDeckHeaderCard(
                    icon: "music.note.list",
                    iconTint: p.stripe1,
                    headline: "Tape Mixes & Playlists",
                    readout: "\(appState.playlists.count) PLAYLIST\(appState.playlists.count == 1 ? "" : "S")",
                    isLit: appState.isServerReachable,
                    statusLabel: appState.isServerReachable ? "ONLINE" : "CACHED",
                    palette: p
                ) { EmptyView() }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))

                Section {
                    ForEach(appState.playlists) { playlist in
                        NavigationLink {
                            PlaylistDetailView(playlist: playlist)
                        } label: {
                            HStack(spacing: 12) {
                                CoverArtView(coverArtId: playlist.coverArt, size: 48, cornerRadius: 6)
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(p.lineSoft, lineWidth: 0.5))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(playlist.name)
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(p.ink)
                                        .lineLimit(1)
                                    Text("\(playlist.songCount) TRACKS · \(formatTotalRuntime(playlist.duration))")
                                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(p.inkMuted)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .listRowBackground(Color.clear)
                        .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                    }
                }
            }
            .listStyle(.plain)
            .listRowSeparatorTint(p.lineSoft.opacity(0.5))
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 92) }
        }
        .navigationTitle("Playlists")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingNewAlert = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .alert("New Playlist", isPresented: $showingNewAlert) {
            TextField("Playlist name", text: $newName)
            Button("Cancel", role: .cancel) { newName = "" }
            Button("Create") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                newName = ""
                guard !name.isEmpty else { return }
                Task {
                    try? await appState.client.createPlaylist(name: name)
                    await appState.refreshPlaylists()
                }
            }
        }
        .task { await appState.refreshPlaylists() }
        .refreshable { await appState.refreshPlaylists() }
    }
}

struct PlaylistDetailView: View {
    @EnvironmentObject var appState: AppState
    let playlist: Playlist
    @State private var songs: [Song] = []
    @State private var playlistTarget: [Song]? = nil
    @State private var isRemovingSong = false

    var body: some View {
        let p = appState.palette
        let runtime = formatTotalRuntime(songs.reduce(0) { $0 + $1.duration })

        ZStack {
            BrushedChassisBackground(palette: p)

            List {
                TabDeckHeaderCard(
                    icon: "music.note.list",
                    iconTint: p.stripe1,
                    headline: playlist.name,
                    readout: "\(songs.count) TRACKS · \(runtime)",
                    isLit: !songs.isEmpty,
                    statusLabel: "PLAYLIST",
                    palette: p
                ) {
                    if !songs.isEmpty {
                        MoldedPlayShuffleRow(
                            palette: p,
                            onPlay: { appState.player.play(songs: songs, startAt: 0) },
                            onShuffle: { appState.player.play(songs: songs.shuffled(), startAt: 0) }
                        )
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 6, trailing: 16))

                Section {
                    ForEach(Array(songs.enumerated()), id: \.offset) { idx, song in
                        LibraryTrackRow(
                            song: song,
                            onPlay: { appState.player.play(songs: songs, startAt: idx) },
                            onAdd: { playlistTarget = [song] }
                        )
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                removeSong(at: idx)
                            } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .listRowSeparatorTint(p.lineSoft.opacity(0.5))
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 92) }
        }
        .navigationTitle(playlist.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let cached = appState.offlineStore.loadCachedPlaylistSongs(playlistId: playlist.id)
                .filter { !appState.hiddenDeletedSongIds.contains($0.id) }
            if !cached.isEmpty && songs.isEmpty {
                songs = cached
            }
            if let fetched = try? await appState.client.fetchPlaylistSongs(playlistId: playlist.id) {
                songs = fetched.filter { !appState.hiddenDeletedSongIds.contains($0.id) }
                appState.offlineStore.saveCachedPlaylistSongs(fetched, playlistId: playlist.id)
            }
        }
        .sheet(isPresented: Binding(get: { playlistTarget != nil }, set: { if !$0 { playlistTarget = nil } })) {
            if let s = playlistTarget { AddToPlaylistSheet(songs: s) }
        }
    }

    private func removeSong(at index: Int) {
        guard !isRemovingSong, songs.indices.contains(index) else { return }
        isRemovingSong = true
        let removed = songs.remove(at: index)
        Task {
            defer { isRemovingSong = false }
            do {
                try await appState.client.removeSongFromPlaylist(playlistId: playlist.id, songIndex: index)
                appState.offlineStore.saveCachedPlaylistSongs(songs, playlistId: playlist.id)
                await appState.refreshPlaylists()
                appState.showToast("Removed from \(playlist.name)")
            } catch {
                songs.insert(removed, at: min(index, songs.count))
                appState.showToast("Could not remove from playlist")
            }
        }
    }
}

// MARK: - New Music (Auto-populated from Today's Picks / LemonWire downloads)

struct NewMusicLibraryView: View {
    @EnvironmentObject var appState: AppState
    @State private var matchedSongsByKey: [String: Song] = [:]
    @State private var newestAlbums: [Album] = []
    @State private var isLoading = false
    @State private var playlistTarget: [Song]? = nil

    var body: some View {
        let p = appState.palette
        let entries = appState.newMusicEntries
        let playable = entries.compactMap { matchedSongsByKey[$0.id] }

        ZStack {
            BrushedChassisBackground(palette: p)

            List {
                TabDeckHeaderCard(
                    icon: "sparkles",
                    iconTint: p.stripe1,
                    headline: "New Arrivals",
                    readout: "\(entries.count) REQUESTED · \(playable.count) READY · \(appState.newMusicRetentionDays)D WINDOW",
                    isLit: !playable.isEmpty,
                    statusLabel: "\(appState.newMusicRetentionDays)D LOG",
                    palette: p
                ) {
                    if !playable.isEmpty {
                        MoldedPlayShuffleRow(
                            palette: p,
                            onPlay: { appState.player.play(songs: playable, startAt: 0) },
                            onShuffle: { appState.player.play(songs: playable.shuffled(), startAt: 0) }
                        )
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 6, trailing: 16))

                Section {
                    if entries.isEmpty {
                        Text("Songs you download from Today's Picks or Search LemonWire automatically appear here for \(appState.newMusicRetentionDays) days.")
                            .font(.subheadline)
                            .foregroundStyle(p.inkMuted)
                            .padding(.vertical, 6)
                            .listRowBackground(Color.clear)
                            .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                    } else {
                        ForEach(entries) { entry in
                            let matched = matchedSongsByKey[entry.id]
                            Group {
                                if let song = matched {
                                    LibraryTrackRow(
                                        song: song,
                                        onPlay: {
                                            let idx = playable.firstIndex(of: song) ?? 0
                                            appState.player.play(songs: playable, startAt: idx)
                                        },
                                        onAdd: { playlistTarget = [song] }
                                    )
                                } else {
                                    pendingTrack(title: entry.title, artist: entry.artist, artwork: entry.artworkUrl, palette: p) {
                                        appState.removeNewMusicEntry(id: entry.id)
                                    }
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    appState.removeNewMusicEntry(id: entry.id)
                                } label: {
                                    Label("Dismiss", systemImage: "trash")
                                }
                            }
                        }
                    }
                } header: {
                    IndexSectionHeader(letter: "DOWNLOADED PICKS (\(appState.newMusicRetentionDays)D)", palette: p)
                }

                if !newestAlbums.isEmpty {
                    Section {
                        ForEach(newestAlbums) { album in
                            NavigationLink {
                                AlbumDetailView(album: album)
                            } label: {
                                HStack(spacing: 12) {
                                    CoverArtView(coverArtId: album.coverArt, size: 48, cornerRadius: 6)
                                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(p.lineSoft, lineWidth: 0.5))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(album.name)
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(p.ink)
                                            .lineLimit(1)
                                        Text(album.artist)
                                            .font(.caption)
                                            .foregroundStyle(p.marigoldSoft)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .listRowBackground(Color.clear)
                            .listRowSeparatorTint(p.lineSoft.opacity(0.5))
                            .contextMenu {
                                AlbumContextMenuItems(album: album) { s in playlistTarget = s }
                            }
                        }
                    } header: {
                        IndexSectionHeader(letter: "RECENTLY ADDED ALBUMS", palette: p)
                    }
                }
            }
            .listStyle(.plain)
            .listRowSeparatorTint(p.lineSoft.opacity(0.5))
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 92) }
        }
        .navigationTitle("New Music")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        appState.newMusicRetentionDays = 30
                    } label: {
                        Label("Keep for 30 Days", systemImage: appState.newMusicRetentionDays == 30 ? "checkmark" : "")
                    }
                    Button {
                        appState.newMusicRetentionDays = 60
                    } label: {
                        Label("Keep for 60 Days", systemImage: appState.newMusicRetentionDays == 60 ? "checkmark" : "")
                    }
                } label: {
                    Text("\(appState.newMusicRetentionDays)d")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(p.stripe1)
                }
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: Binding(get: { playlistTarget != nil }, set: { if !$0 { playlistTarget = nil } })) {
            if let s = playlistTarget { AddToPlaylistSheet(songs: s) }
        }
    }

    private func pendingTrack(title: String, artist: String, artwork: String?, palette p: RetroPalette, dismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Button {
                appState.showToast("Still downloading / indexing in Navidrome…")
            } label: {
                HStack(spacing: 12) {
                    AsyncImage(url: artwork.flatMap { URL(string: $0) }) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            CoverArtView(coverArtId: nil, size: 48, cornerRadius: 6)
                        }
                    }
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(p.lineSoft, lineWidth: 0.5))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(p.ink)
                        Text("\(artist) · Syncing to library…").font(.system(size: 13)).foregroundStyle(p.marigoldSoft)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 6)
                    VintageIndicatorLamp(isLit: false, palette: p, size: 5)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Menu {
                Button(role: .destructive, action: dismiss) { Label("Dismiss", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(p.inkMuted)
                    .frame(width: 34, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("More options for \(title)")
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 10))
        .listRowBackground(Color.clear)
        .listRowSeparatorTint(p.lineSoft.opacity(0.5))
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        appState.pruneExpiredNewMusic()

        async let albumsTask = appState.client.fetchAlbumList(type: "newest", size: 24)
        async let songsTask = appState.client.fetchAllLibrarySongs(limit: 5000)

        if let albums = try? await albumsTask {
            newestAlbums = albums
        }

        let candidateSongs: [Song]
        if let fetched = try? await songsTask {
            candidateSongs = fetched
        } else {
            candidateSongs = appState.offlineStore.offlineAllSongs(excluding: appState.hiddenDeletedSongIds)
        }

        var lookup: [String: Song] = [:]
        for song in candidateSongs {
            let key = TrackMatcher.normalizedKey(title: song.title, artist: song.artist)
            if lookup[key] == nil {
                lookup[key] = song
            }
        }

        var map: [String: Song] = [:]
        for entry in appState.newMusicEntries {
            let key = TrackMatcher.normalizedKey(title: entry.title, artist: entry.artist)
            if let matched = lookup[key] ?? candidateSongs.first(where: {
                TrackMatcher.matches(
                    titleA: entry.title,
                    artistA: entry.artist,
                    titleB: $0.title,
                    artistB: $0.artist
                )
            }) {
                map[entry.id] = matched
            }
        }
        matchedSongsByKey = map
    }
}
