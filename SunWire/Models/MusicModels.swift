import Foundation
import Security

struct ServerCredentials: Codable, Equatable {
    var navidromeURL: String
    var lemonWireURL: String
    var username: String
    var password: String

    var requestServiceURL: String {
        let trimmedNav = navidromeURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let trimmedLemon = lemonWireURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        return URL(string: trimmedNav)?.host == URL(string: Self.defaultNavidromeURL)?.host
            ? Self.defaultLemonWireURL : trimmedLemon
    }

    static let storageKey = "sunwire_credentials_v1"
    private static let keychainService = "com.LocalValue05X.lemonwire"

    static func save(_ creds: ServerCredentials) {
        guard let data = try? JSONEncoder().encode(creds) else { return }
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: storageKey
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        var status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = baseQuery
            for (k, v) in attributes { addQuery[k] = v }
            status = SecItemAdd(addQuery as CFDictionary, nil)
        }
        if status == errSecSuccess {
            UserDefaults.standard.removeObject(forKey: storageKey)
        }
    }

    static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: storageKey
        ]
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.removeObject(forKey: storageKey)
    }

    static func load() -> ServerCredentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: storageKey,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        var data: Data?
        var cameFromDefaults = false
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
           let keychainData = item as? Data {
            data = keychainData
        } else if let defaultsData = UserDefaults.standard.data(forKey: storageKey) {
            data = defaultsData
            cameFromDefaults = true
        }
        guard let raw = data,
              var saved = try? JSONDecoder().decode(Self.self, from: raw) else { return nil }
        let original = saved
        for host in ["LocalValue02X", "LocalValue03X"] {
            if saved.navidromeURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) == "http://\(host):4533" {
                saved.navidromeURL = defaultNavidromeURL
            }
            if saved.lemonWireURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) == "http://\(host):4534" {
                saved.lemonWireURL = defaultLemonWireURL
            }
        }
        if saved != original || cameFromDefaults {
            save(saved)
        }
        return saved
    }

    static let defaultNavidromeURL = "http://LocalValue04X:4533"
    static let defaultLemonWireURL = "http://LocalValue04X:4534"
}

struct Song: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let albumId: String?
    let artistId: String?
    let coverArt: String?
    let duration: Int
    let track: Int?
    let year: Int?
    let genre: String?
    let suffix: String?
    var starred: Bool

    var formattedDuration: String {
        let mins = duration / 60
        let secs = duration % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

struct Album: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let artist: String
    let artistId: String?
    let coverArt: String?
    let songCount: Int
    let duration: Int
    let year: Int?
    let genre: String?
    var starred: Bool
}

struct Artist: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let albumCount: Int
    let coverArt: String?
    var starred: Bool
}

struct Playlist: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    let songCount: Int
    let duration: Int
    let coverArt: String?
    let comment: String?
}

struct DiscoverTrack: Identifiable, Codable, Hashable {
    let id: Int
    let title: String
    let artist: String
    let album: String
    let previewUrl: String
    let artworkUrl: String
    let durationSeconds: Int

    var artworkHighResURL: URL? {
        URL(string: artworkUrl.replacingOccurrences(of: "100x100bb", with: "400x400bb"))
    }
}

struct DiscoverPlaylist: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let coverArtworkUrl: String?
    let tracks: [DiscoverTrack]

    var coverURL: URL? {
        guard let raw = coverArtworkUrl else { return nil }
        return URL(string: raw.replacingOccurrences(of: "100x100bb", with: "500x500bb"))
    }
}

struct DiscoverDayPlan: Codable, Identifiable {
    let dateKey: String        // "yyyy-MM-dd"
    let generatedAt: Date
    let playlists: [DiscoverPlaylist]

    var id: String { dateKey }
}

struct ITunesSearchTrack: Identifiable, Codable, Hashable {
    let trackId: Int
    let trackName: String
    let artistName: String
    let collectionName: String?
    let previewUrl: String?
    let artworkUrl100: String?
    let trackTimeMillis: Int?

    var id: Int { trackId }

    var artworkHighResURL: URL? {
        guard let raw = artworkUrl100 else { return nil }
        return URL(string: raw.replacingOccurrences(of: "100x100bb", with: "300x300bb"))
    }
}

struct LyricLine: Identifiable, Hashable, Codable {
    let id: UUID
    let time: Double?   // nil if unsynced plain lyrics
    let text: String

    init(id: UUID = UUID(), time: Double?, text: String) {
        self.id = id
        self.time = time
        self.text = text
    }

    enum CodingKeys: String, CodingKey {
        case time, text
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = UUID()
        self.time = try c.decodeIfPresent(Double.self, forKey: .time)
        self.text = try c.decode(String.self, forKey: .text)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(time, forKey: .time)
        try c.encode(text, forKey: .text)
    }
}

struct NewMusicEntry: Identifiable, Codable, Hashable {
    let id: String          // normalized "title|artist"
    let title: String
    let artist: String
    let album: String
    let artworkUrl: String?
    let addedAt: Date
}

struct PendingPlaylistAddition: Identifiable, Codable, Hashable {
    let id: String          // "\(playlistId)|\(trackKey)"
    let playlistId: String
    let playlistName: String
    let trackKey: String    // normalized "title|artist"
    let title: String
    let artist: String
    let addedAt: Date
}

enum RepeatMode: String, Codable, CaseIterable {
    case off
    case all
    case one
}

enum SearchScope: String, CaseIterable {
    case library = "In Your Library"
    case lemonWire = "Search LemonWire"
}

enum TrackMatcher {
    static func clean(_ text: String) -> String {
        String(
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .lowercased()
                .filter { $0.isLetter || $0.isNumber }
        )
    }

    static func normalizedKey(title: String, artist: String) -> String {
        "\(clean(title))|\(clean(artist))"
    }

    static func matches(titleA: String, artistA: String, titleB: String, artistB: String) -> Bool {
        let tA = clean(titleA)
        let tB = clean(titleB)
        guard !tA.isEmpty, tA == tB else { return false }
        let aA = clean(artistA)
        let aB = clean(artistB)
        if aA.isEmpty || aB.isEmpty || aA == aB { return true }
        return aA.hasPrefix(aB) || aB.hasPrefix(aA)
    }
}
