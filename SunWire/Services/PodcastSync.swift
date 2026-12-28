import Foundation
import Security
import CryptoKit

struct PodcastPairing: Codable {
    let host: String
    let secret: String

    var valid: Bool {
        let parts = host.components(separatedBy: ".")
        return parts.count == 4 && parts[0] == "100" && (64...127).contains(Int(parts[1]) ?? -1)
            && parts.compactMap { UInt8($0) }.map { String($0) }.joined(separator: ".") == host
            && secret.utf8.count >= 24 && secret.utf8.allSatisfy { (33...126).contains($0) }
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.LocalValue05X.lemonwire.podcasts",
         kSecAttrAccount as String: "sync"]
    }

    static func load() -> Self? {
        var request = query
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save() throws {
        guard valid else { throw URLError(.badURL) }
        let values: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(self),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var result = SecItemUpdate(Self.query as CFDictionary, values as CFDictionary)
        if result == errSecItemNotFound {
            result = SecItemAdd(Self.query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard result == errSecSuccess else { throw URLError(.cannotCreateFile) }
    }

    static func clear() -> Bool {
        let code = SecItemDelete(query as CFDictionary)
        return code == errSecSuccess || code == errSecItemNotFound
    }
}

private final class NoPodcastRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum PodcastSyncError: Error, Equatable {
    case rejected(statusCode: Int)
    case authFailed
    case badURL
    case invalidResponse
}

struct PodcastChange: Codable {
    let kind: String
    let item: String
    let event: String
    let device: String
    let chapter: String
    var base: Int?
    var revision: Int?
    var received: Double?
    let position: Double
    let played: Bool?
    let show: PodcastShow?
    let followed: Bool?

    var episodes: [PodcastEpisode]?
    var speed: Float?
    var oldest: Bool?

    static let queueID = String(repeating: "0", count: 64)
    static let maxPayloadBytes = 3_500_000

    static func library(_ kind: String, _ id: String, episodes: [PodcastEpisode]? = nil,
                        speed: Float? = nil, oldest: Bool? = nil) -> Self {
        Self(kind: kind, item: id, event: UUID().uuidString, device: "iphone", chapter: "0",
             position: 0, played: nil, show: nil, followed: nil, episodes: episodes,
             speed: speed, oldest: oldest).normalizedForSync()
    }

    var key: String { kind + "/" + item }

    static func follow(_ show: PodcastShow, _ value: Bool) -> Self {
        let normalized = show.normalizedForSync()
        let id = SHA256.hash(data: Data(normalized.feedKey.utf8)).map { String(format: "%02x", $0) }.joined()
        return Self(kind: "follow", item: id, event: UUID().uuidString, device: "iphone",
                    chapter: "0", position: 0, played: nil, show: normalized, followed: value)
    }

    static func progress(_ key: String, _ seconds: Double, _ played: Bool) -> Self {
        let safePos = (seconds.isFinite && seconds >= 0) ? seconds : 0
        return Self(kind: "episode", item: String(key.dropFirst(4)), event: UUID().uuidString, device: "iphone",
                    chapter: "0", position: safePos, played: played, show: nil, followed: nil)
    }

    func normalizedForSync() -> Self {
        let safePos = (position.isFinite && position >= 0) ? position : 0
        let safeSpeed = speed.map { PodcastEpisode.sanitizedSpeed($0) }
        let safeShow = show?.normalizedForSync()
        let safeEpisodes = episodes?.map { $0.normalizedForSync() }
        var copy = Self(
            kind: kind,
            item: item,
            event: event,
            device: device,
            chapter: chapter,
            base: base,
            revision: revision,
            received: received,
            position: safePos,
            played: played,
            show: safeShow,
            followed: followed,
            episodes: safeEpisodes,
            speed: safeSpeed,
            oldest: oldest
        )
        if copy.kind == "queue", let fullList = copy.episodes, !fullList.isEmpty {
            let encoder = JSONEncoder()
            if let encoded = try? encoder.encode(copy), encoded.count >= Self.maxPayloadBytes {
                var low = 0
                var high = fullList.count
                while low < high {
                    let mid = (low + high + 1) / 2
                    copy.episodes = Array(fullList.prefix(mid))
                    if let data = try? encoder.encode(copy), data.count < Self.maxPayloadBytes {
                        low = mid
                    } else {
                        high = mid - 1
                    }
                }
                copy.episodes = Array(fullList.prefix(low))
            }
        }
        return copy
    }
}

struct PodcastJournal: Codable {
    var cursor = 0
    var library: [String: PodcastChange]?
    var versions: [String: Int] = [:]
    var pending: [String: PodcastChange] = [:]
    // Retry the identical request after a lost response, even if another local save arrived.
    var sending: PodcastChange?

    mutating func enqueue(_ change: PodcastChange, seed: Bool = false) {
        let key = change.key
        if seed && (versions[key] != nil || pending[key] != nil || sending?.key == key) { return }
        var outgoing = change.normalizedForSync()
        outgoing.base = versions[key] ?? 0
        pending[key] = outgoing
    }

    mutating func next() -> PodcastChange? {
        if let current = sending {
            let normalized = current.normalizedForSync()
            sending = normalized
            return normalized
        }
        guard let key = pending.keys.sorted().first else { return nil }
        sending = pending.removeValue(forKey: key)?.normalizedForSync()
        return sending
    }

    mutating func dropRejected(_ change: PodcastChange) {
        if sending?.event == change.event || sending?.key == change.key {
            sending = nil
        }
    }

    mutating func accept(_ row: PodcastChange) -> Bool {
        guard let revision = row.revision, revision > (versions[row.key] ?? 0) else { return false }
        versions[row.key] = revision
        if row.event == sending?.event {
            sending = nil
            if pending[row.key] != nil {
                pending[row.key]?.base = revision
                return false
            }
        } else {
            // A newer server revision always defeats a stale offline edit.
            if row.key == sending?.key { sending = nil }
            pending.removeValue(forKey: row.key)
        }
        return true
    }
}

struct PodcastTransport {
    let pairing: PodcastPairing
    private static let session = URLSession(configuration: .ephemeral, delegate: NoPodcastRedirect(), delegateQueue: nil)

    func exchange(since: Int, sending: PodcastChange? = nil) async throws -> [PodcastChange] {
        guard pairing.valid,
              let url = URL(string: "http://\(pairing.host):14535/podcasts?since=\(since)") else {
            throw PodcastSyncError.badURL
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("Bearer " + pairing.secret, forHTTPHeaderField: "Authorization")
        if let sending {
            let normalized = sending.normalizedForSync()
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(normalized)
        }
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 403 { throw PodcastSyncError.authFailed }
        if sending != nil && (http.statusCode == 400 || http.statusCode == 422) {
            throw PodcastSyncError.rejected(statusCode: http.statusCode)
        }
        guard http.statusCode == 200 || (sending != nil && http.statusCode == 409) else {
            throw URLError(.badServerResponse)
        }
        let decoder = JSONDecoder()
        if let sending {
            let row = try decoder.decode(PodcastChange.self, from: data)
            guard row.key == sending.key, row.revision != nil else { throw PodcastSyncError.invalidResponse }
            return [row]
        }
        return try decoder.decode([PodcastChange].self, from: data)
    }
}
