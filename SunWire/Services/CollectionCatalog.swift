import Foundation

struct MusicCollection: Decodable, Identifiable {
    let id, title, subtitle, art: String
}

struct CollectionTrack: Decodable, Identifiable {
    let id: Int
    let title, artist: String
    let owned, queued: Bool

    /// Strips YouTube Music / streaming noise (remaster tags, "(Official Video)", " - Topic", etc.)
    /// so iTunes catalog search and title/artist comparison reliably match studio tracks.
    static func stripNoise(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            #"\s*[\(\[](?:official|music\s*video|lyric|lyrics|audio|video|hd|hq|4k|visualizer|remaster(?:ed)?|live|radio\s*edit|single\s*version|album\s*version|explicit|clean|bonus\s*track|deluxe|extended|acoustic|mono|stereo|from\s+["“'].*|feat\.?.*|ft\.?.*|featuring.*|\d{4}\s*remaster(?:ed)?)[^\)\]]*[\)\]]"#,
            #"\s*[-–—|]\s*(?:official.*|lyric.*|audio|video|remaster(?:ed)?.*|\d{4}\s*remaster.*|radio\s*edit|single\s*version|album\s*version|live.*|topic)$"#,
            #"\s+(?:feat\.?|ft\.?|featuring)\s+.*$"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(s.startIndex..<s.endIndex, in: s)
                s = regex.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: "")
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func primaryArtist(_ raw: String) -> String {
        var s = stripNoise(raw)
        for sep in [" • ", " · ", ",", " & ", " x ", " X ", " / ", ";"] {
            if let range = s.range(of: sep) {
                let candidate = String(s[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty {
                    s = candidate
                    break
                }
            }
        }
        if s.lowercased().hasSuffix("vevo") && s.count > 4 {
            s = String(s.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    var searchQuery: String {
        let cleanTitle = Self.stripNoise(title)
        let cleanArtist = Self.primaryArtist(artist)
        let baseTitle = cleanTitle.isEmpty ? title : cleanTitle
        if cleanArtist.isEmpty || cleanArtist.caseInsensitiveCompare("Various Artists") == .orderedSame {
            return baseTitle
        }
        return "\(baseTitle) \(cleanArtist)"
    }

    var fallbackTitleQuery: String {
        let cleanTitle = Self.stripNoise(title)
        return cleanTitle.isEmpty ? title : cleanTitle
    }

    func bestPreviewMatch(in samples: [ITunesSearchTrack]) -> ITunesSearchTrack? {
        let previewable = samples.filter { ($0.previewUrl ?? "").isEmpty == false }
        guard !previewable.isEmpty else { return nil }

        func norm(_ text: String) -> String {
            TrackMatcher.clean(Self.stripNoise(text))
        }
        func tokens(_ text: String) -> Set<String> {
            let folded = Self.stripNoise(text)
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .lowercased()
            let words = folded.components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 2 }
            return Set(words)
        }

        let targetTitle = norm(title)
        let targetRawTitle = TrackMatcher.clean(title)
        let targetTitleTokens = tokens(title)
        let targetArtist = TrackMatcher.clean(Self.primaryArtist(artist))
        let targetArtistTokens = tokens(artist)
        let targetTitleLower = title.lowercased()
        let spamTerms = ["karaoke", "tribute", "ringtone", "8-bit", "lullaby", "instrumental cover", "originally performed"]

        var bestTrack: ITunesSearchTrack? = nil
        var bestScore = 0

        for sample in previewable {
            let sampleTitle = norm(sample.trackName)
            let sampleRawTitle = TrackMatcher.clean(sample.trackName)
            let sampleTitleTokens = tokens(sample.trackName)
            let sampleArtist = TrackMatcher.clean(Self.primaryArtist(sample.artistName))
            let sampleFullArtist = TrackMatcher.clean(sample.artistName)
            let sampleArtistTokens = tokens(sample.artistName)

            let titleExact = (!targetTitle.isEmpty && targetTitle == sampleTitle)
                || (!targetRawTitle.isEmpty && targetRawTitle == sampleRawTitle)
            let titlePrefixOrContains = !targetTitle.isEmpty && !sampleTitle.isEmpty
                && (sampleTitle.contains(targetTitle) || targetTitle.contains(sampleTitle))
            let titleOverlap: Double = {
                guard !targetTitleTokens.isEmpty else { return 0 }
                let common = targetTitleTokens.intersection(sampleTitleTokens).count
                return Double(common) / Double(targetTitleTokens.count)
            }()

            let artistMatches: Bool = {
                if targetArtist.isEmpty { return true }
                if sampleArtist == targetArtist || sampleFullArtist == targetArtist { return true }
                if !sampleArtist.isEmpty && (sampleArtist.hasPrefix(targetArtist) || targetArtist.hasPrefix(sampleArtist)) { return true }
                if !sampleFullArtist.isEmpty && (sampleFullArtist.contains(targetArtist) || targetArtist.contains(sampleArtist)) { return true }
                return !targetArtistTokens.intersection(sampleArtistTokens).isEmpty
            }()

            var score = 0
            if titleExact && artistMatches {
                score = 100
            } else if titlePrefixOrContains && artistMatches {
                score = 82
            } else if titleExact {
                score = 65
            } else if titleOverlap >= 0.6 && artistMatches {
                score = 55
            } else if titleOverlap >= 0.75 {
                score = 40
            }

            let sampleLower = "\(sample.trackName) \(sample.artistName)".lowercased()
            for spam in spamTerms where sampleLower.contains(spam) && !targetTitleLower.contains(spam) {
                score -= 40
            }

            if score > bestScore {
                bestScore = score
                bestTrack = sample
            }
        }

        return bestScore >= 35 ? bestTrack : nil
    }

    func matches(_ sample: ITunesSearchTrack) -> Bool {
        bestPreviewMatch(in: [sample]) != nil
    }
}

struct CollectionContents: Decodable {
    let token: String
    let tracks: [CollectionTrack]
}

struct CollectionReceipt: Decodable {
    let added, owned: [Int]
}

struct CatalogFailure: Decodable, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

extension LemonWireRequestClient {
    func catalog<T: Decodable>(_ fields: [String: String]) async throws -> T {
        guard let creds = ServerCredentials.load(),
              let base = URL(string: creds.requestServiceURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))) else {
            throw CatalogFailure(message: "Check your LemonWire request address.")
        }
        let url = base.appendingPathComponent("catalog")
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(fields)
        let (data, response) = try await URLSession.shared.data(for: request)
        let decoder = JSONDecoder()
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw (try? decoder.decode(CatalogFailure.self, from: data))
                ?? CatalogFailure(message: "Couldn’t reach the LemonWire catalog.")
        }
        return try decoder.decode(T.self, from: data)
    }
}
