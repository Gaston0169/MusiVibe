import Foundation

/// Aggregated artist profile combining channel metadata, top tracks, and public playlists.
struct ArtistDetail: Equatable, Codable, Sendable {
    let artist: Artist
    let topTracks: [Track]
    let playlists: [MusicPlaylist]

    init(
        artist: Artist,
        topTracks: [Track] = [],
        playlists: [MusicPlaylist] = []
    ) {
        self.artist = artist
        self.topTracks = topTracks
        self.playlists = playlists
    }
}
