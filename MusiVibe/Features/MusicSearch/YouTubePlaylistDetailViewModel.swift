import Foundation
import Observation

/// Non-isolated RAII holder cancelling an in-flight playlist load task on deallocation.
private final class PlaylistTaskCanceller {
    private var loadTask: Task<Void, Never>?

    deinit {
        cancel()
    }

    func setLoadTask(_ task: Task<Void, Never>?) {
        loadTask?.cancel()
        loadTask = task
    }

    func cancel() {
        loadTask?.cancel()
        loadTask = nil
    }
}

/// Main-actor observable view model loading remote YouTube playlist tracks.
///
/// Strictly uses `MusicCatalogService.fetchPlaylistTracks(playlistID:)` (2 quota units) and never calls `search.list`.
@MainActor
@Observable
final class YouTubePlaylistDetailViewModel {
    let playlist: MusicPlaylist
    let playlistID: String
    private let catalogService: any MusicCatalogService

    private(set) var tracks: [Track] = []
    private(set) var phase: DetailLoadPhase = .idle

    @ObservationIgnored private var hasLoadedOnce: Bool = false
    @ObservationIgnored private var loadGeneration: UInt64 = 0
    @ObservationIgnored private let taskCanceller = PlaylistTaskCanceller()

    init(
        playlist: MusicPlaylist,
        catalogService: any MusicCatalogService
    ) {
        self.playlist = playlist
        switch playlist.origin {
        case .youTube(let remoteID):
            self.playlistID = remoteID
        case .local:
            self.playlistID = playlist.id
        }
        self.catalogService = catalogService
    }

    func loadIfNeeded() {
        guard phase == .idle else {
            return
        }
        reload()
    }

    func reload() {
        loadGeneration &+= 1
        let currentGeneration = loadGeneration
        taskCanceller.cancel()
        phase = .loading

        let targetPlaylistID = playlistID
        let service = catalogService

        taskCanceller.setLoadTask(Task { @MainActor [weak self] in
            do throws(NetworkError) {
                let fetchedTracks = try await service.fetchPlaylistTracks(playlistID: targetPlaylistID)
                guard let self, !Task.isCancelled, self.loadGeneration == currentGeneration else {
                    return
                }
                self.tracks = fetchedTracks
                self.hasLoadedOnce = true
                self.phase = .loaded
            } catch {
                guard let self, !Task.isCancelled, self.loadGeneration == currentGeneration else {
                    return
                }
                if error == .cancelled {
                    self.phase = self.hasLoadedOnce ? .loaded : .idle
                    return
                }
                self.phase = .failed(NetworkErrorMessageResolver.resolve(error))
            }
        })
    }

    func tearDown() {
        loadGeneration &+= 1
        taskCanceller.cancel()
        if phase == .loading {
            phase = hasLoadedOnce ? .loaded : .idle
        }
    }
}
