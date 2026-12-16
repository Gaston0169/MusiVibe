import Foundation

/// Typed errors thrown by MusiVibe's local SwiftData storage and library repository layers.
enum LibraryError: Error, Equatable, Sendable {
    case invalidPlaylistName(SecurityError)
    case invalidSearchQuery(SecurityError)
    case invalidDirectAudioURL(SecurityError)
    case playlistNotFound(UUID)
    case persistenceFailed(String)
}

/// Immutable `Sendable` summary snapshot of a user-created local playlist.
struct LocalPlaylistSummary: Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let trackCount: Int
    let coverArtworkURL: URL?
    let createdAt: Date
    let updatedAt: Date
}

/// Immutable `Sendable` detail snapshot of a local playlist and its ordered tracks.
struct LocalPlaylistDetail: Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let tracks: [Track]
    let createdAt: Date
    let updatedAt: Date
}

/// Immutable `Sendable` snapshot of a listening history entry.
struct ListeningHistoryItem: Identifiable, Hashable, Sendable {
    var id: String { track.id }
    let track: Track
    let lastPlayedAt: Date
    let playCount: Int
}

/// Immutable `Sendable` snapshot of a normalized search history entry.
struct SearchHistoryItem: Identifiable, Hashable, Sendable {
    var id: String { normalizedQuery }
    let normalizedQuery: String
    let displayQuery: String
    let searchedAt: Date
}

/// Shared primitive codec converting between `Track` snapshots and SwiftData entity columns.
enum StoredTrackCodec: Sendable {
    static let youTubeSourceKind = "youtube"
    static let directAudioSourceKind = "directAudio"

    struct EncodedSource: Equatable, Sendable {
        let kind: String
        let payload: String
    }

    static func encodeSource(_ source: PlaybackSource) -> EncodedSource {
        switch source {
        case .youTube(let videoID):
            EncodedSource(kind: youTubeSourceKind, payload: videoID)
        case .directAudio(let url):
            EncodedSource(kind: directAudioSourceKind, payload: url.absoluteString)
        }
    }

    static func validatedArtworkURLString(from url: URL?) -> String? {
        guard let validated = ArtworkURLResolver.validatedURL(from: url) else {
            return nil
        }
        return validated.absoluteString
    }

    static func makeTrack(
        id: String,
        title: String,
        artistName: String,
        artistChannelID: String?,
        artworkURLString: String?,
        durationSeconds: Double?,
        isEmbeddable: Bool,
        sourceKind: String,
        sourcePayload: String
    ) -> Track? {
        guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return nil
        }

        let source: PlaybackSource
        switch sourceKind {
        case youTubeSourceKind:
            guard !sourcePayload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            source = .youTube(videoID: sourcePayload)
        case directAudioSourceKind:
            guard let validatedURL = try? URLValidator.validate(sourcePayload, policy: .directAudioPublicHTTPS) else {
                return nil
            }
            let resolvedURL = Self.reconciledLocalAudioURL(validatedURL)
            source = .directAudio(url: resolvedURL)
        default:
            return nil
        }

        let artworkURL = artworkURLString
            .flatMap { URL(string: $0) }
            .flatMap { ArtworkURLResolver.validatedURL(from: $0) }
            .map { Self.reconciledLocalArtworkURL($0) }

        return Track(
            id: id,
            title: title,
            artistName: artistName,
            artistChannelID: artistChannelID,
            artworkURL: artworkURL,
            durationSeconds: durationSeconds,
            isEmbeddable: isEmbeddable,
            source: source
        )
    }

    /// Re-resolves a persisted `ImportedAudio/<filename>` file URL against the active sandbox directory
    /// if the container UUID changed across an iOS app reinstall or update.
    static func reconciledLocalAudioURL(
        _ url: URL,
        localAudioStore: any LocalAudioStoring = LocalAudioStore()
    ) -> URL {
        guard url.isFileURL else {
            return url
        }
        let path = url.path(percentEncoded: false)
        if FileManager.default.fileExists(atPath: path) {
            return url
        }
        let parentName = url.deletingLastPathComponent().lastPathComponent
        let fileName = url.lastPathComponent
        guard parentName == LocalAudioStore.directoryName,
              let relocatedURL = localAudioStore.fileURL(forRelativeFileName: fileName),
              FileManager.default.fileExists(atPath: relocatedURL.path(percentEncoded: false))
        else {
            return url
        }
        return relocatedURL
    }

    /// Re-resolves a persisted `ImportedArtwork/<filename>` file URL against the active sandbox directory
    /// if the container UUID changed across an iOS app reinstall or update.
    static func reconciledLocalArtworkURL(
        _ url: URL,
        localAudioStore: any LocalAudioStoring = LocalAudioStore()
    ) -> URL {
        guard url.isFileURL else {
            return url
        }
        let path = url.path(percentEncoded: false)
        if FileManager.default.fileExists(atPath: path) {
            return url
        }
        let parentName = url.deletingLastPathComponent().lastPathComponent
        let fileName = url.lastPathComponent
        guard parentName == LocalAudioStore.artworkDirectoryName,
              let relocatedURL = localAudioStore.artworkFileURL(forRelativeFileName: fileName),
              FileManager.default.fileExists(atPath: relocatedURL.path(percentEncoded: false))
        else {
            return url
        }
        return relocatedURL
    }
}
