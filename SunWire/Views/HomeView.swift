import SwiftUI

private struct ScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct HomeView: View {
    @EnvironmentObject var appState: AppState

    // Deliberate pull-down search bar state
    @State private var isSearchVisible = false
    @State private var searchQuery = ""
    @State private var searchScope: SearchScope = .library
    @FocusState private var isSearchFocused: Bool
    @State private var scrollTopY: CGFloat = 0
    @State private var dragStartedAtTop = false
    @State private var isTrackingDrag = false
    @State private var pullThresholdReached = false

    @State private var showNowPlaying = false
    @State private var showUpNext = false
    @State private var showResetRedownloadAlert = false
    @State private var showListeningStats = false
    @State private var homePlaylistTarget: [Song]? = nil

    private var isSearchActive: Bool {
        isSearchFocused || !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let p = appState.palette

        ZStack(alignment: .bottom) {
            NavigationStack {
                ZStack {
                    BrushedChassisBackground(palette: p)

                    VStack(spacing: 0) {
                        topHeader(palette: p)
                        RetroStripeBar(palette: p)

                        if appState.isWheelMode {
                            IPodWheelView()
                                .transition(.opacity.combined(with: .scale(scale: 0.97)))
                        } else {
                            mainScrollView(palette: p)
                                .transition(.opacity)
                        }
                    }
                }
                .navigationBarHidden(true)
            }

            // Persistent Bottom Hardware Mini-Player across ALL pages
            if !appState.isWheelMode {
                hardwareMiniPlayer(palette: p)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }

            // Subtle feedback toast
            if let toast = appState.toastMessage {
                VStack {
                    Text(toast)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(p.accentInk)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(p.playKey, in: Capsule())
                        .overlay(Capsule().strokeBorder(p.line.opacity(0.6), lineWidth: 1))
                        .shadow(color: .black.opacity(0.32), radius: 8, y: 4)
                        .padding(.top, 58)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView()
        }
        .sheet(isPresented: $showUpNext) {
            if appState.player.currentPodcast != nil { PodcastLibrarySheet() }
            else { QueueSheetView() }
        }
        .sheet(isPresented: $showListeningStats) {
            ListeningStatsSheet()
        }
        .sheet(isPresented: Binding(get: { homePlaylistTarget != nil }, set: { if !$0 { homePlaylistTarget = nil } })) {
            if let songs = homePlaylistTarget { AddToPlaylistSheet(songs: songs) }
        }
        .alert("Delete & Re-download Entire Library?", isPresented: $showResetRedownloadAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Delete & Re-download", role: .destructive) {
                appState.offlineStore.resetAndRedownloadEntireLibrary(using: appState.client)
                appState.showToast("Wiped downloads — re-downloading everything…")
            }
        } message: {
            Text("This deletes all downloaded songs, album art, and lyrics on this iPhone, then re-downloads your entire library fresh.")
        }
    }

    // MARK: - Top Header

    private func topHeader(palette p: RetroPalette) -> some View {
        HStack(spacing: 10) {
            Menu {
                Button {
                    appState.isDarkMode.toggle()
                } label: {
                    Label(appState.isDarkMode ? "Switch to Cream Mode" : "Switch to Dark Mode",
                          systemImage: appState.isDarkMode ? "sun.max" : "moon.fill")
                }

                Button {
                    if appState.discoverCache.cachedPoolCount > 0 {
                        appState.discoverCache.cyclePicksNow()
                    } else {
                        Task {
                            await appState.discoverCache.ensureSevenDaysCached(
                                using: appState.client, catalog: appState.lemonWire, forceTodayRefresh: true)
                        }
                    }
                } label: {
                    Label("Refresh Today's Picks", systemImage: "arrow.clockwise")
                }

                Button {
                    if appState.offlineStore.isDownloadingLibrary {
                        appState.offlineStore.cancelLibraryDownload()
                        appState.showToast("Stopped Offline Download")
                    } else if appState.offlineStore.hasLowDiskSpaceForLibraryDownload {
                        appState.showToast("Low storage (<500 MB free) — free up space first")
                    } else {
                        appState.offlineStore.downloadEntireLibrary(using: appState.client)
                        appState.showToast("Downloading Library Offline…")
                    }
                } label: {
                    Label(
                        appState.offlineStore.isDownloadingLibrary ? "Stop Offline Download" : "Download Library Offline",
                        systemImage: "arrow.down.circle"
                    )
                }

                if !appState.offlineStore.isDownloadingLibrary && !appState.offlineStore.downloadedSongs.isEmpty {
                    Button {
                        showResetRedownloadAlert = true
                    } label: {
                        Label("Delete & Re-download All", systemImage: "arrow.triangle.2.circlepath")
                    }
                }

                Button {
                    showListeningStats = true
                } label: {
                    Label("Listening Stats", systemImage: "chart.bar.xaxis")
                }

                Divider()

                Button(role: .destructive) {
                    appState.signOut()
                } label: {
                    Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                }
            } label: {
                HStack(spacing: 9) {
                    Image("LemonWireLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    Text("LemonWire")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(p.ink)

                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(p.inkMuted)
                }
            }

            Spacer()

            if !appState.isWheelMode {
                Button {
                    if isSearchVisible || isSearchActive {
                        dismissSearch()
                    } else {
                        openSearch(focusKeyboard: true)
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle((isSearchVisible || isSearchActive) ? p.marigold : p.ink)
                        .frame(width: 36, height: 36)
                        .background(p.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    (isSearchVisible || isSearchActive) ? p.marigold.opacity(0.8) : p.line.opacity(0.75),
                                    lineWidth: 1
                                )
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search")
            }

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if appState.isWheelMode {
                    appState.exitWheelMode()
                } else {
                    appState.enterWheelMode(startInNowPlaying: false)
                }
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
                            .strokeBorder(
                                appState.isWheelMode ? p.ledActive.opacity(0.7) : p.line.opacity(0.75),
                                lineWidth: 1
                            )
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Toggle iPod Wheel Mode")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    // MARK: - Main Scroll View with Deliberate Top-Only Pull-Down Search

    private func mainScrollView(palette p: RetroPalette) -> some View {
        let searchPullThreshold: CGFloat = 280

        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if isSearchVisible || isSearchActive {
                    searchBarSection(palette: p)
                        .padding(.horizontal, 18)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if !appState.isServerReachable {
                    offlineBanner(palette: p)
                }

                if isSearchActive {
                    SearchResultsView(scope: searchScope, query: searchQuery) { selected in
                        searchQuery = selected
                        isSearchFocused = true
                    }
                    .padding(.horizontal, 18)
                } else {
                    libraryDeckSection(palette: p)
                    spokenShelf(palette: p)
                    todaysPicksSection(palette: p)
                    PodcastSuggestions(engine: appState.podcastRecommendations)
                }
            }
            .padding(.top, 10)
            .padding(.bottom, 110)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(
                        key: ScrollOffsetKey.self,
                        value: geo.frame(in: .named("homeScroll")).minY
                    )
                }
            )
        }
        .scrollBounceBehavior(.always)
        .coordinateSpace(name: "homeScroll")
        .onPreferenceChange(ScrollOffsetKey.self) { y in
            scrollTopY = y
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 32, coordinateSpace: .global)
                .onChanged { value in
                    if !isTrackingDrag {
                        isTrackingDrag = true
                        pullThresholdReached = false
                        // Strict top-of-page gate: only eligible if resting right at the top
                        dragStartedAtTop = (scrollTopY >= -2)
                    }

                    guard dragStartedAtTop else {
                        pullThresholdReached = false
                        return
                    }

                    let dy = value.translation.height
                    let dx = abs(value.translation.width)
                    // Require a strict downward vertical drag in global screen points (unaffected by scroll bounce)
                    guard dy > 45 && dy > dx * 2.6 else {
                        pullThresholdReached = false
                        return
                    }

                    // Only allow pull-to-dismiss if search is visible AND the query is empty
                    if isSearchVisible && !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        pullThresholdReached = false
                        return
                    }

                    let crossed = (dy >= searchPullThreshold)
                    if crossed && !pullThresholdReached {
                        pullThresholdReached = true
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    } else if !crossed && pullThresholdReached {
                        pullThresholdReached = false
                    }
                }
                .onEnded { _ in
                    let shouldToggle = dragStartedAtTop && pullThresholdReached
                    isTrackingDrag = false
                    dragStartedAtTop = false
                    pullThresholdReached = false

                    guard shouldToggle else { return }
                    if isSearchVisible {
                        if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            dismissSearch()
                        }
                    } else {
                        openSearch(focusKeyboard: true)
                    }
                }
        )
    }

    private func searchBarSection(palette p: RetroPalette) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(p.marigoldSoft)

                TextField(
                    searchScope == .library ? "Search your library…" : "Songs, albums or playlists…",
                    text: $searchQuery
                )
                .focused($isSearchFocused)
                .submitLabel(.search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(p.ink)

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(p.inkMuted)
                    }
                    .buttonStyle(.plain)
                }

                Button("Done") {
                    if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        dismissSearch()
                    } else {
                        isSearchFocused = false
                    }
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(p.marigold)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(p.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(p.line, lineWidth: 1)
            )

            if isSearchActive {
                HStack(spacing: 4) {
                    ForEach(SearchScope.allCases, id: \.self) { scope in
                        let selected = searchScope == scope
                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                searchScope = scope
                            }
                        } label: {
                            Text(scope.rawValue)
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(
                                    selected
                                    ? (scope == .library ? p.key : p.playKey)
                                    : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                                )
                                .foregroundStyle(selected ? (scope == .library ? p.ink : p.accentInk) : p.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(p.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(p.line, lineWidth: 1)
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func openSearch(focusKeyboard: Bool) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            isSearchVisible = true
        }
        if focusKeyboard {
            isSearchFocused = true
        }
    }

    private func dismissSearch() {
        isSearchFocused = false
        searchQuery = ""
        appState.player.stopSample()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            isSearchVisible = false
        }
    }

    // MARK: - Offline Banner

    private func offlineBanner(palette p: RetroPalette) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "wifi.slash")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(p.coral)

            VStack(alignment: .leading, spacing: 2) {
                Text("Can't reach Navidrome — start Tailscale")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(p.ink)
                Text(appState.offlineStore.downloadedSongs.isEmpty
                     ? "No offline songs saved yet"
                     : "Showing \(appState.offlineStore.downloadedSongs.count) downloaded songs")
                    .font(.caption2)
                    .foregroundStyle(p.inkMuted)
            }

            Spacer(minLength: 6)

            Button {
                Task {
                    await appState.checkServerReachability()
                    if appState.isServerReachable {
                        await appState.bootstrapLibrary()
                        appState.showToast("Connected to Navidrome")
                    } else {
                        appState.showToast("Still unreachable — check Tailscale")
                    }
                }
            } label: {
                Group {
                    if appState.isCheckingReachability {
                        ProgressView()
                            .scaleEffect(0.75)
                            .tint(p.ink)
                    } else {
                        Text("Retry")
                            .font(.caption.weight(.bold))
                    }
                }
                .foregroundStyle(p.ink)
                .frame(minWidth: 48)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(p.key, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(p.line, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(appState.isCheckingReachability)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(p.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(p.coral.opacity(0.45), lineWidth: 1)
        )
        .padding(.horizontal, 18)
    }

    // MARK: - Today's Picks

    private func todaysPicksSection(palette p: RetroPalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                NavigationLink {
                    MusicDiscoveryView()
                } label: {
                    HStack(spacing: 6) {
                        Text("Discover Music").font(.title3.bold())
                        Image(systemName: "chevron.right").font(.subheadline.bold()).foregroundStyle(p.inkMuted)
                    }
                    .foregroundStyle(p.ink)
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                Spacer()
                if appState.discoverCache.cachedPoolCount > 1 {
                    Button { appState.discoverCache.cyclePicksNow() } label: {
                        Image(systemName: "shuffle").frame(width: 44, height: 44)
                    }
                    .foregroundStyle(p.ink)
                    .accessibilityLabel("Shuffle today's picks")
                }
            }
            .padding(.horizontal, 18)

            if appState.discoverCache.todaysPlaylists.isEmpty {
                if appState.discoverCache.isRefreshing {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(0..<4, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(p.card)
                                    .frame(width: 160, height: 160)
                                    .overlay(ProgressView().tint(p.marigold))
                            }
                        }
                        .padding(.horizontal, 18)
                    }
                } else {
                    VStack(spacing: 8) {
                        Text("Today's Picks unavailable")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(p.ink)
                        Text("Connect to the internet to generate new picks")
                            .font(.caption)
                            .foregroundStyle(p.inkMuted)
                            .multilineTextAlignment(.center)
                        Button {
                            Task {
                                await appState.discoverCache.ensureSevenDaysCached(
                                    using: appState.client,
                                    catalog: appState.lemonWire,
                                    forceTodayRefresh: true
                                )
                            }
                        } label: {
                            Text("Retry")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(p.accentInk)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 8)
                                .background(p.playKey, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .padding(.horizontal, 18)
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(appState.discoverCache.todaysPlaylists) { playlist in
                            NavigationLink {
                                DiscoverPlaylistDetailView(playlist: playlist)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    MixCover(mix: playlist, side: 160)
                                    Text(playlist.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(p.ink)
                                        .lineLimit(2, reservesSpace: true)
                                    Text(playlist.artistLine)
                                        .font(.caption)
                                        .foregroundStyle(p.inkMuted)
                                        .lineLimit(1)
                                }
                                .frame(width: 160, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                }
            }
        }
    }

    // MARK: - Podcasts and audiobooks

    @ViewBuilder
    private func spokenShelf(palette p: RetroPalette) -> some View {
        let store = appState.podcastStore
        let episodes = store.subscriptions.compactMap { show in
            store.catalog[show.feedKey]?.filter { !store.played("ext:" + $0.id) }
                .max { ($0.publishedAt ?? .distantPast) < ($1.publishedAt ?? .distantPast) }
        }.sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
        let books = appState.homeBooks
        let count = min(8, max(episodes.count, books.count))
        if count > 0 {
            VStack(alignment: .leading, spacing: 10) {
                Text(books.isEmpty ? "New Episodes" : (episodes.isEmpty ? "Audiobooks" : "Episodes & Audiobooks"))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(p.ink)
                    .padding(.horizontal, 18)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(0..<count, id: \.self) { i in
                            if i < episodes.count {
                                let episode = episodes[i]
                                let fallback = store.subscriptions.first { $0.feedKey == episode.feedKey }?.artworkURL
                                Button {
                                    if appState.player.currentSong?.id == "ext:" + episode.id {
                                        appState.player.togglePlayPause()
                                    } else {
                                        appState.player.playPodcast(episode)
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        PodcastCover(url: episode.artworkUrl.flatMap { URL(string: $0) } ?? fallback,
                                                     side: 148, cornerRadius: 12)
                                        shelfCaption(episode.title, detail: episode.showTitle, icon: "waveform", palette: p)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                            if i < books.count {
                                let book = books[i]
                                NavigationLink {
                                    AlbumDetailView(album: book)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        CoverArtView(coverArtId: book.coverArt, size: 148, cornerRadius: 12)
                                        shelfCaption(book.name, detail: book.artist, icon: "book.closed.fill", palette: p)
                                    }
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    AlbumContextMenuItems(album: book) { homePlaylistTarget = $0 }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                }
            }
        }
    }

    private func shelfCaption(_ title: String, detail: String, icon: String, palette p: RetroPalette) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(detail, systemImage: icon)
                .font(.caption.weight(.semibold)).foregroundStyle(p.marigold).lineLimit(1)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(p.ink).lineLimit(2, reservesSpace: true)
        }
        .frame(width: 148, alignment: .leading)
    }

    // MARK: - Library

    private func libraryDeckSection(palette p: RetroPalette) -> some View {
        let store = appState.offlineStore
        let downloads = store.isDownloadingLibrary
            ? "\(store.libraryCompletedCount)/\(store.libraryTotalCount) syncing…"
            : "\(store.downloadedSongs.count) songs · \(store.formattedDownloadedSize)"
        let shows = appState.podcastStore.subscriptions.count
        let newMusic = appState.newMusicEntries.count

        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("Library")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(p.ink)
                Spacer()
                VintageIndicatorLamp(isLit: appState.isServerReachable, palette: p, size: 5)
                Text(appState.isServerReachable ? "SYNCED" : "OFFLINE")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(p.inkMuted)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 6)

            libraryDeckKey(title: "Songs", meta: "Artists · Albums", icon: "music.note", tint: p.marigold, palette: p) {
                SongsLibraryView(title: "Songs", mode: .allLibrary)
            }
            libraryDeckKey(title: "Playlists", meta: "\(appState.playlists.count)", icon: "music.note.list", tint: p.marigold, palette: p) {
                PlaylistsLibraryView()
            }
            libraryDeckKey(title: "Favorites", meta: "", icon: "heart.fill", tint: p.coral, palette: p) {
                SongsLibraryView(title: "Favorites", mode: .favorites)
            }
            libraryDeckKey(title: "Downloaded", meta: downloads, icon: "arrow.down.circle.fill", tint: p.green, palette: p) {
                SongsLibraryView(title: "Downloaded", mode: .downloaded)
            }
            libraryDeckKey(title: "New Music", meta: newMusic == 0 ? "" : String(newMusic), icon: "sparkles", tint: p.marigold, palette: p) {
                NewMusicLibraryView()
            }
            libraryDeckKey(title: "Podcasts", meta: shows == 0 ? "" : String(shows), icon: "mic.fill", tint: p.marigoldSoft, palette: p) {
                PodcastsLibraryView()
            }
            libraryDeckKey(title: "Audiobooks", meta: "", icon: "book.closed.fill", tint: p.marigoldSoft, palette: p, divider: false) {
                AudiobooksLibraryView()
            }
        }
    }

    private func libraryDeckKey<Destination: View>(
        title: String,
        meta: String,
        icon: String,
        tint: Color,
        palette p: RetroPalette,
        divider: Bool = true,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundStyle(tint)
                    .frame(width: 24)
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(p.ink)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                Text(meta)
                    .font(.system(size: 12))
                    .foregroundStyle(p.inkMuted)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.inkMuted.opacity(0.6))
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            if divider {
                p.lineSoft.opacity(0.55).frame(height: 0.5).padding(.leading, 54)
            }
        }
    }

    // MARK: - Persistent Bottom Hardware Mini-Player

    private func hardwareMiniPlayer(palette p: RetroPalette) -> some View {
        let player = appState.player
        let duration = player.duration.isFinite ? max(1, player.duration) : 1
        let progress = player.currentTime.isFinite ? min(1, max(0, player.currentTime / duration)) : 0
        return HStack(spacing: 2) {
            Button {
                showNowPlaying = true
            } label: {
                HStack(spacing: 10) {
                    CoverArtView(coverArtId: player.currentSong?.coverArt, size: 40, cornerRadius: 8)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.currentSong?.title ?? "Not Playing")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color(hex: 0xFFF0D5))
                            .lineLimit(1)
                        Text(player.currentSong?.artist ?? "Pick a track to play")
                            .font(.caption)
                            .foregroundStyle(Color(hex: 0xBCAFA3))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 0) {
                Button {
                    player.previous()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(hex: 0xFFF0D5).opacity(0.85))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Previous track")

                Button {
                    player.togglePlayPause()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(p.accentInk)
                }
                .buttonStyle(
                    MoldedKeycapButtonStyle(
                        fill: p.playKey,
                        border: p.line,
                        cornerRadius: 8,
                        width: 44,
                        height: 44
                    )
                )

                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

                Button {
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(hex: 0xFFF0D5).opacity(0.85))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Next track")

                Button { showUpNext = true } label: {
                    Image(systemName: "list.bullet")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color(hex: 0xFFF0D5))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Up Next")
                .accessibilityValue(player.currentPodcast == nil
                    ? "\(max(0, player.queue.count - player.currentIndex - 1)) songs"
                    : "\(appState.podcastStore.upcoming.count) episodes")
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(p.miniPlayer, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .topLeading) {
            GeometryReader { geometry in
                p.marigold
                    .frame(width: geometry.size.width * progress, height: 2)
            }
            .frame(height: 2)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(p.line, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.32), radius: 12, y: 6)
    }
}

private struct PodcastSuggestions: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject var engine: PodcastRecommendationEngine
    @State private var editing = false
    @State private var keywords = ""

    var body: some View {
        let p = app.palette
        let shows = engine.visibleRecommendations(excluding: app.podcastStore.subscriptions)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Podcasts for You").font(.system(size: 20, weight: .bold)).foregroundStyle(p.ink)
                Spacer()
                if engine.isScanning {
                    ProgressView().tint(p.marigold)
                } else if shows.count > 6 {
                    Button { engine.shuffleCachedRecommendations() } label: {
                        Image(systemName: "shuffle").frame(width: 36, height: 36)
                    }.accessibilityLabel("Shuffle podcasts")
                }
                Button("Interests") { editing = true }.font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(p.marigold)
            .padding(.horizontal, 18)
            if shows.isEmpty {
                Text(engine.isScanning ? "Finding shows…" : "Choose topics or add a keyword to find shows.")
                    .font(.subheadline).foregroundStyle(p.inkMuted).padding(.horizontal, 18)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(shows.prefix(12)) { rec in
                            NavigationLink {
                                PodcastShowDetailView(show: rec.show, store: app.podcastStore, p: p)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    PodcastCover(url: rec.show.artworkURL, side: 148, cornerRadius: 12)
                                    Text(rec.show.title).font(.subheadline.weight(.semibold))
                                        .foregroundStyle(p.ink).lineLimit(2, reservesSpace: true)
                                    Text(rec.reasonLine).font(.caption).foregroundStyle(p.inkMuted).lineLimit(2)
                                }
                                .frame(width: 148, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Not interested", systemImage: "hand.thumbsdown") { engine.dismiss(rec) }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                }
            }
        }
        .sheet(isPresented: $editing) { preferences }
    }

    private var preferences: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        TextField("Keywords, separated by commas", text: $keywords)
                            .onSubmit(addKeywords)
                        Button("Add", action: addKeywords).disabled(keywords.isEmpty)
                    }
                    ForEach(engine.customTriggers, id: \.self) { term in
                        HStack {
                            Text(term)
                            Spacer()
                            Button("Remove") { engine.removeCustomTrigger(term) }
                        }
                    }
                } header: { Text("Your keywords") }
                Section {
                    ForEach(PodcastRecommendationEngine.defaultPacks) { pack in
                        Toggle(isOn: Binding(get: { engine.isPackEnabled(pack.id) },
                                             set: { _ in engine.togglePack(pack.id) })) {
                            Label(pack.name, systemImage: pack.icon)
                        }
                    }
                } header: { Text("\(engine.totalActiveTriggerCount) active keywords") }
                Section {
                    Button(engine.isScanning ? "Finding shows…" : "Find shows now") {
                        addKeywords()
                        Task {
                            await engine.scanIfDue(using: app.podcastStore, audiobooks: app.homeBooks, force: true)
                        }
                    }
                    .disabled(engine.isScanning)
                    if !engine.lastScanSummary.isEmpty {
                        Text(engine.lastScanSummary).font(.caption)
                    }
                } footer: {
                    Text("Every 12 hours while active, LemonWire searches Apple Podcasts using selected topics, your keywords, and terms from followed shows and library audiobooks.")
                }
            }
            .navigationTitle("Podcast Interests")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { addKeywords(); editing = false } }
        }
    }

    private func addKeywords() {
        engine.addCustomTriggers(rawInput: keywords)
        keywords = ""
    }
}
