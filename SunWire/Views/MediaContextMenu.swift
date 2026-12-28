import SwiftUI
import UIKit

private final class CoverImageCache {
    static let shared = NSCache<NSString, UIImage>()
}

/// Shared cover artwork view with in-memory caching so artwork never flickers or reloads.
struct CoverArtView: View {
    @EnvironmentObject var appState: AppState
    let coverArtId: String?
    var size: CGFloat = 54
    var cornerRadius: CGFloat = 10

    @State private var loadedImage: UIImage? = nil
    @State private var loadedKey: String? = nil

    private var cacheKey: String? {
        guard let coverArtId, !coverArtId.isEmpty else { return nil }
        return "\(coverArtId)_\(Int(size * 2.5))"
    }

    var body: some View {
        let p = appState.palette
        let cached = cacheKey.flatMap { CoverImageCache.shared.object(forKey: $0 as NSString) }
        let displayImage = (loadedKey == cacheKey ? loadedImage : nil) ?? cached

        Group {
            if let displayImage {
                Image(uiImage: displayImage)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    LinearGradient(
                        colors: [p.crimson, p.marigold],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.36, weight: .bold))
                        .foregroundStyle(Color(hex: 0xF2E7D3).opacity(0.9))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: cacheKey) {
            await loadIfNeeded()
        }
    }

    private func loadIfNeeded() async {
        guard let key = cacheKey else {
            loadedImage = nil
            loadedKey = nil
            return
        }
        if let existing = CoverImageCache.shared.object(forKey: key as NSString) {
            loadedImage = existing
            loadedKey = key
            return
        }
        // Check offline downloaded artwork first (works with zero network connection)
        if let localImg = appState.offlineStore.localArtworkImage(for: coverArtId) {
            CoverImageCache.shared.setObject(localImg, forKey: key as NSString)
            loadedImage = localImg
            loadedKey = key
            return
        }
        guard let coverArtId, let url = appState.client.coverArtURL(id: coverArtId, size: Int(size * 2.5)) else { return }
        if let (data, resp) = try? await URLSession.shared.data(from: url),
           !Task.isCancelled,
           (resp as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) ?? true,
           let img = UIImage(data: data) {
            appState.offlineStore.saveArtworkData(data, for: coverArtId)
            CoverImageCache.shared.setObject(img, forKey: key as NSString)
            loadedImage = img
            loadedKey = key
        }
    }
}

struct SongQueueActions: View {
    @EnvironmentObject private var app: AppState
    let song: Song

    var body: some View {
        Button {
            let empty = app.player.queue.isEmpty
            app.player.playNext(song)
            app.showToast(empty ? "Playing \(song.title)" : "Next · \(song.title)")
        } label: {
            Label("Play Next", systemImage: "text.insert")
        }
        .tint(app.palette.green)

        Button {
            let empty = app.player.queue.isEmpty
            app.player.addToQueue(song)
            app.showToast(empty ? "Playing \(song.title)" : "Added to Up Next · \(song.title)")
        } label: {
            Label("Add to Queue", systemImage: "text.append")
        }
        .tint(app.palette.marigold)
    }
}

struct SongContextMenuItems: View {
    @EnvironmentObject var appState: AppState
    let song: Song
    var onAddToPlaylist: (() -> Void)? = nil
    var onStartGeniusMix: (() -> Void)? = nil
    var onGoToAlbum: ((String) -> Void)? = nil
    var onGoToArtist: ((String) -> Void)? = nil

    var body: some View {
        Button {
            appState.player.play(songs: [song], startAt: 0)
        } label: {
            Label("Play Now", systemImage: "play.fill")
        }

        SongQueueActions(song: song)

        Divider()

        Button {
            Task { await appState.toggleFavorite(song: song) }
        } label: {
            Label(song.starred ? "Unfavorite" : "Favorite", systemImage: song.starred ? "heart.slash" : "heart")
        }

        if let onAddToPlaylist {
            Button {
                onAddToPlaylist()
            } label: {
                Label("Add to Playlist", systemImage: "text.badge.plus")
            }
        }

        if let onStartGeniusMix {
            Button {
                onStartGeniusMix()
            } label: {
                Label("Start Genius Mix", systemImage: "sparkles")
            }
        }

        if let albumId = song.albumId, let onGoToAlbum {
            Button {
                onGoToAlbum(albumId)
            } label: {
                Label("Go to Album", systemImage: "square.stack")
            }
        }

        if let artistId = song.artistId, let onGoToArtist {
            Button {
                onGoToArtist(artistId)
            } label: {
                Label("Go to Artist", systemImage: "person.wave.2")
            }
        }

        Divider()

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
                Label("Download for Offline", systemImage: "arrow.down.circle")
            }
        }

        ShareLink(item: "\(song.title) — \(song.artist)") {
            Label("Share", systemImage: "square.and.arrow.up")
        }
    }
}

/// Full press-and-hold context menu for any Album.
struct AlbumContextMenuItems: View {
    @EnvironmentObject var appState: AppState
    let album: Album
    var onAddAlbumToPlaylist: (([Song]) -> Void)? = nil

    private func resolveAlbumSongs() async -> [Song] {
        if let (_, songs) = try? await appState.client.fetchAlbumSongs(albumId: album.id), !songs.isEmpty {
            return songs
        }
        return appState.offlineStore.offlineSongs(forAlbum: album, excluding: appState.hiddenDeletedSongIds)
    }

    var body: some View {
        Button {
            Task {
                let songs = await resolveAlbumSongs()
                if !songs.isEmpty {
                    appState.player.play(songs: songs, startAt: 0)
                }
            }
        } label: {
            Label("Play Album", systemImage: "play.fill")
        }

        Button {
            Task {
                let songs = await resolveAlbumSongs()
                if !songs.isEmpty {
                    appState.player.play(songs: songs.shuffled(), startAt: 0)
                }
            }
        } label: {
            Label("Shuffle Album", systemImage: "shuffle")
        }

        Button {
            Task {
                let songs = await resolveAlbumSongs()
                if !songs.isEmpty {
                    appState.player.playNext(songs)
                    appState.showToast("Album Playing Next")
                }
            }
        } label: {
            Label("Play Next", systemImage: "text.insert")
        }

        Button {
            Task {
                let songs = await resolveAlbumSongs()
                if !songs.isEmpty {
                    appState.player.addToQueue(songs)
                    appState.showToast("Album Added to Queue")
                }
            }
        } label: {
            Label("Add to Queue", systemImage: "text.append")
        }

        Divider()

        Button {
            Task { await appState.toggleFavorite(album: album) }
        } label: {
            Label(album.starred ? "Unfavorite Album" : "Favorite Album", systemImage: album.starred ? "heart.slash" : "heart")
        }

        if let onAddAlbumToPlaylist {
            Button {
                Task {
                    let songs = await resolveAlbumSongs()
                    if !songs.isEmpty {
                        onAddAlbumToPlaylist(songs)
                    }
                }
            } label: {
                Label("Add to Playlist", systemImage: "text.badge.plus")
            }
        }

        Button {
            Task {
                appState.showToast("Downloading Album…")
                if let (_, songs) = try? await appState.client.fetchAlbumSongs(albumId: album.id) {
                    var saved = 0
                    for s in songs {
                        let ok = await appState.offlineStore.download(song: s, using: appState.client)
                        if ok { saved += 1 }
                    }
                    if songs.isEmpty {
                        appState.showToast("Could not load album tracks")
                    } else if saved == songs.count {
                        appState.showToast("Album Saved Offline")
                    } else if saved > 0 {
                        appState.showToast("Saved \(saved) of \(songs.count) tracks")
                    } else {
                        appState.showToast("Could not download album")
                    }
                } else {
                    appState.showToast("Could not load album")
                }
            }
        } label: {
            Label("Download Album Offline", systemImage: "arrow.down.circle")
        }

        ShareLink(item: "\(album.name) — \(album.artist)") {
            Label("Share", systemImage: "square.and.arrow.up")
        }
    }
}

/// Sheet to add one or more songs to an existing or newly created Navidrome playlist.
struct AddToPlaylistSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) var dismiss
    let songs: [Song]

    @State private var newPlaylistName = ""
    @State private var isWorking = false

    var body: some View {
        let p = appState.palette
        NavigationStack {
            List {
                Section("Create New Playlist") {
                    HStack {
                        TextField("Playlist name", text: $newPlaylistName)
                        Button("Create") {
                            createAndAdd()
                        }
                        .disabled(newPlaylistName.trimmingCharacters(in: .whitespaces).isEmpty || isWorking)
                        .foregroundStyle(p.marigold)
                        .fontWeight(.bold)
                    }
                }

                Section("Your Playlists") {
                    ForEach(appState.playlists) { playlist in
                        Button {
                            addToExisting(playlist)
                        } label: {
                            HStack {
                                CoverArtView(coverArtId: playlist.coverArt, size: 42, cornerRadius: 8)
                                VStack(alignment: .leading) {
                                    Text(playlist.name)
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(p.ink)
                                    Text("\(playlist.songCount) songs")
                                        .font(.caption)
                                        .foregroundStyle(p.inkMuted)
                                }
                            }
                        }
                        .disabled(isWorking)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(p.background)
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                await appState.refreshPlaylists()
            }
        }
    }

    private func createAndAdd() {
        let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isWorking = true
        Task {
            do {
                try await appState.client.createPlaylist(name: trimmed, songIds: songs.map(\.id))
                await appState.refreshPlaylists()
                appState.showToast("Created \"\(trimmed)\"")
                dismiss()
            } catch {
                isWorking = false
                appState.showToast("Could not create playlist")
            }
        }
    }

    private func addToExisting(_ playlist: Playlist) {
        isWorking = true
        Task {
            do {
                try await appState.client.addSongsToPlaylist(playlistId: playlist.id, songIds: songs.map(\.id))
                await appState.refreshPlaylists()
                appState.showToast("Added to \(playlist.name)")
                dismiss()
            } catch {
                isWorking = false
                appState.showToast("Could not add to playlist")
            }
        }
    }
}
