import Foundation

/// Paginated search results aggregated across YouTube tracks, artists, and playlists.
struct YouTubeSearchPage: Equatable, Codable, Sendable {
    let tracks: [Track]
    let artists: [Artist]
    let playlists: [MusicPlaylist]
    let nextPageToken: String?

    init(
        tracks: [Track] = [],
        artists: [Artist] = [],
        playlists: [MusicPlaylist] = [],
        nextPageToken: String? = nil
    ) {
        self.tracks = tracks
        self.artists = artists
        self.playlists = playlists
        self.nextPageToken = nextPageToken
    }
}
