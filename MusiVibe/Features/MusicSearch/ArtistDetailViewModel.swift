import Foundation
import Observation

/// Shared lifecycle state for remote detail screens (`ArtistDetailViewModel` and `YouTubePlaylistDetailViewModel`).
enum DetailLoadPhase: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed(ErrorPresentation)
}

/// Non-isolated RAII holder cancelling an in-flight detail load task on deallocation.
private final class DetailTaskCanceller {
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

/// Main-actor observable view model loading a YouTube artist profile, top tracks, and playlists.
///
/// Strictly uses `MusicCatalogService.fetchArtistDetail(channelID:)` (3–4 quota units via `channels.list`,
/// `playlistItems.list`, `videos.list`, and `playlists.list`) and never calls `search.list`.
@MainActor
@Observable
final class ArtistDetailViewModel {
    let channelID: String
    private let initialArtist: Artist?
    private let catalogService: any MusicCatalogService

    private(set) var detail: ArtistDetail? = nil
    private(set) var phase: DetailLoadPhase = .idle

    @ObservationIgnored private var loadGeneration: UInt64 = 0
    @ObservationIgnored private let taskCanceller = DetailTaskCanceller()

    init(
        channelID: String,
        initialArtist: Artist? = nil,
        catalogService: any MusicCatalogService
    ) {
        self.channelID = channelID
        self.initialArtist = initialArtist
        self.catalogService = catalogService
    }

    var displayedArtist: Artist {
        detail?.artist ?? initialArtist ?? Artist(id: channelID, name: "")
    }

    var topTracks: [Track] {
        detail?.topTracks ?? []
    }

    var playlists: [MusicPlaylist] {
        detail?.playlists ?? []
    }

    var hasBio: Bool {
        !displayedArtist.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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

        let targetChannelID = channelID
        let service = catalogService

        taskCanceller.setLoadTask(Task { @MainActor [weak self] in
            do throws(NetworkError) {
                let fetchedDetail = try await service.fetchArtistDetail(channelID: targetChannelID)
                guard let self, !Task.isCancelled, self.loadGeneration == currentGeneration else {
                    return
                }
                self.detail = fetchedDetail
                self.phase = .loaded
            } catch {
                guard let self, !Task.isCancelled, self.loadGeneration == currentGeneration else {
                    return
                }
                if error == .cancelled {
                    self.phase = self.detail != nil ? .loaded : .idle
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
            phase = detail != nil ? .loaded : .idle
        }
    }

    /// Formats a non-negative subscriber count using locale-aware compact notation (e.g., `"1.2M"`, `"1,2 M"`).
    nonisolated static func formattedSubscriberCount(
        _ count: Int?,
        locale: Locale = .current
    ) -> String? {
        guard let count, count >= 0 else {
            return nil
        }
        return count.formatted(.number.notation(.compactName).locale(locale))
    }
}
