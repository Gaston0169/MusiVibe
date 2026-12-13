import Foundation
import Observation

/// Non-isolated RAII holder cancelling an in-flight mood load task on deallocation.
private final class MoodTaskCanceller {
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

/// Main-actor observable view model loading tracks for a selected mood category on demand.
///
/// Strictly uses `MusicCatalogService.fetchMoodTracks(mood:)` (cached for 12 hours)
/// and is only triggered when the user opens a mood tile from Discover.
@MainActor
@Observable
final class MoodTracksDetailViewModel {
    let mood: MoodCategory
    private let catalogService: any MusicCatalogService

    private(set) var tracks: [Track] = []
    private(set) var phase: DetailLoadPhase = .idle

    @ObservationIgnored private var hasLoadedOnce: Bool = false
    @ObservationIgnored private var loadGeneration: UInt64 = 0
    @ObservationIgnored private let taskCanceller = MoodTaskCanceller()

    init(
        mood: MoodCategory,
        catalogService: any MusicCatalogService
    ) {
        self.mood = mood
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

        let targetMood = mood
        let service = catalogService

        taskCanceller.setLoadTask(Task { @MainActor [weak self] in
            do throws(NetworkError) {
                let fetchedTracks = try await service.fetchMoodTracks(mood: targetMood)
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
