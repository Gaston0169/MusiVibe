import Foundation
import SwiftData

/// SwiftData entity persisting a favorited music track using primitive columns only.
@Model
final class FavoriteTrackEntity {
    @Attribute(.unique) var trackID: String
    var title: String
    var artistName: String
    var artistChannelID: String?
    var artworkURLString: String?
    var durationSeconds: Double?
    var isEmbeddable: Bool
    var sourceKind: String
    var sourcePayload: String
    var addedAt: Date

    init(from track: Track, addedAt: Date) {
        let encodedSource = StoredTrackCodec.encodeSource(track.source)
        self.trackID = track.id
        self.title = track.title
        self.artistName = track.artistName
        self.artistChannelID = track.artistChannelID
        self.artworkURLString = StoredTrackCodec.validatedArtworkURLString(from: track.artworkURL)
        self.durationSeconds = track.durationSeconds
        self.isEmbeddable = track.isEmbeddable
        self.sourceKind = encodedSource.kind
        self.sourcePayload = encodedSource.payload
        self.addedAt = addedAt
    }

    func update(from track: Track, addedAt: Date) {
        let encodedSource = StoredTrackCodec.encodeSource(track.source)
        title = track.title
        artistName = track.artistName
        artistChannelID = track.artistChannelID
        artworkURLString = StoredTrackCodec.validatedArtworkURLString(from: track.artworkURL)
        durationSeconds = track.durationSeconds
        isEmbeddable = track.isEmbeddable
        sourceKind = encodedSource.kind
        sourcePayload = encodedSource.payload
        self.addedAt = addedAt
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
