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

    private(set) var backgroundAudioTracks: [Track] = []
    private(set) var backgroundAudioPhase: DetailLoadPhase = .idle

    private let catalogService: any MusicCatalogService
    private let audiusService: (any AudiusCatalogService)?
    @ObservationIgnored private var hasLoadedOnce: Bool = false
    @ObservationIgnored private var loadGeneration: UInt64 = 0
    @ObservationIgnored private let taskCanceller = DiscoverTaskCanceller()
    @ObservationIgnored private var hasLoadedBackgroundAudioOnce: Bool = false
    @ObservationIgnored private var backgroundAudioGeneration: UInt64 = 0
    @ObservationIgnored private let backgroundAudioCanceller = DiscoverTaskCanceller()

    init(
        catalogService: any MusicCatalogService,
        audiusService: (any AudiusCatalogService)? = nil,
        regionCode: String? = nil,
        moods: [MoodCategory] = MoodCategory.defaults
    ) {
        self.catalogService = catalogService
        self.audiusService = audiusService
        let resolvedRegion = regionCode ?? Locale.current.region?.identifier ?? "FR"
        self.regionCode = YouTubeEndpoint.normalizeRegionCode(resolvedRegion)
        self.moods = moods
    }

    var supportsBackgroundAudio: Bool {
        audiusService != nil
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
        if phase == .idle {
            reload()
        }
        loadBackgroundAudioIfNeeded()
    }

    func loadBackgroundAudioIfNeeded() {
        guard audiusService != nil, backgroundAudioPhase == .idle else {
            return
        }
        reloadBackgroundAudio()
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

    func reloadBackgroundAudio() {
        guard let service = audiusService else {
            return
        }
        backgroundAudioGeneration &+= 1
        let currentGeneration = backgroundAudioGeneration
        backgroundAudioCanceller.cancel()
        backgroundAudioPhase = .loading

        backgroundAudioCanceller.setLoadTask(Task { @MainActor [weak self] in
            do throws(NetworkError) {
                let fetchedTracks = try await service.fetchTrendingTracks()
                guard let self, !Task.isCancelled, self.backgroundAudioGeneration == currentGeneration else {
                    return
                }
                self.backgroundAudioTracks = fetchedTracks
                self.hasLoadedBackgroundAudioOnce = true
                self.backgroundAudioPhase = .loaded
            } catch {
                guard let self, !Task.isCancelled, self.backgroundAudioGeneration == currentGeneration else {
                    return
                }
                if error == .cancelled {
                    self.backgroundAudioPhase = self.hasLoadedBackgroundAudioOnce ? .loaded : .idle
                    return
                }
                self.backgroundAudioPhase = .failed(NetworkErrorMessageResolver.resolve(error))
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
                    if self.phase == .loading {
                        self.phase = self.hasLoadedOnce ? .loaded : .idle
                    }
                    return
                }
                self.trendingTracks = fetchedTracks
                self.hasLoadedOnce = true
                self.phase = .loaded
                self.refreshErrorKey = nil
            } catch {
                guard let self, self.loadGeneration == currentGeneration else {
                    return
                }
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

        let backgroundAudioRefresh: (generation: UInt64, task: Task<Void, Never>)?
        if let audiusService {
            backgroundAudioGeneration &+= 1
            let currentBackgroundGeneration = backgroundAudioGeneration
            backgroundAudioCanceller.cancel()

            if hasLoadedBackgroundAudioOnce && !backgroundAudioTracks.isEmpty {
                backgroundAudioPhase = .loaded
            } else {
                backgroundAudioPhase = .loading
            }

            let bgTask = Task { @MainActor [weak self] in
                if Task.isCancelled {
                    guard let self, self.backgroundAudioGeneration == currentBackgroundGeneration else {
                        return
                    }
                    if self.backgroundAudioPhase == .loading {
                        self.backgroundAudioPhase = self.hasLoadedBackgroundAudioOnce ? .loaded : .idle
                    }
                    return
                }

                do throws(NetworkError) {
                    let fetchedTracks = try await audiusService.fetchTrendingTracks()
                    guard let self, self.backgroundAudioGeneration == currentBackgroundGeneration else {
                        return
                    }
                    if Task.isCancelled {
                        if self.backgroundAudioPhase == .loading {
                            self.backgroundAudioPhase = self.hasLoadedBackgroundAudioOnce ? .loaded : .idle
                        }
                        return
                    }
                    self.backgroundAudioTracks = fetchedTracks
                    self.hasLoadedBackgroundAudioOnce = true
                    self.backgroundAudioPhase = .loaded
                } catch {
                    guard let self, self.backgroundAudioGeneration == currentBackgroundGeneration else {
                        return
                    }
                    if Task.isCancelled || error == .cancelled {
                        if self.backgroundAudioPhase == .loading {
                            self.backgroundAudioPhase = self.hasLoadedBackgroundAudioOnce ? .loaded : .idle
                        }
                        return
                    }
                    if self.hasLoadedBackgroundAudioOnce && !self.backgroundAudioTracks.isEmpty {
                        self.backgroundAudioPhase = .loaded
                    } else {
                        self.backgroundAudioPhase = .failed(NetworkErrorMessageResolver.resolve(error))
                    }
                }
            }

            backgroundAudioCanceller.setLoadTask(bgTask)
            backgroundAudioRefresh = (currentBackgroundGeneration, bgTask)
        } else {
            backgroundAudioRefresh = nil
        }

        let backgroundTask = backgroundAudioRefresh?.task
        await withTaskCancellationHandler {
            await task.value
            if let backgroundTask {
                await backgroundTask.value
            }
        } onCancel: {
            task.cancel()
            backgroundTask?.cancel()
        }

        if loadGeneration == currentGeneration {
            isRefreshing = false
            if phase == .loading {
                phase = hasLoadedOnce ? .loaded : .idle
            }
        }
        if let currentBackgroundGeneration = backgroundAudioRefresh?.generation,
           backgroundAudioGeneration == currentBackgroundGeneration,
           backgroundAudioPhase == .loading {
            backgroundAudioPhase = hasLoadedBackgroundAudioOnce ? .loaded : .idle
        }
    }

    func dismissRefreshError() {
        refreshErrorKey = nil
    }

    func tearDown() {
        loadGeneration &+= 1
        taskCanceller.cancel()
        backgroundAudioGeneration &+= 1
        backgroundAudioCanceller.cancel()
        isRefreshing = false
        if phase == .loading {
            phase = hasLoadedOnce ? .loaded : .idle
        }
        if backgroundAudioPhase == .loading {
            backgroundAudioPhase = hasLoadedBackgroundAudioOnce ? .loaded : .idle
        }
    }
}
