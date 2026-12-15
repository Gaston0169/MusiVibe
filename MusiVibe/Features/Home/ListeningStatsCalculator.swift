import Foundation

/// Aggregated listening statistic for a single artist computed from local listening history.
struct ArtistListeningStat: Identifiable, Equatable, Sendable {
    let id: String
    let artistName: String
    let totalPlays: Int
    let uniqueTrackCount: Int
    let sampleArtworkURL: URL?
}

/// Immutable, testable snapshot of the user's listening statistics computed from SwiftData history.
struct ListeningStatsSnapshot: Equatable, Sendable {
    let totalPlays: Int
    let uniqueTracksCount: Int
    let uniqueArtistsCount: Int
    let favoritesCount: Int
    let playlistsCount: Int
    let localAudioCount: Int
    let estimatedListeningSeconds: TimeInterval
    let topTracks: [ListeningHistoryItem]
    let topArtists: [ArtistListeningStat]
    let recentItems: [ListeningHistoryItem]

    var isEmpty: Bool {
        totalPlays == 0 && recentItems.isEmpty
    }
}

/// Pure, deterministic statistics aggregator over `ListeningHistoryItem` records.
enum ListeningStatsCalculator: Sendable {
    static let defaultTopTracksLimit = 5
    static let defaultTopArtistsLimit = 5
    static let defaultRecentLimit = 8

    static func build(
        from history: [ListeningHistoryItem],
        favoritesCount: Int = 0,
        playlistsCount: Int = 0,
        localAudioCount: Int = 0,
        topTracksLimit: Int = defaultTopTracksLimit,
        topArtistsLimit: Int = defaultTopArtistsLimit,
        recentLimit: Int = defaultRecentLimit
    ) -> ListeningStatsSnapshot {
        let totalPlays = history.reduce(0) { partial, item in
            partial + max(0, item.playCount)
        }

        let estimatedListeningSeconds = history.reduce(0.0) { partial, item in
            let duration = item.track.durationSeconds ?? 0
            let safeDuration = (duration.isFinite && duration > 0) ? duration : 0
            return partial + (safeDuration * Double(max(0, item.playCount)))
        }

        let sortedRecent = history.sorted { lhs, rhs in
            if lhs.lastPlayedAt != rhs.lastPlayedAt {
                return lhs.lastPlayedAt > rhs.lastPlayedAt
            }
            return lhs.track.id < rhs.track.id
        }

        let sortedTopTracks = history.sorted { lhs, rhs in
            if lhs.playCount != rhs.playCount {
                return lhs.playCount > rhs.playCount
            }
            if lhs.lastPlayedAt != rhs.lastPlayedAt {
                return lhs.lastPlayedAt > rhs.lastPlayedAt
            }
            return lhs.track.id < rhs.track.id
        }

        var artistBuckets: [String: (displayName: String, plays: Int, tracks: Int, latestDate: Date, artwork: URL?)] = [:]
        for item in sortedRecent {
            let trimmedArtist = item.track.artistName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedArtist.isEmpty else { continue }
            let key = trimmedArtist.lowercased()
            let plays = max(0, item.playCount)
            if var existing = artistBuckets[key] {
                existing.plays += plays
                existing.tracks += 1
                if existing.artwork == nil, let art = item.track.artworkURL {
                    existing.artwork = art
                }
                if item.lastPlayedAt > existing.latestDate {
                    existing.latestDate = item.lastPlayedAt
                }
                artistBuckets[key] = existing
            } else {
                artistBuckets[key] = (
                    displayName: trimmedArtist,
                    plays: plays,
                    tracks: 1,
                    latestDate: item.lastPlayedAt,
                    artwork: item.track.artworkURL
                )
            }
        }

        let sortedArtists = artistBuckets
            .map { key, value in
                (
                    stat: ArtistListeningStat(
                        id: key,
                        artistName: value.displayName,
                        totalPlays: value.plays,
                        uniqueTrackCount: value.tracks,
                        sampleArtworkURL: value.artwork
                    ),
                    latestDate: value.latestDate
                )
            }
            .sorted { lhs, rhs in
                if lhs.stat.totalPlays != rhs.stat.totalPlays {
                    return lhs.stat.totalPlays > rhs.stat.totalPlays
                }
                if lhs.stat.uniqueTrackCount != rhs.stat.uniqueTrackCount {
                    return lhs.stat.uniqueTrackCount > rhs.stat.uniqueTrackCount
                }
                if lhs.latestDate != rhs.latestDate {
                    return lhs.latestDate > rhs.latestDate
                }
                return lhs.stat.artistName.localizedCaseInsensitiveCompare(rhs.stat.artistName) == .orderedAscending
            }
            .map(\.stat)

        return ListeningStatsSnapshot(
            totalPlays: totalPlays,
            uniqueTracksCount: history.count,
            uniqueArtistsCount: artistBuckets.count,
            favoritesCount: max(0, favoritesCount),
            playlistsCount: max(0, playlistsCount),
            localAudioCount: max(0, localAudioCount),
            estimatedListeningSeconds: estimatedListeningSeconds,
            topTracks: Array(sortedTopTracks.prefix(max(0, topTracksLimit))),
            topArtists: Array(sortedArtists.prefix(max(0, topArtistsLimit))),
            recentItems: Array(sortedRecent.prefix(max(0, recentLimit)))
        )
    }

    /// Formats total estimated listening time compactly (e.g. `"< 1 min"`, `"42 min"`, `"1 h"`, or `"2 h 15 min"`).
    static func formattedDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else {
            return "0 min"
        }
        if seconds < 60 {
            return "< 1 min"
        }
        let totalMinutes = Int((seconds / 60.0).rounded(.down))
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            return minutes == 0 ? "\(hours) h" : "\(hours) h \(minutes) min"
        }
        return "\(minutes) min"
    }
}
