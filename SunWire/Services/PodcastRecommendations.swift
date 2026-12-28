import Foundation
import Combine

struct PodcastInterestPack: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let icon: String
    let triggers: [String]
}

struct RecommendedPodcast: Identifiable, Codable, Hashable {
    let show: PodcastShow
    let matchedTriggers: [String]
    let packNames: [String]
    let score: Int
    let discoveredAt: Date

    var id: Int { show.id }

    var reasonLine: String {
        if !matchedTriggers.isEmpty {
            return "Matched: " + matchedTriggers.prefix(3).joined(separator: " · ")
        }
        if let firstPack = packNames.first {
            return firstPack
        }
        return show.genre ?? "Recommended for you"
    }
}

private struct PodcastRecState: Codable {
    var disabledPackIds: [String]
    var customTriggers: [String]
    var dismissedShowIds: [Int]
    var dismissedFeedKeys: [String]
    var recommendations: [RecommendedPodcast]
    var triggerCursor: Int
    var lastScanAt: Date
}

@MainActor
final class PodcastRecommendationEngine: ObservableObject {
    @Published private(set) var recommendations: [RecommendedPodcast] = []
    @Published private(set) var disabledPackIds: Set<String> = []
    @Published private(set) var customTriggers: [String] = []
    @Published private(set) var isScanning: Bool = false
    @Published private(set) var lastScanAt: Date = .distantPast
    @Published private(set) var lastScanSummary: String = ""

    /// Periodic scan cadence (every 12 hours when online).
    private let scanInterval: TimeInterval = 12 * 60 * 60
    /// Number of trigger queries sampled per background scan pass (rotates across the entire trigger bank).
    private let triggersPerScan = 12
    /// Maximum cached recommendations stored on disk.
    private let maxCachedRecommendations = 75

    private var dismissedShowIds: Set<Int> = []
    private var dismissedFeedKeys: Set<String> = []
    private var triggerCursor: Int = 0
    private var retryAfter = Date.distantPast
    var scanDue: Bool {
        !isScanning && Date() >= retryAfter && Date().timeIntervalSince(lastScanAt) >= scanInterval
    }

    static let defaultPacks: [PodcastInterestPack] = [
        PodcastInterestPack(
            id: "music-pop-culture",
            name: "Music & Pop Culture",
            icon: "music.note.list",
            triggers: [
                "music history", "song exploder", "album breakdown", "classic rock history",
                "indie music podcast", "vinyl records", "music production", "songwriting",
                "one hit wonders", "rock documentary", "band stories", "90s music nostalgia",
                "80s music", "2000s pop culture", "country music history", "hip hop history",
                "guitar tone", "record collecting", "music trivia", "soundtracks and scores",
                "concert stories", "synthwave music", "pop music analysis"
            ]
        ),
        PodcastInterestPack(
            id: "retro-tech-gaming",
            name: "Retro Tech, Gaming & Dev",
            icon: "gamecontroller.fill",
            triggers: [
                "retro gaming", "video game history", "game design", "unreal engine",
                "indie game dev", "nintendo history", "vintage tech", "retro computing",
                "ipod classic", "hi-fi audio", "audiophile", "arcade history",
                "playstation history", "sound design", "pc hardware", "emulation",
                "gaming nostalgia", "console wars", "video game music", "diy electronics",
                "synthesizers", "homebrew games", "cyberpunk games"
            ]
        ),
        PodcastInterestPack(
            id: "weird-deep-history",
            name: "History & Weird History",
            icon: "clock.arrow.circlepath",
            triggers: [
                "weird history", "forgotten history", "ancient civilizations", "historical mysteries",
                "american history", "military history", "medieval history", "roman empire",
                "vikings history", "cold war espionage", "historical disasters", "biographies",
                "lost cities", "folklore history", "oddities in history", "secret history",
                "industrial revolution", "wild west history", "world war history", "shipwrecks"
            ]
        ),
        PodcastInterestPack(
            id: "science-space-how",
            name: "Science, Space & How Things Work",
            icon: "atom",
            triggers: [
                "astrophysics", "space exploration", "how stuff works", "quantum physics",
                "neuroscience", "engineering marvels", "deep sea exploration", "evolution biology",
                "astronomy", "paleontology", "chemistry stories", "futurism",
                "science mysteries", "weird science", "nasa missions", "black holes",
                "math puzzles", "earth science", "materials science", "inventions"
            ]
        ),
        PodcastInterestPack(
            id: "true-crime-investigations",
            name: "True Crime, Heists & Investigations",
            icon: "magnifyingglass.circle.fill",
            triggers: [
                "investigative journalism", "unsolved mysteries", "heists and robberies", "con artists",
                "white collar crime", "cybercrime", "dark web stories", "corporate scandals",
                "cold cases", "forensic science", "spycraft and intelligence", "cults documentary",
                "financial scams", "missing persons", "art theft", "true crime deep dive",
                "courtroom drama", "organized crime history", "internet mysteries", "whistleblowers"
            ]
        ),
        PodcastInterestPack(
            id: "comedy-banter",
            name: "Comedy, Banter & Storytelling",
            icon: "theatermasks.fill",
            triggers: [
                "improv comedy", "comedy banter", "funny storytelling", "standup comedians",
                "satire podcast", "absurd humor", "nerd comedy", "pop culture comedy",
                "comedy interviews", "sketch comedy", "funny history", "hilarious stories",
                "comedy trivia", "roast comedy", "late night banter", "quirky storytelling"
            ]
        ),
        PodcastInterestPack(
            id: "paranormal-unexplained",
            name: "Paranormal, UFOs & Unexplained",
            icon: "sparkles",
            triggers: [
                "unexplained phenomena", "ufo sightings", "uap disclosure", "high strangeness",
                "cryptids", "ghost stories", "paranormal investigation", "urban legends",
                "supernatural encounters", "time slips", "glitch in the matrix", "cryptozoology",
                "haunted history", "mysterious disappearances", "ancient mysteries", "conspiracy theories",
                "folklore monsters", "extraterrestrial", "occult history", "creepy mysteries"
            ]
        ),
        PodcastInterestPack(
            id: "movies-tv-scifi",
            name: "Movies, TV, Sci-Fi & Fantasy",
            icon: "film.fill",
            triggers: [
                "film criticism", "movie breakdown", "behind the scenes movies", "sci-fi lore",
                "fantasy worldbuilding", "cult classic movies", "horror movie podcast", "screenwriting",
                "tv show recaps", "movie trivia", "80s 90s movies", "cinematography",
                "box office history", "animation history", "directors commentary", "comic book lore",
                "star wars lore", "dystopian fiction", "book to movie", "soundtrack analysis"
            ]
        ),
        PodcastInterestPack(
            id: "psychology-philosophy",
            name: "Psychology, Philosophy & Mind",
            icon: "brain.head.profile",
            triggers: [
                "behavioral psychology", "cognitive bias", "stoicism", "philosophy explained",
                "decision making", "human nature", "mental models", "habit building",
                "creativity process", "sleep science", "critical thinking", "social psychology",
                "evolutionary psychology", "perception and illusion", "memory science", "focus and productivity",
                "modern philosophy", "ethics dilemmas"
            ]
        ),
        PodcastInterestPack(
            id: "ai-tech-startups",
            name: "AI, Tech & Builders",
            icon: "cpu.fill",
            triggers: [
                "artificial intelligence", "machine learning", "indie hackers", "startup founder stories",
                "silicon valley history", "open source software", "linux podcast", "cybersecurity",
                "digital privacy", "software engineering", "product design", "robotics",
                "tech deep dive", "future of ai", "developer stories", "bootstrapped startups",
                "internet history", "hardware hacking"
            ]
        ),
        PodcastInterestPack(
            id: "business-economics",
            name: "Business, Money & Economics",
            icon: "chart.line.uptrend.xyaxis",
            triggers: [
                "business breakdowns", "company history", "brand stories", "freakonomics",
                "behavioral economics", "investing stories", "market crashes", "personal finance",
                "marketing psychology", "entrepreneurship", "supply chain stories", "media business",
                "economic history", "billion dollar mistakes", "industry deep dive"
            ]
        ),
        PodcastInterestPack(
            id: "sports-outdoors-adventure",
            name: "Sports, Outdoors & Adventure",
            icon: "figure.hiking",
            triggers: [
                "survival stories", "adventure expeditions", "national parks", "mountaineering",
                "backpacking and hiking", "sports history", "motorsport racing", "extreme sports",
                "football analysis", "basketball history", "baseball stories", "outdoor gear",
                "wilderness survival", "fitness science", "endurance athletes", "ocean voyages"
            ]
        )
    ]

    private var cacheURL: URL {
        let fm = FileManager.default
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("lemonwire_podcast_interest_recs_v1.json")
    }

    init() {
        loadFromDisk()
    }

    var activePacks: [PodcastInterestPack] {
        Self.defaultPacks.filter { !disabledPackIds.contains($0.id) }
    }

    var allActiveTriggers: [String] {
        var result: [String] = []
        var seen: Set<String> = []
        for raw in customTriggers {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = clean.lowercased()
            if !clean.isEmpty, seen.insert(key).inserted {
                result.append(clean)
            }
        }
        let packs = activePacks
        for index in 0..<(packs.map { $0.triggers.count }.max() ?? 0) {
            for pack in packs where index < pack.triggers.count {
                let term = pack.triggers[index]
                let key = term.lowercased()
                if seen.insert(key).inserted {
                    result.append(term)
                }
            }
        }
        return result
    }

    var totalActiveTriggerCount: Int {
        allActiveTriggers.count
    }

    func isPackEnabled(_ packId: String) -> Bool {
        !disabledPackIds.contains(packId)
    }

    func togglePack(_ packId: String) {
        if disabledPackIds.contains(packId) {
            disabledPackIds.remove(packId)
        } else {
            disabledPackIds.insert(packId)
        }
        saveToDisk()
    }

    func addCustomTriggers(rawInput: String) {
        let parts = rawInput
            .components(separatedBy: CharacterSet(charactersIn: ",;\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }
        var existing = Set(customTriggers.map { $0.lowercased() })
        for part in parts where existing.insert(part.lowercased()).inserted {
            customTriggers.insert(part, at: 0)
        }
        saveToDisk()
    }

    func removeCustomTrigger(_ trigger: String) {
        customTriggers.removeAll { $0.caseInsensitiveCompare(trigger) == .orderedSame }
        saveToDisk()
    }

    func dismiss(_ rec: RecommendedPodcast) {
        dismissedShowIds.insert(rec.show.id)
        dismissedFeedKeys.insert(rec.show.feedKey)
        recommendations.removeAll { $0.show.id == rec.show.id || $0.show.feedKey == rec.show.feedKey }
        saveToDisk()
    }

    func visibleRecommendations(excluding subscriptions: [PodcastShow]) -> [RecommendedPodcast] {
        let subFeeds = Set(subscriptions.map(\.feedKey))
        let subIds = Set(subscriptions.map(\.id))
        return recommendations.filter { rec in
            !subFeeds.contains(rec.show.feedKey)
                && !subIds.contains(rec.show.id)
                && !dismissedShowIds.contains(rec.show.id)
                && !dismissedFeedKeys.contains(rec.show.feedKey)
        }
    }

    /// Re-shuffles the top of the cached recommendations so the user can browse fresh picks offline.
    func shuffleCachedRecommendations() {
        guard recommendations.count > 6 else { return }
        let topBand = Array(recommendations.prefix(24)).shuffled()
        let rest = Array(recommendations.dropFirst(24)).shuffled()
        recommendations = topBand + rest
        saveToDisk()
    }

    /// Periodically scans Apple Podcasts using rotating batches of trigger words + library signals.
    func scanIfDue(
        using store: PodcastStore,
        audiobooks: [Album] = [],
        force: Bool = false
    ) async {
        guard !isScanning, force || scanDue else { return }
        isScanning = true
        retryAfter = Date().addingTimeInterval(900)
        defer { isScanning = false }

        // Build complete active trigger pool (custom + enabled packs + dynamic library terms)
        var queryPool = allActiveTriggers
        let dynamicTerms = extractLibraryTriggers(subscriptions: store.subscriptions, audiobooks: audiobooks)
        for term in dynamicTerms where !queryPool.contains(where: { $0.caseInsensitiveCompare(term) == .orderedSame }) {
            queryPool.append(term)
        }
        guard !queryPool.isEmpty else { return }

        // Pick a rotating batch of trigger terms so every periodic scan explores new corners of the bank
        var batch: [String] = []
        // Always include up to 3 custom triggers & 2 dynamic library triggers for high personal relevance
        for custom in customTriggers.shuffled().prefix(3) {
            batch.append(custom)
        }
        for dyn in dynamicTerms.shuffled().prefix(2) where !batch.contains(dyn) {
            batch.append(dyn)
        }

        let remainingSlots = max(6, triggersPerScan - batch.count)
        let start = triggerCursor % queryPool.count
        for offset in 0..<remainingSlots {
            let candidate = queryPool[(start + offset) % queryPool.count]
            if !batch.contains(where: { $0.caseInsensitiveCompare(candidate) == .orderedSame }) {
                batch.append(candidate)
            }
        }
        let nextCursor = (start + remainingSlots) % queryPool.count

        let followedFeeds = Set(store.subscriptions.map(\.feedKey))
        let followedIds = Set(store.subscriptions.map(\.id))

        // Map trigger -> pack name for readable reason labels
        var triggerToPack: [String: String] = [:]
        for pack in activePacks {
            for t in pack.triggers {
                triggerToPack[t.lowercased()] = pack.name
            }
        }

        // Accumulate candidates by feedKey, preserving any existing cached recs with slight decay
        struct Candidate {
            var show: PodcastShow
            var triggers: Set<String>
            var packs: Set<String>
            var score: Int
            var discoveredAt: Date
        }

        var candidatesByFeed: [String: Candidate] = [:]
        for existing in recommendations {
            guard !followedFeeds.contains(existing.show.feedKey),
                  !followedIds.contains(existing.show.id),
                  !dismissedShowIds.contains(existing.show.id),
                  !dismissedFeedKeys.contains(existing.show.feedKey) else { continue }
            candidatesByFeed[existing.show.feedKey] = Candidate(
                show: existing.show,
                triggers: Set(existing.matchedTriggers),
                packs: Set(existing.packNames),
                score: max(1, existing.score * 3 / 4),
                discoveredAt: existing.discoveredAt
            )
        }

        // Precompute lowercased trigger tokens for multi-trigger cross-scoring
        let activeLowerTriggers = queryPool.map { ($0, $0.lowercased()) }
        var hitsThisPass = 0

        var successfulQueries = 0
        for term in batch {
            guard !Task.isCancelled else { return }
            if successfulQueries > 0 {
                do { try await Task.sleep(for: .seconds(7)) } catch { return }
            }
            guard let found = try? await store.searchDirectory(query: term) else { break }
            successfulQueries += 1
            let isCustom = customTriggers.contains { $0.caseInsensitiveCompare(term) == .orderedSame }
            let isDynamic = dynamicTerms.contains { $0.caseInsensitiveCompare(term) == .orderedSame }

            for (rank, show) in found.prefix(8).enumerated() {
                let key = show.feedKey
                guard !followedFeeds.contains(key),
                      !followedIds.contains(show.id),
                      !dismissedShowIds.contains(show.id),
                      !dismissedFeedKeys.contains(show.feedKey),
                      !show.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

                let haystack = "\(show.title) \(show.author) \(show.genre ?? "")".lowercased()
                var matched: Set<String> = [term]
                var matchedPacks: Set<String> = []
                if let pName = triggerToPack[term.lowercased()] {
                    matchedPacks.insert(pName)
                } else if isCustom {
                    matchedPacks.insert("Your Trigger")
                } else if isDynamic {
                    matchedPacks.insert("Your Library")
                }

                // Cross-score against the full trigger bank for bonus relevance
                var bonusScore = 0
                for (orig, lower) in activeLowerTriggers where lower.count >= 4 {
                    if haystack.contains(lower) {
                        matched.insert(orig)
                        if let pName = triggerToPack[lower] {
                            matchedPacks.insert(pName)
                        }
                        bonusScore += 3
                        if matched.count >= 6 { break }
                    }
                }

                let basePoints = max(2, 10 - rank) + (isCustom ? 6 : 0) + (isDynamic ? 4 : 0) + bonusScore
                hitsThisPass += 1

                if var existing = candidatesByFeed[key] {
                    existing.triggers.formUnion(matched)
                    existing.packs.formUnion(matchedPacks)
                    existing.score += basePoints
                    existing.discoveredAt = Date()
                    candidatesByFeed[key] = existing
                } else {
                    candidatesByFeed[key] = Candidate(
                        show: show,
                        triggers: matched,
                        packs: matchedPacks,
                        score: basePoints,
                        discoveredAt: Date()
                    )
                }
            }


        }

        guard !Task.isCancelled else { return }

        guard successfulQueries > 0 else {
            lastScanSummary = "Couldn’t reach Apple Podcasts. Your saved picks are still available."
            return
        }
        triggerCursor = nextCursor
        var seenIDs = Set<Int>()
        let ranked = candidatesByFeed.values
            .sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                return a.discoveredAt > b.discoveredAt
            }
            .filter { seenIDs.insert($0.show.id).inserted && !dismissedShowIds.contains($0.show.id) && !dismissedFeedKeys.contains($0.show.feedKey) }
            .prefix(maxCachedRecommendations)
            .map { c in
                RecommendedPodcast(
                    show: c.show,
                    matchedTriggers: Array(c.triggers).sorted(),
                    packNames: Array(c.packs).sorted(),
                    score: c.score,
                    discoveredAt: c.discoveredAt
                )
            }

        recommendations = ranked
        lastScanAt = Date()
        lastScanSummary = "Scanned \(successfulQueries) triggers · \(ranked.count) shows ready"
        if hitsThisPass == 0 && ranked.isEmpty {
            lastScanSummary = "No new shows found. Try another keyword."
        }
        saveToDisk()
    }

    /// Pulls live interest keywords from the user's followed podcasts and Navidrome audiobooks.
    private func extractLibraryTriggers(subscriptions: [PodcastShow], audiobooks: [Album]) -> [String] {
        var terms: [String] = []
        var seen: Set<String> = []
        let stopWords: Set<String> = [
            "the", "and", "with", "from", "that", "this", "podcast", "show", "audio", "book",
            "audiobook", "unabridged", "volume", "part", "edition", "series", "stories", "daily"
        ]

        func append(_ raw: String) {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = clean.lowercased()
            guard clean.count >= 3, !stopWords.contains(lower), seen.insert(lower).inserted else { return }
            terms.append(clean)
        }

        for show in subscriptions.prefix(12) {
            if let g = show.genre, !g.isEmpty { append(g) }
            if !show.author.isEmpty && show.author.count <= 32 { append(show.author) }
        }
        for book in audiobooks.prefix(20) {
            if !book.artist.isEmpty && book.artist != "Unknown Artist" && book.artist.count <= 36 {
                append(book.artist)
            }
            let words = book.name
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 5 && !stopWords.contains($0.lowercased()) }
            if let firstSignificant = words.first {
                append(firstSignificant)
            }
        }
        return terms
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: cacheURL),
              let decoded = try? JSONDecoder().decode(PodcastRecState.self, from: data) else {
            return
        }
        disabledPackIds = Set(decoded.disabledPackIds)
        customTriggers = decoded.customTriggers
        dismissedShowIds = Set(decoded.dismissedShowIds)
        dismissedFeedKeys = Set(decoded.dismissedFeedKeys)
        recommendations = decoded.recommendations
        triggerCursor = decoded.triggerCursor
        lastScanAt = decoded.lastScanAt
    }

    private func saveToDisk() {
        let state = PodcastRecState(
            disabledPackIds: Array(disabledPackIds),
            customTriggers: customTriggers,
            dismissedShowIds: Array(dismissedShowIds),
            dismissedFeedKeys: Array(dismissedFeedKeys),
            recommendations: recommendations,
            triggerCursor: triggerCursor,
            lastScanAt: lastScanAt
        )
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }
}
