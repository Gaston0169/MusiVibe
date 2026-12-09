import Foundation
import SwiftData

/// SwiftData entity recording playback history per track with play count and last-played timestamp.
@Model
final class ListeningHistoryEntity {
    @Attribute(.unique) var trackID: String
    var title: String
    var artistName: String
    var artistChannelID: String?
    var artworkURLString: String?
    var durationSeconds: Double?
    var isEmbeddable: Bool
    var sourceKind: String
    var sourcePayload: String
    var lastPlayedAt: Date
    var playCount: Int

    init(from track: Track, lastPlayedAt: Date, playCount: Int = 1) {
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
        self.lastPlayedAt = lastPlayedAt
        self.playCount = max(1, playCount)
    }

    func update(from track: Track, lastPlayedAt: Date) {
        let encodedSource = StoredTrackCodec.encodeSource(track.source)
        title = track.title
        artistName = track.artistName
        artistChannelID = track.artistChannelID
        artworkURLString = StoredTrackCodec.validatedArtworkURLString(from: track.artworkURL)
        durationSeconds = track.durationSeconds
        isEmbeddable = track.isEmbeddable
        sourceKind = encodedSource.kind
        sourcePayload = encodedSource.payload
        self.lastPlayedAt = lastPlayedAt
        playCount += 1
    }

    func toHistoryItem() -> ListeningHistoryItem? {
        guard let track = StoredTrackCodec.makeTrack(
            id: trackID,
            title: title,
            artistName: artistName,
            artistChannelID: artistChannelID,
            artworkURLString: artworkURLString,
            durationSeconds: durationSeconds,
            isEmbeddable: isEmbeddable,
            sourceKind: sourceKind,
            sourcePayload: sourcePayload
        ) else {
            return nil
        }

        return ListeningHistoryItem(
            track: track,
            lastPlayedAt: lastPlayedAt,
            playCount: max(1, playCount)
        )
    }
}
