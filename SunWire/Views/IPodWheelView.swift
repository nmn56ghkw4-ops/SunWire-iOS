import SwiftUI
import UIKit
import CoreHaptics

@MainActor
private final class WheelHapticEngine: ObservableObject {
    private var engine: CHHapticEngine?
    private let heavyFallback = UIImpactFeedbackGenerator(style: .heavy)

    init() {
        prepare()
    }

    func prepare() {
        heavyFallback.prepare()
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        if engine == nil {
            do {
                let eng = try CHHapticEngine()
                eng.isAutoShutdownEnabled = true
                eng.stoppedHandler = { [weak self] _ in
                    Task { @MainActor in self?.engine = nil }
                }
                eng.resetHandler = { [weak self] in
                    Task { @MainActor in try? self?.engine?.start() }
                }
                engine = eng
            } catch {
                engine = nil
            }
        }
        try? engine?.start()
    }

    /// Strong, slightly longer tactile mechanical detent click for every iPod wheel step.
    func playWheelClick() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            heavyFallback.impactOccurred(intensity: 1.0)
            heavyFallback.prepare()
            return
        }
        if engine == nil { prepare() }
        guard let engine else {
            heavyFallback.impactOccurred(intensity: 1.0)
            heavyFallback.prepare()
            return
        }
        do {
            try engine.start()
            // Strong punchy initial detent + short 38ms full-strength tactile tail
            let punch = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.85)
                ],
                relativeTime: 0
            )
            let body = CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.92),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.50)
                ],
                relativeTime: 0.004,
                duration: 0.038
            )
            let pattern = try CHHapticPattern(events: [punch, body], parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            heavyFallback.impactOccurred(intensity: 1.0)
            heavyFallback.prepare()
        }
    }

    func playButtonPress() {
        heavyFallback.impactOccurred(intensity: 1.0)
        heavyFallback.prepare()
    }
}

private enum WheelScreen: Equatable {
    case root
    case albums(title: String, items: [Album])
    case songs(title: String, items: [Song])
    case playlists(items: [Playlist])
    case artists(items: [Artist])
    case nowPlaying
}

struct IPodWheelView: View {
    @EnvironmentObject var appState: AppState

    @State private var stack: [WheelScreen] = [.root]
    @State private var selectedIndex: Int = 0
    @State private var isLoading = false

    // Loose directional wheel drag state
    @State private var lastAngle: Double? = nil
    @State private var angleAccumulator: Double = 0
    private let stepRadians: Double = 0.38

    @StateObject private var wheelHaptics = WheelHapticEngine()

    // Simplified iPod menu: Songs, Playlists, Artists, Albums, Now Playing
    private let rootItems: [(title: String, subtitle: String, icon: String)] = [
        ("Songs", "All library tracks", "music.note"),
        ("Playlists", "Your playlists", "music.note.list"),
        ("Artists", "Browse by artist", "person.2"),
        ("Albums", "Browse by album", "square.stack"),
        ("Now Playing", "Current track", "play.circle.fill")
    ]

    private var currentScreen: WheelScreen {
        stack.last ?? .root
    }

    private var currentCount: Int {
        switch currentScreen {
        case .root: return rootItems.count
        case .albums(_, let items): return items.count
        case .songs(_, let items): return items.count
        case .playlists(let items): return items.count
        case .artists(let items): return items.count
        case .nowPlaying: return 0
        }
    }

    var body: some View {
        let p = appState.palette
        VStack(spacing: 16) {
            // Retro Framed Display
            VStack(spacing: 0) {
                HStack {
                    Text(screenHeaderTitle)
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(Color(hex: 0xF2E7D3))
                        .lineLimit(1)
                    Spacer()
                    if let playing = appState.player.currentSong {
                        Text("\(appState.player.isPlaying ? "▶" : "❚❚") \(playing.title)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(p.marigoldSoft)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(hex: 0x14100E))

                if isLoading {
                    VStack {
                        Spacer()
                        ProgressView().tint(p.marigold)
                        Spacer()
                    }
                    .frame(height: 230)
                    .frame(maxWidth: .infinity)
                    .background(p.ipodScreen)
                } else if case .nowPlaying = currentScreen {
                    nowPlayingDisplay(palette: p)
                        .frame(height: 230)
                        .background(p.ipodScreen)
                } else {
                    splitListDisplay(palette: p)
                        .frame(height: 230)
                        .background(p.ipodScreen)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(p.line, lineWidth: 2)
            )
            .padding(.horizontal, 18)

            Spacer(minLength: 4)

            // 70s Tactile Click Wheel
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [p.marigoldSoft, p.marigold, Color(hex: 0xC47B10)],
                            center: .topLeading,
                            startRadius: 20,
                            endRadius: 240
                        )
                    )
                    .frame(width: 266, height: 266)
                    .overlay(Circle().strokeBorder(p.wheelBorder, lineWidth: 5))
                    .overlay(
                        Circle()
                            .inset(by: 18)
                            .stroke(Color(hex: 0x241B15).opacity(0.18), style: StrokeStyle(lineWidth: 1.5, dash: [4, 5]))
                    )
                    .shadow(color: .black.opacity(0.38), radius: 18, y: 10)
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { value in
                                handleWheelDrag(value.location, in: CGSize(width: 266, height: 266))
                            }
                            .onEnded { _ in
                                lastAngle = nil
                                angleAccumulator = 0
                            }
                    )

                VStack {
                    Button {
                        wheelHaptics.playButtonPress()
                        goBack()
                    } label: {
                        Text("MENU")
                            .font(.caption.weight(.black))
                            .tracking(1.2)
                            .foregroundStyle(Color(hex: 0x241B15))
                            .padding(.top, 16)
                            .padding(.horizontal, 20)
                    }
                    Spacer()
                    Button {
                        wheelHaptics.playButtonPress()
                        appState.player.togglePlayPause()
                    } label: {
                        Image(systemName: "playpause.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color(hex: 0x241B15))
                            .padding(.bottom, 16)
                            .padding(.horizontal, 20)
                    }
                }
                .frame(height: 266)

                HStack {
                    Button {
                        wheelHaptics.playButtonPress()
                        appState.player.previous()
                    } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color(hex: 0x241B15))
                            .padding(.leading, 16)
                            .padding(.vertical, 20)
                    }
                    Spacer()
                    Button {
                        wheelHaptics.playButtonPress()
                        appState.player.next()
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color(hex: 0x241B15))
                            .padding(.trailing, 16)
                            .padding(.vertical, 20)
                    }
                }
                .frame(width: 266)

                Button {
                    wheelHaptics.playButtonPress()
                    selectCurrentItem()
                } label: {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [p.coral, p.crimson],
                                center: .topLeading,
                                startRadius: 6,
                                endRadius: 80
                            )
                        )
                        .frame(width: 92, height: 92)
                        .overlay(Circle().strokeBorder(Color(hex: 0xF2E7D3), lineWidth: 3))
                        .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                        .overlay(
                            Text("SELECT")
                                .font(.caption2.weight(.black))
                                .tracking(1)
                                .foregroundStyle(Color(hex: 0xF2E7D3))
                        )
                }
                .buttonStyle(.plain)
            }

            Text("Trace wheel loosely to scroll • Press center to select")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(p.inkMuted)
                .padding(.bottom, 12)
        }
        .onAppear {
            wheelHaptics.prepare()
            if appState.wheelStartInNowPlaying && appState.player.currentSong != nil {
                stack = [.root, .nowPlaying]
            } else {
                stack = [.root]
            }
            selectedIndex = 0
        }
    }

    private var screenHeaderTitle: String {
        switch currentScreen {
        case .root: return "LemonWire"
        case .albums(let title, _): return title
        case .songs(let title, _): return title
        case .playlists: return "Playlists"
        case .artists: return "Artists"
        case .nowPlaying: return "Now Playing"
        }
    }

    @ViewBuilder
    private func splitListDisplay(palette p: RetroPalette) -> some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<currentCount, id: \.self) { idx in
                            let isActive = idx == selectedIndex
                            HStack {
                                Text(itemLabel(at: idx))
                                    .font(.footnote.weight(.bold))
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 10)
                            .background(
                                isActive
                                ? AnyShapeStyle(LinearGradient(colors: [p.crimson, p.coral], startPoint: .leading, endPoint: .trailing))
                                : AnyShapeStyle(Color.clear)
                            )
                            .foregroundStyle(isActive ? Color(hex: 0xF2E7D3) : p.ink)
                            .id(idx)
                            .onTapGesture {
                                selectedIndex = idx
                                wheelHaptics.playButtonPress()
                                selectCurrentItem()
                            }
                        }
                    }
                }
                .onChange(of: selectedIndex) { _, newIdx in
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(newIdx, anchor: .center)
                    }
                }
            }
            .frame(maxWidth: .infinity)

            Divider().overlay(p.line)

            VStack(spacing: 8) {
                if let artId = previewCoverArtId {
                    CoverArtView(coverArtId: artId, size: 102, cornerRadius: 12)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(LinearGradient(colors: [p.crimson, p.marigold], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 102, height: 102)
                        Image(systemName: previewSystemIcon)
                            .font(.system(size: 36, weight: .bold))
                            .foregroundStyle(Color(hex: 0xF2E7D3))
                    }
                }

                Text(itemLabel(at: selectedIndex))
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(p.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(itemSubtitle(at: selectedIndex))
                    .font(.caption2)
                    .foregroundStyle(p.inkMuted)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(width: 136)
            .frame(maxHeight: .infinity)
            .background(p.ipodPreview)
        }
    }

    @ViewBuilder
    private func nowPlayingDisplay(palette p: RetroPalette) -> some View {
        if let song = appState.player.currentSong {
            HStack(spacing: 14) {
                CoverArtView(coverArtId: song.coverArt, size: 136, cornerRadius: 14)
                VStack(alignment: .leading, spacing: 6) {
                    Text(song.title)
                        .font(.headline.weight(.heavy))
                        .foregroundStyle(p.ink)
                        .lineLimit(2)
                    Text(song.artist)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(p.coral)
                        .lineLimit(1)
                    Text(song.album)
                        .font(.caption)
                        .foregroundStyle(p.inkMuted)
                        .lineLimit(1)

                    let safeTotal = appState.player.duration.isFinite ? max(1, appState.player.duration) : 1
                    let safeValue = appState.player.currentTime.isFinite ? min(max(0, appState.player.currentTime), safeTotal) : 0
                    ProgressView(value: safeValue, total: safeTotal)
                        .tint(p.marigold)
                        .padding(.top, 8)
                }
                Spacer()
            }
            .padding(16)
        } else {
            VStack {
                Spacer()
                Text("Nothing playing")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(p.inkMuted)
                Spacer()
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func itemLabel(at idx: Int) -> String {
        switch currentScreen {
        case .root:
            return rootItems.indices.contains(idx) ? rootItems[idx].title : ""
        case .albums(_, let items):
            return items.indices.contains(idx) ? items[idx].name : ""
        case .songs(_, let items):
            return items.indices.contains(idx) ? items[idx].title : ""
        case .playlists(let items):
            return items.indices.contains(idx) ? items[idx].name : ""
        case .artists(let items):
            return items.indices.contains(idx) ? items[idx].name : ""
        case .nowPlaying:
            return appState.player.currentSong?.title ?? ""
        }
    }

    private func itemSubtitle(at idx: Int) -> String {
        switch currentScreen {
        case .root:
            return rootItems.indices.contains(idx) ? rootItems[idx].subtitle : ""
        case .albums(_, let items):
            return items.indices.contains(idx) ? items[idx].artist : ""
        case .songs(_, let items):
            return items.indices.contains(idx) ? items[idx].artist : ""
        case .playlists(let items):
            return items.indices.contains(idx) ? "\(items[idx].songCount) songs" : ""
        case .artists(let items):
            return items.indices.contains(idx) ? "\(items[idx].albumCount) albums" : ""
        case .nowPlaying:
            return appState.player.currentSong?.artist ?? ""
        }
    }

    private var previewCoverArtId: String? {
        switch currentScreen {
        case .albums(_, let items):
            return items.indices.contains(selectedIndex) ? items[selectedIndex].coverArt : nil
        case .songs(_, let items):
            return items.indices.contains(selectedIndex) ? items[selectedIndex].coverArt : nil
        case .playlists(let items):
            return items.indices.contains(selectedIndex) ? items[selectedIndex].coverArt : nil
        case .artists(let items):
            return items.indices.contains(selectedIndex) ? items[selectedIndex].coverArt : nil
        default:
            return nil
        }
    }

    private var previewSystemIcon: String {
        if case .root = currentScreen, rootItems.indices.contains(selectedIndex) {
            return rootItems[selectedIndex].icon
        }
        return "music.note"
    }

    // MARK: - Loose Directional Wheel Gesture + Haptics

    private func handleWheelDrag(_ location: CGPoint, in size: CGSize) {
        let cx = size.width / 2
        let cy = size.height / 2
        let dx = Double(location.x - cx)
        let dy = Double(location.y - cy)
        guard hypot(dx, dy) > 46 else { return }

        let angle = atan2(dy, dx)
        guard let prev = lastAngle else {
            lastAngle = angle
            return
        }

        var delta = angle - prev
        if delta > .pi { delta -= 2 * .pi }
        if delta < -.pi { delta += 2 * .pi }
        lastAngle = angle
        angleAccumulator += delta

        if angleAccumulator >= stepRadians {
            stepSelection(by: 1)
            angleAccumulator = 0
        } else if angleAccumulator <= -stepRadians {
            stepSelection(by: -1)
            angleAccumulator = 0
        }
    }

    private func stepSelection(by delta: Int) {
        if case .nowPlaying = currentScreen {
            let target = AudioPlayerEngine.clampedSkipTarget(
                currentTime: appState.player.currentTime,
                by: Double(delta * 5),
                duration: appState.player.duration
            )
            appState.player.seek(to: target)
            wheelHaptics.playWheelClick()
            return
        }
        guard currentCount > 0 else { return }
        selectedIndex = (selectedIndex + delta + currentCount) % currentCount
        wheelHaptics.playWheelClick()
    }

    private func goBack() {
        if stack.count > 1 {
            stack.removeLast()
            selectedIndex = 0
        }
    }

    private func selectCurrentItem() {
        switch currentScreen {
        case .root:
            switch selectedIndex {
            case 0: // Songs
                loadAndPush {
                    let fetched = try? await appState.client.fetchAllLibrarySongs(limit: 5000)
                    let songs = fetched ?? appState.offlineStore.offlineAllSongs(excluding: appState.hiddenDeletedSongIds)
                    return .songs(title: "Songs", items: songs.filter { !appState.hiddenDeletedSongIds.contains($0.id) })
                }
            case 1: // Playlists
                loadAndPush {
                    await appState.refreshPlaylists()
                    return .playlists(items: appState.playlists)
                }
            case 2: // Artists
                loadAndPush {
                    let fetched = try? await appState.client.fetchArtists()
                    let artists = fetched ?? appState.offlineStore.offlineArtists(excluding: appState.hiddenDeletedSongIds)
                    return .artists(items: artists)
                }
            case 3: // Albums
                loadAndPush {
                    let fetched = try? await appState.client.fetchAlbumList(type: "alphabeticalByName", size: 500)
                    let albums = fetched ?? appState.offlineStore.offlineAlbums(excluding: appState.hiddenDeletedSongIds)
                    return .albums(title: "Albums", items: albums)
                }
            case 4: // Now Playing
                push(.nowPlaying)
            default:
                break
            }
        case .albums(_, let items):
            guard items.indices.contains(selectedIndex) else { return }
            let album = items[selectedIndex]
            loadAndPush {
                let fetched = (try? await appState.client.fetchAlbumSongs(albumId: album.id))?.1
                let songs = fetched ?? appState.offlineStore.offlineSongs(forAlbum: album, excluding: appState.hiddenDeletedSongIds)
                return .songs(title: album.name, items: songs)
            }
        case .songs(_, let items):
            guard items.indices.contains(selectedIndex) else { return }
            appState.player.play(songs: items, startAt: selectedIndex)
            push(.nowPlaying)
        case .playlists(let items):
            guard items.indices.contains(selectedIndex) else { return }
            let pl = items[selectedIndex]
            loadAndPush {
                let fetched = try? await appState.client.fetchPlaylistSongs(playlistId: pl.id)
                let songs = fetched ?? appState.offlineStore.loadCachedPlaylistSongs(playlistId: pl.id)
                return .songs(title: pl.name, items: songs)
            }
        case .artists(let items):
            guard items.indices.contains(selectedIndex) else { return }
            let artist = items[selectedIndex]
            loadAndPush {
                let fetched = try? await appState.client.fetchArtistAlbums(artistId: artist.id)
                let albums = fetched ?? appState.offlineStore.offlineAlbums(forArtist: artist, excluding: appState.hiddenDeletedSongIds)
                return .albums(title: artist.name, items: albums)
            }
        case .nowPlaying:
            appState.player.togglePlayPause()
        }
    }

    private func push(_ screen: WheelScreen) {
        stack.append(screen)
        selectedIndex = 0
    }

    private func loadAndPush(_ work: @escaping () async -> WheelScreen) {
        guard !isLoading else { return }
        isLoading = true
        Task {
            let next = await work()
            isLoading = false
            push(next)
        }
    }
}
