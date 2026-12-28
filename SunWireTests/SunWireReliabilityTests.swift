import XCTest
@testable import LemonWire

final class SunWireReliabilityTests: XCTestCase {

    // MARK: - Cross-Device Podcast Identity & Epoch Parity (matches podcast_feed.py & podcast_library.py)

    func testCanonicalFeedKeyParity() {
        XCTAssertEqual(
            PodcastShow.canonicalFeedKey("HTTPS://Example.COM:443/Feed/RSS?A=1#frag"),
            "https://example.com/Feed/RSS?A=1"
        )
        XCTAssertEqual(
            PodcastShow.canonicalFeedKey("http://feeds.example.com:80"),
            "http://feeds.example.com/"
        )
        XCTAssertEqual(
            PodcastShow.canonicalFeedKey("https://example.com/path/?"),
            "https://example.com/path/"
        )
        XCTAssertEqual(
            PodcastShow.canonicalFeedKey("  https://example.com/Show/Feed/  "),
            "https://example.com/Show/Feed/"
        )
    }

    func testPodcastEpisodeIdentityMatchesDesktopSHA256() {
        let feed = PodcastShow.canonicalFeedKey("HTTPS://Example.COM:443/Feed/RSS?A=1#frag")
        XCTAssertEqual(
            PodcastEpisode.identity(
                feed: feed,
                guid: "ep-123",
                title: "Title",
                date: "Mon, 01 Jan 2024 00:00:00 +0000",
                audio: "https://cdn.example.com/a.mp3"
            ),
            "569f14336234d7a73891cc79f0c89e1228ad261dedbe397806d13222e30a8a8f"
        )
        XCTAssertEqual(
            PodcastEpisode.identity(
                feed: feed,
                guid: "",
                title: "My Title",
                date: "Mon, 01 Jan 2024 00:00:00 +0000",
                audio: "https://cdn.example.com/b.mp3"
            ),
            "16f16186ce985dd7ad3d4100720082692e79ed819c66055217f955b1f6e9bdb8"
        )
        XCTAssertEqual(
            PodcastEpisode.identity(
                feed: feed,
                guid: "",
                title: "My Title",
                date: "",
                audio: "https://cdn.example.com/c.mp3"
            ),
            "c8020339656e1a9bc58bfaf437357f3ef58a1d5a4adb577be96580d75c1f2442"
        )
    }

    func testJSONEncoderDateEpochMatchesDesktop978307200() throws {
        // 2024-01-01T00:00:00Z = Unix 1704067200; minus 978307200 = 725760000.0
        let sampleDate = Date(timeIntervalSince1970: 1_704_067_200)
        struct Box: Codable { let publishedAt: Date }
        let data = try JSONEncoder().encode(Box(publishedAt: sampleDate))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let encoded = json?["publishedAt"] as? Double
        XCTAssertEqual(encoded, 1_704_067_200 - 978_307_200)
    }

    // MARK: - Outgoing PodcastChange Wire Normalization

    func testPodcastEpisodeNormalizationClampsAndSanitizes() {
        let hugeSummary = String(repeating: "A", count: 4000)
        let raw = PodcastEpisode(
            id: String(repeating: "a", count: 64),
            showTitle: "Show",
            title: "Ep 1",
            summary: hugeSummary,
            audioUrl: "  https://cdn.example.com/ep1.mp3  ",
            artworkUrl: "ftp://bad.example.com/art.jpg",
            publishedAt: Date(timeIntervalSince1970: 1_704_067_200),
            durationSeconds: 9_999_999_999_999,
            feedKey: "https://example.com/feed",
            guid: "g1",
            season: -2,
            episodeNumber: 2_000_000_000_000,
            chaptersURL: "  https://example.com/chapters.json  ",
            transcriptURL: "javascript:alert(1)"
        )
        let clean = raw.normalizedForSync()
        XCTAssertEqual(clean.summary.count, 1500)
        XCTAssertEqual(clean.audioUrl, "https://cdn.example.com/ep1.mp3")
        XCTAssertNil(clean.artworkUrl)
        XCTAssertEqual(clean.durationSeconds, PodcastEpisode.maxIntegerValue)
        XCTAssertNil(clean.season)
        XCTAssertNil(clean.episodeNumber)
        XCTAssertEqual(clean.chaptersURL, "https://example.com/chapters.json")
        XCTAssertNil(clean.transcriptURL)
    }

    func testPodcastSpeedSnapsToAllowedRates() {
        XCTAssertEqual(PodcastEpisode.sanitizedSpeed(1.0), 1.0)
        XCTAssertEqual(PodcastEpisode.sanitizedSpeed(1.18), 1.25)
        XCTAssertEqual(PodcastEpisode.sanitizedSpeed(0.1), 0.75)
        XCTAssertEqual(PodcastEpisode.sanitizedSpeed(4.0), 2.0)
        XCTAssertEqual(PodcastEpisode.sanitizedSpeed(.nan), 1.0)
        XCTAssertEqual(PodcastEpisode.sanitizedSpeed(.infinity), 1.0)
    }

    func testPodcastQueuePayloadCapsUnder4MB() throws {
        let ep = PodcastEpisode(
            id: String(repeating: "b", count: 64),
            showTitle: "Show",
            title: "Long",
            summary: String(repeating: "S", count: 2000),
            audioUrl: "https://cdn.example.com/ep.mp3",
            artworkUrl: "https://cdn.example.com/art.jpg",
            publishedAt: Date(),
            durationSeconds: 3600,
            feedKey: "https://example.com/feed",
            guid: "g",
            season: 1,
            episodeNumber: 1,
            chaptersURL: nil,
            transcriptURL: nil
        )
        // ~2,500 episodes * ~1.8KB would exceed 4MB without capping
        let many = Array(repeating: ep, count: 2600)
        let change = PodcastChange.library("queue", PodcastChange.queueID, episodes: many)
        let encoded = try JSONEncoder().encode(change)
        XCTAssertLessThan(encoded.count, PodcastChange.maxPayloadBytes)
    }

    // MARK: - PodcastJournal State Machine (Coalescing, 409, Drop Rejected)

    func testPodcastJournalConflictAndDropRejected() {
        var journal = PodcastJournal()
        let first = PodcastChange.progress("ext:ep1", 120, false)
        journal.enqueue(first)
        XCTAssertEqual(journal.pending["episode/ep1"]?.base, 0)

        let sending = journal.next()
        XCTAssertEqual(sending?.event, first.event)
        XCTAssertNil(journal.pending["episode/ep1"])

        // Simulate HTTP 400 rejection -> dropRejected unblocks subsequent items
        if let sending {
            journal.dropRejected(sending)
        }
        XCTAssertNil(journal.sending)

        let second = PodcastChange.progress("ext:ep2", 300, false)
        journal.enqueue(second)
        let nextSending = journal.next()
        XCTAssertEqual(nextSending?.item, "ep2")

        // Simulate 409 server conflict winning over stale offline edit
        var serverWin = PodcastChange.progress("ext:ep2", 999, true)
        serverWin.revision = 5
        XCTAssertTrue(journal.accept(serverWin))
        XCTAssertNil(journal.sending)
        XCTAssertEqual(journal.versions["episode/ep2"], 5)
    }

    func testPodcastJournalAckUpdatesPendingBase() {
        var journal = PodcastJournal()
        let first = PodcastChange.progress("ext:ep1", 50, false)
        journal.enqueue(first)
        let sending = journal.next()!

        let second = PodcastChange.progress("ext:ep1", 75, false)
        journal.enqueue(second)

        var ack = sending
        ack.revision = 3
        XCTAssertFalse(journal.accept(ack))
        XCTAssertNil(journal.sending)
        XCTAssertEqual(journal.versions["episode/ep1"], 3)
        XCTAssertEqual(journal.pending["episode/ep1"]?.base, 3)
    }

    // MARK: - PodcastRSSParser Edge Cases

    func testPodcastRSSParserEdgeCases() throws {
        let show = PodcastShow(
            id: 1,
            title: "Test Show",
            author: "Host",
            feedUrl: "https://example.com/feed.xml",
            artworkUrl: "https://example.com/fallback.jpg",
            genre: "Tech"
        )
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" xmlns:podcast="https://podcastindex.org/namespace/1.0">
          <channel>
            <title>Test Show</title>
            <description><![CDATA[<p>Hello <b>World</b></p>]]></description>
            <itunes:image href="https://example.com/channel.jpg"/>
            <itunes:image href=""/>
            <item>
              <title>Episode One</title>
              <guid>guid-1</guid>
              <pubDate>Mon, 01 Jan 2024 12:00:00 +0000</pubDate>
              <description><![CDATA[<div>Line 1</div>]]></description>
              <enclosure url="https://cdn.example.com/1.mp3" type="audio/mpeg"/>
              <itunes:duration>01:02:03</itunes:duration>
              <itunes:season>-5</itunes:season>
              <itunes:episode>42</itunes:episode>
              <itunes:image href="https://example.com/ep1.jpg"/>
              <itunes:image/>
              <podcast:chapters url="  https://example.com/c.json  "/>
              <podcast:transcript url="ftp://bad.example.com/t.vtt"/>
            </item>
          </channel>
        </rss>
        """
        let parser = PodcastRSSParser(show: show)
        let episodes = try parser.parse(data: Data(xml.utf8))
        XCTAssertEqual(episodes.count, 1)
        let ep = episodes[0]
        XCTAssertEqual(ep.title, "Episode One")
        XCTAssertEqual(ep.summary, "Line 1")
        XCTAssertEqual(ep.durationSeconds, 3723)
        XCTAssertNil(ep.season)
        XCTAssertEqual(ep.episodeNumber, 42)
        XCTAssertEqual(ep.artworkUrl, "https://example.com/ep1.jpg")
        XCTAssertEqual(ep.chaptersURL, "https://example.com/c.json")
        XCTAssertNil(ep.transcriptURL)
        XCTAssertEqual(parser.showSummary, "Hello World")
        XCTAssertNotNil(ep.publishedAt)
    }

    // MARK: - PodcastExtras Chapters & Transcript Parsing

    func testPodcastExtrasPlainTextWithArrowIsNotMistakenForVTT() {
        let plain = """
        First paragraph mentions A --> B as a diagram.

        Second paragraph keeps going normally.
        """
        let lines = PodcastExtras.parseTranscript(data: Data(plain.utf8))
        XCTAssertEqual(lines.count, 2)
        XCTAssertNil(lines[0].start)
        XCTAssertTrue(lines[0].text.contains("A --> B"))
    }

    func testPodcastExtrasParsesWebVTTAndJSONChapters() throws {
        let vtt = """
        WEBVTT

        00:00:12.500 --> 00:00:15.000
        <b>Welcome</b> back!

        01:02:03.000 --> 01:02:08.000
        Deep dive.
        """
        let lines = PodcastExtras.parseTranscript(data: Data(vtt.utf8))
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].start ?? -1, 12.5, accuracy: 0.001)
        XCTAssertEqual(lines[0].text, "Welcome back!")
        XCTAssertEqual(lines[1].start ?? -1, 3723.0, accuracy: 0.001)

        let chaptersJSON = #"{"chapters":[{"startTime":60,"title":"Part 2"},{"startTime":0,"title":"Intro"},{"startTime":9999,"title":"Out of bounds"}]}"#
        let chapters = try PodcastExtras.parseChapters(data: Data(chaptersJSON.utf8), duration: 300)
        XCTAssertEqual(chapters.count, 2)
        XCTAssertEqual(chapters[0].title, "Intro")
        XCTAssertEqual(chapters[0].endTime, 60)
        XCTAssertEqual(chapters[1].title, "Part 2")
        XCTAssertEqual(chapters[1].endTime, 300)
    }

    // MARK: - NavidromeClient LRC & URL Encoding

    func testMultiTimestampLRCParsing() {
        let raw = """
        [00:10.50] Verse line
        [00:40.00][01:20.25] Chorus line
        [00:05.00] Intro line
        """
        let parsed = NavidromeClient.parseLRC(raw)
        XCTAssertEqual(parsed.map(\.text), ["Intro line", "Verse line", "Chorus line", "Chorus line"])
        XCTAssertEqual(parsed[0].time ?? -1, 5.0, accuracy: 0.001)
        XCTAssertEqual(parsed[2].time ?? -1, 40.0, accuracy: 0.001)
        XCTAssertEqual(parsed[3].time ?? -1, 80.25, accuracy: 0.001)
    }

    func testURLEncodingHelpers() {
        XCTAssertEqual(NavidromeClient.encodePlusInQuery("p=a+b&c=1"), "p=a%2Bb&c=1")
        XCTAssertEqual(NavidromeClient.encodeLyricsPathSegment("AC/DC"), "AC%2FDC")
        XCTAssertEqual(NavidromeClient.encodeLyricsPathSegment("Why? #1"), "Why%3F%20%231")
    }

    // MARK: - TrackMatcher & CollectionTrack

    func testTrackMatcherAndCollectionTrackAntiKaraoke() {
        XCTAssertTrue(TrackMatcher.matches(
            titleA: "Café Blue",
            artistA: "The Band",
            titleB: "cafe blue",
            artistB: "The Band feat. Guest"
        ))
        let target = CollectionTrack(id: 1, title: "Hotel California (2013 Remaster)", artist: "Eagles - Topic", owned: false, queued: false)
        let karaoke = ITunesSearchTrack(
            trackId: 10,
            trackName: "Hotel California (Karaoke Version)",
            artistName: "Karaoke Stars",
            collectionName: "Karaoke",
            previewUrl: "https://example.com/k.m4a",
            artworkUrl100: nil,
            trackTimeMillis: 30000
        )
        let real = ITunesSearchTrack(
            trackId: 11,
            trackName: "Hotel California",
            artistName: "Eagles",
            collectionName: "Hotel California",
            previewUrl: "https://example.com/e.m4a",
            artworkUrl100: nil,
            trackTimeMillis: 390000
        )
        XCTAssertEqual(target.bestPreviewMatch(in: [karaoke, real])?.trackId, 11)
        XCTAssertEqual(CollectionTrack.primaryArtist("Eagles - Topic"), "Eagles")
    }

    // MARK: - ServerCredentials & Audio Clamping Math

    func testServerCredentialsRequestServiceURLTrimsWhitespace() {
        let creds = ServerCredentials(
            navidromeURL: "  http://LocalValue04X:4533/  ",
            lemonWireURL: "  http://custom.local:4534/  ",
            username: "u",
            password: "p"
        )
        XCTAssertEqual(creds.requestServiceURL, ServerCredentials.defaultLemonWireURL)

        let other = ServerCredentials(
            navidromeURL: "http://other.local:4533/",
            lemonWireURL: "  http://other.local:4534/  ",
            username: "u",
            password: "p"
        )
        XCTAssertEqual(other.requestServiceURL, "http://other.local:4534")
    }

    func testSeekAndSkipClampingMath() {
        XCTAssertEqual(AudioPlayerEngine.clampedSkipTarget(currentTime: 290, by: 30, duration: 300), 300)
        XCTAssertEqual(AudioPlayerEngine.clampedSkipTarget(currentTime: 5, by: -15, duration: 300), 0)
        XCTAssertEqual(AudioPlayerEngine.clampedSkipTarget(currentTime: 10, by: 30, duration: 0), 40)
        XCTAssertEqual(AudioPlayerEngine.clampedSeekTime(.nan, duration: 100), 0)
        XCTAssertEqual(AudioPlayerEngine.clampedSeekTime(-10, duration: 100), 0)
        XCTAssertEqual(AudioPlayerEngine.clampedSeekTime(500, duration: 100), 100)
        XCTAssertEqual(AudioPlayerEngine.clampedSeekTime(.infinity, duration: 100), 0)
    }
}
