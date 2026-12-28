import Foundation

private struct ITunesSearchResponse: Codable {
    let results: [ITunesSearchTrack]
}

private final class RequestConfirmation: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // The POST result is in Location. Don't make success depend on loading the web page.
        completionHandler(nil)
    }
}

private struct RequestFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class LemonWireRequestClient {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        self.session = URLSession(configuration: config)
    }

    /// Free public iTunes Search API — returns direct 30-second .m4a preview URLs with no Apple Music subscription needed.
    func searchCatalog(query: String, artistOnly: Bool = false) async throws -> [ITunesSearchTrack] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: trimmed),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "25")
        ]
        if artistOnly {
            components.queryItems?.append(URLQueryItem(name: "attribute", value: "artistTerm"))
        }
        guard let url = components.url else { return [] }
        let (data, _) = try await session.data(from: url)
        let decoded = try JSONDecoder().decode(ITunesSearchResponse.self, from: data)
        return decoded.results
    }

    /// Lightweight reachability check against the LemonWire phone request service (default port 4534).
    func pingRequestService(lemonWireBaseURL: String) async throws {
        let base = lemonWireBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: "\(base)/") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8

        let (_, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200...399).contains(http.statusCode) else {
            throw RequestFailure(message: "LemonWire returned HTTP \(http.statusCode)")
        }
    }

    /// Sends a song request directly to LemonWire's always-on phone request service (default port 4534).
    /// Matches remote.py POST / with form fields `song` and `artist`.
    func requestAddToLibrary(lemonWireBaseURL: String, songTitle: String, artistName: String) async throws -> String {
        let base = lemonWireBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: "\(base)/") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")

        var bodyComponents = URLComponents()
        bodyComponents.queryItems = [
            URLQueryItem(name: "song", value: songTitle),
            URLQueryItem(name: "artist", value: artistName)
        ]
        let bodyString = (bodyComponents.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        request.httpBody = Data(bodyString.utf8)

        let (_, response) = try await session.data(for: request, delegate: RequestConfirmation())
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200...399).contains(http.statusCode) else {
            throw RequestFailure(message: "LemonWire returned HTTP \(http.statusCode)")
        }
        let location = http.value(forHTTPHeaderField: "Location") ?? http.url?.absoluteString ?? ""
        let queryItems = URLComponents(string: location)?.queryItems ?? []
        let code = queryItems.first(where: { $0.name == "m" })?.value
        if code == nil, let previewCount = queryItems.first(where: { $0.name == "p" })?.value {
            return "Preview ready (\(previewCount) tracks)"
        }
        switch code {
        case "have": return "Already in library"
        case "dup": return "Already queued"
        case "ok", "added", "queued", "retry": return "Queued in LemonWire"
        case "full": throw RequestFailure(message: "LemonWire queue is full")
        case "off": throw RequestFailure(message: "LemonWire is not accepting requests")
        case "empty": throw RequestFailure(message: "LemonWire received an empty title")
        case "badlink": throw RequestFailure(message: "That link could not be opened")
        case "otherlink": throw RequestFailure(message: "Only YouTube Music and YouTube links work")
        case "gone": throw RequestFailure(message: "That preview expired")
        case "none": throw RequestFailure(message: "No songs were selected")
        case "removed": throw RequestFailure(message: "Removed from the queue")
        default: throw RequestFailure(message: "No confirmation from \(url.host ?? "LemonWire")")
        }
    }
}
