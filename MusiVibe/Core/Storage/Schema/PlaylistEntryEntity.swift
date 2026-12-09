import Foundation
import SwiftData

/// SwiftData join entity linking a track snapshot to a local playlist with explicit sort ordering.
@Model
final class PlaylistEntryEntity {
    @Attribute(.unique) var id: UUID
    var trackID: String
    var title: String
    var artistName: String
    var artistChannelID: String?
    var artworkURLString: String?
    var durationSeconds: Double?
    var isEmbeddable: Bool
    var sourceKind: String
    var sourcePayload: String
    var sortOrder: Int
    var addedAt: Date
    var playlist: LocalPlaylistEntity?

    init(
        id: UUID = UUID(),
        from track: Track,
        sortOrder: Int,
        addedAt: Date,
        playlist: LocalPlaylistEntity? = nil
    ) {
        let encodedSource = StoredTrackCodec.encodeSource(track.source)
        self.id = id
        self.trackID = track.id
        self.title = track.title
        self.artistName = track.artistName
        self.artistChannelID = track.artistChannelID
        self.artworkURLString = StoredTrackCodec.validatedArtworkURLString(from: track.artworkURL)
        self.durationSeconds = track.durationSeconds
        self.isEmbeddable = track.isEmbeddable
        self.sourceKind = encodedSource.kind
        self.sourcePayload = encodedSource.payload
        self.sortOrder = sortOrder
        self.addedAt = addedAt
        self.playlist = playlist
    }

    func toTrack() -> Track? {
        StoredTrackCodec.makeTrack(
            id: trackID,
            title: title,
            artistName: artistName,
            artistChannelID: artistChannelID,
            artworkURLString: artworkURLString,
            durationSeconds: durationSeconds,
            isEmbeddable: isEmbeddable,
            sourceKind: sourceKind,
            sourcePayload: sourcePayload
        )
    }
}
