import Foundation
import Observation

/// Non-isolated RAII holder cancelling an in-flight Discover load task on deallocation.
private final class DiscoverTaskCanceller {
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

/// Main-actor observable view model driving the Discover tab.
///
/// Enforces YouTube Data API v3 quota discipline: only calls
/// `MusicCatalogService.fetchTrendingTracks(regionCode:)` (1 quota unit, 6-hour cache)
/// and never eagerly invokes `fetchMoodTracks(mood:)` or `search`.
@MainActor
@Observable
final class DiscoverViewModel {
    static let maxFeaturedCount = 6

    let regionCode: String
    let moods: [MoodCategory]

    private(set) var trendingTracks: [Track] = []
    private(set) var phase: DetailLoadPhase = .idle
    private(set) var isRefreshing: Bool = false
    private(set) var refreshErrorKey: String? = nil

    private let catalogService: any MusicCatalogService
    @ObservationIgnored private var hasLoadedOnce: Bool = false
    @ObservationIgnored private var loadGeneration: UInt64 = 0
    @ObservationIgnored private let taskCanceller = DiscoverTaskCanceller()

    init(
        catalogService: any MusicCatalogService,
        regionCode: String? = nil,
        moods: [MoodCategory] = MoodCategory.defaults
    ) {
        self.catalogService = catalogService
        let resolvedRegion = regionCode ?? Locale.current.region?.identifier ?? "FR"
        self.regionCode = YouTubeEndpoint.normalizeRegionCode(resolvedRegion)
        self.moods = moods
    }

    var featuredTracks: [Track] {
        Array(trendingTracks.prefix(Self.maxFeaturedCount))
    }

    var remainingTrendingTracks: [Track] {
        trendingTracks.count > Self.maxFeaturedCount
            ? Array(trendingTracks.dropFirst(Self.maxFeaturedCount))
            : []
    }

    var hasTrendingContent: Bool {
        !trendingTracks.isEmpty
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
        refreshErrorKey = nil
        isRefreshing = false
        phase = .loading

        let targetRegion = regionCode
        let service = catalogService

        taskCanceller.setLoadTask(Task { @MainActor [weak self] in
            do throws(NetworkError) {
                let fetchedTracks = try await service.fetchTrendingTracks(regionCode: targetRegion)
                guard let self, !Task.isCancelled, self.loadGeneration == currentGeneration else {
                    return
                }
                self.trendingTracks = fetchedTracks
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

    func refresh() async {
        loadGeneration &+= 1
        let currentGeneration = loadGeneration
        taskCanceller.cancel()
        refreshErrorKey = nil

        if hasLoadedOnce && !trendingTracks.isEmpty {
            phase = .loaded
        } else {
            phase = .loading
        }
        isRefreshing = true

        let targetRegion = regionCode
        let service = catalogService

        let task = Task { @MainActor [weak self] in
            if Task.isCancelled {
                guard let self, self.loadGeneration == currentGeneration else {
                    return
                }
                self.isRefreshing = false
                if self.phase == .loading {
                    self.phase = self.hasLoadedOnce ? .loaded : .idle
                }
                return
            }

            do throws(NetworkError) {
                let fetchedTracks = try await service.fetchTrendingTracks(regionCode: targetRegion)
                guard let self, self.loadGeneration == currentGeneration else {
                    return
                }
                if Task.isCancelled {
                    self.isRefreshing = false
                    if self.phase == .loading {
                        self.phase = self.hasLoadedOnce ? .loaded : .idle
                    }
                    return
                }
                self.trendingTracks = fetchedTracks
                self.hasLoadedOnce = true
                self.phase = .loaded
                self.refreshErrorKey = nil
                self.isRefreshing = false
            } catch {
                guard let self, self.loadGeneration == currentGeneration else {
                    return
                }
                self.isRefreshing = false
                if Task.isCancelled || error == .cancelled {
                    if self.phase == .loading {
                        self.phase = self.hasLoadedOnce ? .loaded : .idle
                    }
                    return
                }
                let presentation = NetworkErrorMessageResolver.resolve(error)
                if self.hasLoadedOnce && !self.trendingTracks.isEmpty {
                    self.phase = .loaded
                    self.refreshErrorKey = presentation.messageKey
                } else {
                    self.phase = .failed(presentation)
                }
            }
        }

        taskCanceller.setLoadTask(task)

        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }

        if loadGeneration == currentGeneration {
            isRefreshing = false
            if phase == .loading {
                phase = hasLoadedOnce ? .loaded : .idle
            }
        }
    }

    func dismissRefreshError() {
        refreshErrorKey = nil
    }

    func tearDown() {
        loadGeneration &+= 1
        taskCanceller.cancel()
        isRefreshing = false
        if phase == .loading {
            phase = hasLoadedOnce ? .loaded : .idle
        }
    }
}
