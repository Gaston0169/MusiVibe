import Foundation

/// Origin distinguishing remote YouTube playlists from local SwiftData playlists.
enum PlaylistOrigin: Hashable, Codable, Sendable {
    case youTube(playlistID: String)
    case local(uuid: UUID)
}

/// Immutable domain model representing a playlist.
struct MusicPlaylist: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
    let artworkURL: URL?
    let trackCount: Int
    let origin: PlaylistOrigin

    init(
        id: String,
        title: String,
        subtitle: String? = nil,
        artworkURL: URL? = nil,
        trackCount: Int = 0,
        origin: PlaylistOrigin
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.artworkURL = artworkURL
        self.trackCount = trackCount
        self.origin = origin
    }
}
