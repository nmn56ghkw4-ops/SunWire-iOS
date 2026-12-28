import Foundation

struct TranscriptLine: Identifiable {
    let id: Int
    let start: Double?
    let text: String
}

enum PodcastExtras {
    private struct ChapterFile: Decodable {
        struct Marker: Decodable { let startTime: Double; let title: String? }
        let chapters: [Marker]
    }

    private struct Transcript: Decodable {
        struct Segment: Decodable { let startTime: Double?; let body: String }
        let segments: [Segment]
    }

    private static let maxBytes = 8_000_000
    private static let cueRegex = try? NSRegularExpression(
        pattern: #"(?m)^\s*(?:\d{1,2}:)?\d{2}:\d{2}(?:[.,]\d{1,3})?\s*-->"#
    )

    private static func fetch(_ raw: String) async throws -> Data {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { throw URLError(.badURL) }
        let request = URLRequest(url: url, timeoutInterval: 20)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.expectedContentLength <= Int64(maxBytes),
              data.count <= maxBytes else { throw URLError(.badServerResponse) }
        return data
    }

    static func parseChapters(data: Data, duration: Int) throws -> [ChapterMarker] {
        let rows = try JSONDecoder().decode(ChapterFile.self, from: data).chapters
            .filter { $0.startTime.isFinite && $0.startTime >= 0 && (duration == 0 || $0.startTime < Double(duration)) }
            .sorted { $0.startTime < $1.startTime }
        return rows.enumerated().map { index, marker in
            let end = index + 1 < rows.count ? rows[index + 1].startTime : Double(duration)
            return ChapterMarker(id: index, title: marker.title ?? "Chapter \(index + 1)",
                                 startTime: marker.startTime, endTime: max(end, marker.startTime))
        }
    }

    static func chapters(_ raw: String, duration: Int) async throws -> [ChapterMarker] {
        let data = try await fetch(raw)
        return try parseChapters(data: data, duration: duration)
    }

    static func parseTranscript(data: Data) -> [TranscriptLine] {
        if let parsed = try? JSONDecoder().decode(Transcript.self, from: data) {
            return parsed.segments.enumerated().map { TranscriptLine(id: $0.offset, start: $0.element.startTime, text: $0.element.body) }
        }
        let source = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r", with: "")
        let fullRange = NSRange(source.startIndex..<source.endIndex, in: source)
        let timed = cueRegex?.firstMatch(in: source, range: fullRange) != nil
        var lines: [TranscriptLine] = []
        for block in source.components(separatedBy: "\n\n") {
            let parts = block.components(separatedBy: "\n")
            var body = block
            var start: Double?
            if timed {
                guard let index = parts.firstIndex(where: { part in
                    let r = NSRange(part.startIndex..<part.endIndex, in: part)
                    return cueRegex?.firstMatch(in: part, range: r) != nil
                }),
                      let stamp = parts[index].split(separator: " ").first else { continue }
                let numbers = stamp.replacingOccurrences(of: ",", with: ".").split(separator: ":").compactMap { Double($0) }
                if numbers.count >= 2 { start = numbers.reduce(0) { $0 * 60 + $1 } }
                body = parts.dropFirst(index + 1).joined(separator: " ")
            }
            body = body.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty { lines.append(TranscriptLine(id: lines.count, start: start, text: body)) }
        }
        return lines
    }

    static func transcript(_ raw: String) async throws -> [TranscriptLine] {
        let data = try await fetch(raw)
        return parseTranscript(data: data)
    }
}
