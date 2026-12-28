import AppIntents
import AVFAudio
import ShazamKit
import Foundation

private func sendSong(_ title: String, artist: String) async -> String {
    guard let saved = ServerCredentials.load() else { return "Open LemonWire and sign in first." }
    guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        return "A song title is required."
    }
    do {
        let message = try await LemonWireRequestClient().requestAddToLibrary(
            lemonWireBaseURL: saved.requestServiceURL, songTitle: title, artistName: artist)
        return "\(message) — \(title) by \(artist)"
    } catch {
        return "Couldn’t confirm the request for \(title). Check Tailscale and LemonWire."
    }
}

struct SendSongIntent: AppIntent {
    static var title: LocalizedStringResource = "Send to LemonWire"
    @Parameter(title: "Song title") var song: String
    @Parameter(title: "Artist") var artist: String

    static var parameterSummary: some ParameterSummary {
        Summary("Send \(\.$song) by \(\.$artist) to LemonWire")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = await sendSong(song, artist: artist)
        return .result(dialog: "\(message)")
    }
}

struct RecognizeSongIntent: AppIntent {
    static var title: LocalizedStringResource = "Shazam to LemonWire"
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard ServerCredentials.load() != nil else {
            return .result(dialog: "Sign in to LemonWire first.")
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            return .result(dialog: "Enable microphone access for LemonWire in Settings.")
        }
        let audio = AVAudioSession.sharedInstance()
        let previous = (audio.category, audio.mode, audio.categoryOptions)
        try audio.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try audio.setActive(true, options: [.notifyOthersOnDeactivation])
        defer {
            try? audio.setActive(false, options: [.notifyOthersOnDeactivation])
            try? audio.setCategory(previous.0, mode: previous.1, options: previous.2)
        }
        let session = SHManagedSession()
        defer { session.cancel() }
        switch await session.result() {
        case .match(let match):
            guard let item = match.mediaItems.first, let song = item.title else {
                return .result(dialog: "Shazam returned no song title.")
            }
            let message = await sendSong(song, artist: item.artist ?? "")
            return .result(dialog: "\(message)")
        case .noMatch:
            return .result(dialog: "Shazam couldn’t identify this song. Try again closer to the music.")
        case .error(let error, _):
            return .result(dialog: "Shazam failed. \(error.localizedDescription)")
        @unknown default:
            return .result(dialog: "Shazam couldn’t identify this song.")
        }
    }
}

struct LemonWireShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RecognizeSongIntent(),
                    phrases: ["Add this song to \(.applicationName)", "Shazam to \(.applicationName)"],
                    shortTitle: "Shazam to LemonWire", systemImageName: "waveform")
    }
}
