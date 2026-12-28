import XCTest
@testable import LemonWire

final class DiscoveryTests: XCTestCase {
    private func mix(_ id: String) -> DiscoverPlaylist {
        let artists = ["Ella", "ELLA", "Louis", "Duke", "Billie"]
        let tracks = artists.enumerated().map { i, artist in
            DiscoverTrack(id: i, title: "Track \(i)", artist: artist, album: "Record",
                          previewUrl: "", artworkUrl: "https://example.invalid/\(i)/100x100bb.jpg", durationSeconds: 30)
        }
        return DiscoverPlaylist(id: id, title: "Jazz", subtitle: "", coverArtworkUrl: nil, tracks: tracks)
    }

    func testCoversAndArtistCaptions() {
        let blend = mix("mix-lib-1")
        XCTAssertEqual(blend.coverTiles.count, 4)
        XCTAssertEqual(blend.artistLine, "Ella, Louis, Duke")
        XCTAssertEqual(mix("spotlight-1").coverTiles.count, 1)
    }

    func testFreshMixesBeforeRepeatsAndOneSpotlightAtMost() {
        let pool = (0..<20).map { mix("mix-\($0)") } + [mix("spotlight-A"), mix("spotlight-B")]
        let active = Set(pool.prefix(6).map(\.id))
        let recent = Set(pool.prefix(12).map(\.id))
        for allow in [true, false] {
            let result = DiscoverCacheStore.rotation(pool, active: active, recent: recent, count: 6, includeSpotlight: allow)
            XCTAssertEqual(Set(result.map(\.id)).count, 6)
            XCTAssertTrue(recent.isDisjoint(with: result.map(\.id)))
            XCTAssertEqual(result.filter { $0.id.hasPrefix("spotlight-") }.count, allow ? 1 : 0)
        }
        XCTAssertEqual(DiscoverCacheStore.rotation(Array(pool.suffix(3)), active: [], recent: [],
                                                    count: 6, includeSpotlight: true).count, 2)
        XCTAssertTrue(DiscoverCacheStore.rotation([], active: [], recent: [], count: 6, includeSpotlight: true).isEmpty)
    }

    private func candidate(_ id: Int, _ title: String, _ artist: String = "Chic") -> ITunesSearchTrack {
        ITunesSearchTrack(trackId: id, trackName: title, artistName: artist, collectionName: "Album",
                          previewUrl: "sample", artworkUrl100: "art", trackTimeMillis: 200_000)
    }

    func testFunkChoosesArtistAndSignatureSongOverTitleMatches() throws {
        let recipe = try XCTUnwrap(MixCatalog.recipes.first { $0.title == "Funk, Groove & Soul" })
        let tracks = [
            candidate(1, "Disco Funk", "Funk Soul Playlist"),
            candidate(2, "Good Times", "Chic Tribute Band"),
            candidate(3, "Everybody Dance"),
            candidate(4, "Good Times (Live)"),
            candidate(5, "Good Times"),
            candidate(6, "Good Times (2018 Remaster)"),
            candidate(7, "Le Freak"),
            candidate(8, "Funk (Club Remix)")
        ]
        let ranked = MixCatalog.ranked(tracks, artist: "CHIC", signature: recipe.artists["Chic"], excluding: [])
        XCTAssertEqual(ranked.map(\.trackId), [5, 3, 7])
        XCTAssertEqual(MixCatalog.bucket(ranked).last?.trackName, "Good Times")
        XCTAssertTrue(MixCatalog.ranked(tracks, artist: "James Brown", excluding: []).isEmpty)
    }

    func testExcludesOwnedVersionsAndRetainsRealFunkTitles() {
        let artist = "Earth, Wind & Fire"
        let owned = Set([MixCatalog.key(title: "September", artist: "Earth Wind and Fire")])
        let ranked = MixCatalog.ranked([candidate(1, "September (Single Version)", artist),
                                        candidate(2, "Let's Groove", artist)],
                                       artist: artist, signature: "September", excluding: owned)
        XCTAssertEqual(ranked.map(\.trackId), [2])
        let funk = candidate(3, "Give Up the Funk (Tear the Roof Off the Sucker)", "Parliament")
        XCTAssertEqual(MixCatalog.ranked([funk], artist: "Parliament", excluding: []), [funk])
    }

    func testAllThemesCanFillTwelveSlotsAndUpgradeOldVolumesOnce() {
        XCTAssertEqual(Set(MixCatalog.recipes.map(\.title)).count, 30)
        for recipe in MixCatalog.recipes {
            XCTAssertGreaterThanOrEqual(recipe.artists.count, 6)
            let old = DiscoverPlaylist(id: "mix-vibe-abc", title: recipe.title + " · Vol. 2",
                                       subtitle: "", coverArtworkUrl: nil, tracks: [])
            XCTAssertTrue(MixCatalog.isKeywordMix(old))
            let new = DiscoverPlaylist(id: MixCatalog.prefix + "-abc", title: old.title,
                                       subtitle: "", coverArtworkUrl: nil, tracks: [])
            XCTAssertFalse(MixCatalog.isKeywordMix(new))
        }
    }

    @MainActor
    func testLaunchRemovesKeywordTracksBeforePublishingEvenOffline() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let bad = DiscoverPlaylist(id: "mix-vibe-FFD5ED14", title: "Funk, Groove & Soul",
                                   subtitle: "", coverArtworkUrl: nil,
                                   tracks: [DiscoverTrack(id: 123, title: "Funk Soul", artist: "Jazz Sax Lounge Collection",
                                                          album: "", previewUrl: "", artworkUrl: "", durationSeconds: 30)])
        let valid = (0..<10).map { mix("mix-lib-\($0)") } + [mix("mix-vibe-ranked-test")]
        let stale = [bad] + (1..<8).map { mix("mix-vibe-\($0)") }
        let active = stale.prefix(3).map(\.id) + valid.prefix(3).map(\.id)
        let state = DiscoverMixPoolState(pool: stale + valid, activeIds: active,
                                         recentlyShownIds: active, lastCycleAt: Date(), lastPoolBuildAt: Date())
        try JSONEncoder().encode(state).write(to: url)
        let store = DiscoverCacheStore(cacheFileURL: url)
        XCTAssertEqual(store.cachedPoolCount, 11)
        XCTAssertEqual(store.todaysPlaylists.count, 6)
        XCTAssertEqual(Array(store.todaysPlaylists.prefix(3)), Array(valid.prefix(3)))
        XCTAssertFalse(store.todaysPlaylists.contains(where: MixCatalog.isKeywordMix))
        let saved = try JSONDecoder().decode(DiscoverMixPoolState.self, from: Data(contentsOf: url))
        XCTAssertEqual(saved.pool, valid)
        XCTAssertTrue(Set(stale.map(\.id)).isDisjoint(with: saved.activeIds + saved.recentlyShownIds))
        XCTAssertEqual(DiscoverCacheStore(cacheFileURL: url).todaysPlaylists, store.todaysPlaylists)

        let allBad = DiscoverMixPoolState(pool: stale, activeIds: [bad.id], recentlyShownIds: [bad.id],
                                          lastCycleAt: Date(), lastPoolBuildAt: Date())
        try JSONEncoder().encode(allBad).write(to: url)
        store.loadFromDisk()
        XCTAssertTrue(store.todaysPlaylists.isEmpty)
        XCTAssertTrue(store.cachedDays.isEmpty)
        XCTAssertEqual(store.cachedPoolCount, 0)
    }

    func testLibraryOverlapRanksThemesBeforeAnIsolatedArtist() {
        let recipes = MixCatalog.prioritizedRecipes(artistCounts: [
            "GEORGE STRAIT": 10, "Alan Jackson": 8, "Miranda Lambert": 6, "Chic": 60
        ])
        XCTAssertEqual(recipes.first?.title, "Backroad Country Mix")
    }
}
