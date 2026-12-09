import Foundation
import SwiftData

/// SwiftData entity representing a user-created local playlist with cascade-deleted track entries.
@Model
final class LocalPlaylistEntity {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var updatedAt: Date
    @Relationship(deleteRule: .cascade, inverse: \PlaylistEntryEntity.playlist)
    var entries: [PlaylistEntryEntity] = []

    init(id: UUID = UUID(), name: String, createdAt: Date, updatedAt: Date) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.entries = []
    }

    var orderedEntries: [PlaylistEntryEntity] {
        entries.sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder {
                return lhs.sortOrder < rhs.sortOrder
            }
            if lhs.addedAt != rhs.addedAt {
                return lhs.addedAt < rhs.addedAt
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    func toSummary() -> LocalPlaylistSummary {
        let validTracks = orderedEntries.compactMap { $0.toTrack() }
        return LocalPlaylistSummary(
            id: id,
            name: name,
            trackCount: validTracks.count,
            coverArtworkURL: validTracks.compactMap(\.artworkURL).first,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    func toDetail() -> LocalPlaylistDetail {
        LocalPlaylistDetail(
            id: id,
            name: name,
            tracks: orderedEntries.compactMap { $0.toTrack() },
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}
