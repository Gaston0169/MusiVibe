import Foundation

/// Audio/video playback origin supported by MusiVibe.
enum PlaybackSource: Hashable, Codable, Sendable {
    case youTube(videoID: String)
    case directAudio(url: URL)
}

/// Immutable domain model representing a playable music track.
struct Track: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    let artistName: String
    let artistChannelID: String?
    let artworkURL: URL?
    let durationSeconds: TimeInterval?
    let isEmbeddable: Bool
    let source: PlaybackSource

    init(
        id: String,
        title: String,
        artistName: String,
        artistChannelID: String? = nil,
        artworkURL: URL? = nil,
        durationSeconds: TimeInterval? = nil,
        isEmbeddable: Bool = true,
        source: PlaybackSource
    ) {
        self.id = id
        self.title = title
        self.artistName = artistName
        self.artistChannelID = artistChannelID
        self.artworkURL = artworkURL
        self.durationSeconds = durationSeconds
        self.isEmbeddable = isEmbeddable
        self.source = source
    }

    /// Formats `durationSeconds` rounded down to integer seconds as `"M:SS"` or `"H:MM:SS"`.
    var formattedDuration: String? {
        guard let durationSeconds, durationSeconds.isFinite, durationSeconds >= 0 else {
            return nil
        }
        guard let totalSeconds = Int(exactly: durationSeconds.rounded(.down)) else {
            return nil
        }
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return "\(hours):\(Self.twoDigits(minutes)):\(Self.twoDigits(seconds))"
        }
        return "\(minutes):\(Self.twoDigits(seconds))"
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}
