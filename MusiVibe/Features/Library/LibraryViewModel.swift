import Foundation
import Observation

/// Main-actor observable state coordinator for the Library tab, favorites, local playlists, and listening history.
@MainActor
@Observable
final class LibraryViewModel {
    private let repository: any LibraryRepositoryProtocol
    private let localAudioStore: any LocalAudioStoring
    private var playlistRevision: UInt64 = 0

    private(set) var favorites: [Track] = []
    private(set) var playlists: [LocalPlaylistSummary] = []
    private(set) var listeningHistory: [ListeningHistoryItem] = []
    private(set) var importedTracks: [Track] = []
    private(set) var isImportingAudio: Bool = false
    var filterText: String = ""
    var errorMessageKey: String? = nil

    init(
        repository: any LibraryRepositoryProtocol,
        localAudioStore: any LocalAudioStoring = LocalAudioStore()
    ) {
        self.repository = repository
        self.localAudioStore = localAudioStore
    }

    var favoriteTrackIDs: Set<String> {
        Set(favorites.map(\.id))
    }

    var normalizedFilter: String {
        InputSanitizer.sanitizeLocalFilter(filterText)
    }

    var isFiltering: Bool {
        !normalizedFilter.isEmpty
    }

    var filteredPlaylists: [LocalPlaylistSummary] {
        let query = normalizedFilter
        guard !query.isEmpty else {
            return playlists
        }
        return playlists.filter { $0.name.localizedStandardContains(query) }
    }

    var filteredFavorites: [Track] {
        let query = normalizedFilter
        guard !query.isEmpty else {
            return favorites
        }
        return favorites.filter {
            $0.title.localizedStandardContains(query)
                || $0.artistName.localizedStandardContains(query)
        }
    }

    var filteredHistory: [ListeningHistoryItem] {
        let query = normalizedFilter
        guard !query.isEmpty else {
            return listeningHistory
        }
        return listeningHistory.filter {
            $0.track.title.localizedStandardContains(query)
                || $0.track.artistName.localizedStandardContains(query)
        }
    }

    var filteredImportedTracks: [Track] {
        let query = normalizedFilter
        guard !query.isEmpty else {
            return importedTracks
        }
        return importedTracks.filter {
            $0.title.localizedStandardContains(query)
                || $0.artistName.localizedStandardContains(query)
        }
    }

    func load() {
        do {
            let loadedFavorites = try repository.fetchFavorites()
            let loadedPlaylists = try repository.fetchPlaylists()
            let loadedHistory = try repository.fetchListeningHistory()
            let loadedImportedTracks = try repository.fetchImportedTracks()
            favorites = loadedFavorites
            playlists = loadedPlaylists
            listeningHistory = loadedHistory
            importedTracks = loadedImportedTracks
            playlistRevision &+= 1
            errorMessageKey = nil
        } catch {
            handleError(error)
        }
    }

    func importAudioFiles(from urls: [URL]) async {
        guard !urls.isEmpty else {
            return
        }

        isImportingAudio = true
        defer { isImportingAudio = false }

        let drafts = await localAudioStore.importAudioFiles(from: urls)
        guard !drafts.isEmpty else {
            errorMessageKey = "library.local_audio.import_error"
            return
        }

        do {
            try repository.saveImportedTracks(drafts)
            importedTracks = try repository.fetchImportedTracks()
            errorMessageKey = nil
        } catch {
            for draft in drafts {
                localAudioStore.deleteAudioFile(relativeFileName: draft.relativeFileName)
                if let artworkFileName = draft.artworkRelativeFileName {
                    localAudioStore.deleteArtworkFile(relativeFileName: artworkFileName)
                }
            }
            handleError(error)
        }
    }

    @discardableResult
    func addDirectAudioStream(
        title: String,
        artistName: String,
        urlString: String
    ) -> Track? {
        do {
            let track = try repository.addDirectAudioStream(
                title: title,
                artistName: artistName,
                urlString: urlString
            )
            importedTracks = try repository.fetchImportedTracks()
            errorMessageKey = nil
            return track
        } catch {
            handleError(error)
            return nil
        }
    }

    func deleteImportedTrack(trackID: String) {
        do {
            if let relativeFileName = try repository.deleteImportedTrack(trackID: trackID) {
                localAudioStore.deleteAudioFile(relativeFileName: relativeFileName)
            }
            importedTracks = try repository.fetchImportedTracks()
            errorMessageKey = nil
        } catch {
            handleError(error)
        }
    }

    func reportAudioImportFailure() {
        errorMessageKey = "library.local_audio.import_error"
    }

    @discardableResult
    func createPlaylist(name: String) -> LocalPlaylistSummary? {
        do {
            let created = try repository.createPlaylist(name: name)
            playlists = try repository.fetchPlaylists()
            playlistRevision &+= 1
            errorMessageKey = nil
            return created
        } catch {
            handleError(error)
            return nil
        }
    }

    @discardableResult
    func renamePlaylist(id: UUID, newName: String) -> Bool {
        do {
            try repository.renamePlaylist(id: id, newName: newName)
            playlists = try repository.fetchPlaylists()
            playlistRevision &+= 1
            errorMessageKey = nil
            return true
        } catch {
            handleError(error)
            return false
        }
    }

    func deletePlaylist(id: UUID) {
        do {
            try repository.deletePlaylist(id: id)
            playlists = try repository.fetchPlaylists()
            playlistRevision &+= 1
            errorMessageKey = nil
        } catch {
            handleError(error)
        }
    }

    @discardableResult
    func toggleFavorite(_ track: Track) -> Bool {
        do {
            let isNowFavorite = try repository.toggleFavorite(track)
            favorites = try repository.fetchFavorites()
            errorMessageKey = nil
            return isNowFavorite
        } catch {
            handleError(error)
            return favoriteTrackIDs.contains(track.id)
        }
    }

    @discardableResult
    func addTrack(_ track: Track, toPlaylist playlistID: UUID) -> Bool {
        do {
            let added = try repository.addTrack(track, toPlaylist: playlistID)
            playlists = try repository.fetchPlaylists()
            playlistRevision &+= 1
            errorMessageKey = nil
            return added
        } catch {
            handleError(error)
            return false
        }
    }

    func removeTrack(trackID: String, fromPlaylist playlistID: UUID) {
        do {
            try repository.removeTrack(trackID: trackID, fromPlaylist: playlistID)
            playlists = try repository.fetchPlaylists()
            playlistRevision &+= 1
            errorMessageKey = nil
        } catch {
            handleError(error)
        }
    }

    func moveTracks(inPlaylist playlistID: UUID, fromOffsets: IndexSet, toOffset: Int) {
        do {
            try repository.moveTracks(
                inPlaylist: playlistID,
                fromOffsets: fromOffsets,
                toOffset: toOffset
            )
            playlists = try repository.fetchPlaylists()
            playlistRevision &+= 1
            errorMessageKey = nil
        } catch {
            handleError(error)
        }
    }

    func playlistDetail(id: UUID) -> LocalPlaylistDetail? {
        // Observe `playlists` and `playlistRevision` so SwiftUI always invalidates detail views on any playlist mutation.
        let _ = (playlists, playlistRevision)
        return try? repository.fetchPlaylistDetail(id: id)
    }

    func containsTrack(trackID: String, inPlaylist playlistID: UUID) -> Bool {
        guard let detail = playlistDetail(id: playlistID) else {
            return false
        }
        return detail.tracks.contains { $0.id == trackID }
    }

    func clearListeningHistory() {
        do {
            try repository.clearListeningHistory()
            listeningHistory = try repository.fetchListeningHistory()
            errorMessageKey = nil
        } catch {
            handleError(error)
        }
    }

    func dismissError() {
        errorMessageKey = nil
    }

    private func handleError(_ error: LibraryError) {
        switch error {
        case .invalidPlaylistName:
            errorMessageKey = "playlist.error.invalid_name"
        case .invalidDirectAudioURL:
            errorMessageKey = "library.direct_stream.error.invalid_url"
        case .invalidSearchQuery, .playlistNotFound, .persistenceFailed:
            errorMessageKey = "playlist.error.operation_failed"
        }
    }
}
