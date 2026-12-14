import Foundation
import Observation

/// Active catalog source targeted by the unified Music search screen.
enum MusicSearchProvider: String, CaseIterable, Identifiable, Sendable {
    case youTube
    case audius

    var id: String { rawValue }

    /// Canonical localization key defined in `Localizable.xcstrings`.
    var localizedTitleKey: String {
        switch self {
        case .youTube:
            return "search.provider.youtube"
        case .audius:
            return "search.provider.audius"
        }
    }
}

/// Lifecycle state of the unified Music search screen.
enum SearchPhase: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed(ErrorPresentation)
}

/// Highlighted top match surfaced in the `.all` search scope.
enum SearchTopResult: Equatable, Sendable {
    case artist(Artist)
    case track(Track)
}

/// Non-isolated RAII holder cancelling pending search, debounce, and pagination tasks on deallocation.
private final class SearchTaskCanceller {
    private var debounceTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var loadMoreTask: Task<Void, Never>?

    deinit {
        cancelAll()
    }

    func setDebounceTask(_ task: Task<Void, Never>?) {
        debounceTask?.cancel()
        debounceTask = task
    }

    func cancelDebounce() {
        debounceTask?.cancel()
        debounceTask = nil
    }

    func setSearchTask(_ task: Task<Void, Never>?) {
        searchTask?.cancel()
        searchTask = task
    }

    func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
    }

    func setLoadMoreTask(_ task: Task<Void, Never>?) {
        loadMoreTask?.cancel()
        loadMoreTask = task
    }

    func cancelLoadMore() {
        loadMoreTask?.cancel()
        loadMoreTask = nil
    }

    func cancelAll() {
        debounceTask?.cancel()
        debounceTask = nil
        searchTask?.cancel()
        searchTask = nil
        loadMoreTask?.cancel()
        loadMoreTask = nil
    }
}

/// Main-actor observable state coordinator for quota-disciplined unified music search.
///
/// Network `search.list` calls are strictly restricted to explicit search submission,
/// suggestion selection, pagination (`loadMore`), retry, or explicit targeted scope search.
/// Typing triggers only local debounced filtering over `SearchHistoryItem` entries (0 API units),
/// and switching `selectedScope` after `.all` projects cached results locally (0 API units).
@MainActor
@Observable
final class MusicSearchViewModel {
    private let catalogService: any MusicCatalogService
    private let libraryRepository: any LibraryRepositoryProtocol
    private let audiusService: (any AudiusCatalogService)?
    private let debounceDuration: Duration

    var queryText: String = ""
    var selectedScope: SearchScope = .all {
        didSet {
            guard selectedScope != oldValue else {
                return
            }
            guard selectedProvider == .youTube else {
                return
            }
            if case .failed = phase, activePageForSelectedScope != nil {
                phase = .loaded
            }
        }
    }
    var selectedProvider: MusicSearchProvider = .youTube {
        didSet {
            guard selectedProvider != oldValue else {
                return
            }
            handleProviderChange()
        }
    }
    var isSearchPresented: Bool = false

    private(set) var submittedQuery: String? = nil
    private(set) var recentSearches: [SearchHistoryItem] = []
    private(set) var filteredSuggestions: [SearchHistoryItem] = []
    private(set) var phase: SearchPhase = .idle
    private(set) var isLoadingMore: Bool = false
    private(set) var paginationErrorKey: String? = nil
    private(set) var inlineValidationKey: String? = nil
    private var resultsByScope: [SearchScope: YouTubeSearchPage] = [:]
    private var audiusTracksByQuery: [String: [Track]] = [:]

    @ObservationIgnored private var searchGeneration: UInt64 = 0
    @ObservationIgnored private var debounceGeneration: UInt64 = 0
    @ObservationIgnored private let taskCanceller = SearchTaskCanceller()

    init(
        catalogService: any MusicCatalogService,
        libraryRepository: any LibraryRepositoryProtocol,
        audiusService: (any AudiusCatalogService)? = nil,
        debounceDuration: Duration = .milliseconds(250)
    ) {
        self.catalogService = catalogService
        self.libraryRepository = libraryRepository
        self.audiusService = audiusService
        self.debounceDuration = debounceDuration
    }

    var supportsAudiusSearch: Bool {
        audiusService != nil
    }

    // MARK: - Computed Scope Projections (0-Unit Filtering)

    private var activePageForSelectedScope: YouTubeSearchPage? {
        if let scoped = resultsByScope[selectedScope] {
            return scoped
        }
        guard selectedScope != .all, let allPage = resultsByScope[.all] else {
            return nil
        }
        switch selectedScope {
        case .all:
            return allPage
        case .tracks:
            return YouTubeSearchPage(
                tracks: allPage.tracks,
                artists: [],
                playlists: [],
                nextPageToken: nil
            )
        case .artists:
            return YouTubeSearchPage(
                tracks: [],
                artists: allPage.artists,
                playlists: [],
                nextPageToken: nil
            )
        case .playlists:
            return YouTubeSearchPage(
                tracks: [],
                artists: [],
                playlists: allPage.playlists,
                nextPageToken: nil
            )
        }
    }

    var displayedTracks: [Track] {
        switch selectedProvider {
        case .youTube:
            guard selectedScope == .all || selectedScope == .tracks else {
                return []
            }
            return activePageForSelectedScope?.tracks ?? []
        case .audius:
            guard let query = submittedQuery else {
                return []
            }
            return audiusTracksByQuery[query.lowercased()] ?? []
        }
    }

    var displayedArtists: [Artist] {
        guard selectedProvider == .youTube, selectedScope == .all || selectedScope == .artists else {
            return []
        }
        return activePageForSelectedScope?.artists ?? []
    }

    var displayedPlaylists: [MusicPlaylist] {
        guard selectedProvider == .youTube, selectedScope == .all || selectedScope == .playlists else {
            return []
        }
        return activePageForSelectedScope?.playlists ?? []
    }

    var hasDisplayedResults: Bool {
        !displayedTracks.isEmpty || !displayedArtists.isEmpty || !displayedPlaylists.isEmpty
    }

    var topResult: SearchTopResult? {
        guard phase == .loaded else {
            return nil
        }
        switch selectedProvider {
        case .youTube:
            guard selectedScope == .all else {
                return nil
            }
            if let firstArtist = displayedArtists.first {
                return .artist(firstArtist)
            }
            if let firstTrack = displayedTracks.first {
                return .track(firstTrack)
            }
            return nil
        case .audius:
            return displayedTracks.first.map { .track($0) }
        }
    }

    var canLoadMore: Bool {
        guard selectedProvider == .youTube else {
            return false
        }
        return phase == .loaded && !isLoadingMore && (resultsByScope[selectedScope]?.nextPageToken != nil)
    }

    var canRunTargetedScopeSearch: Bool {
        guard selectedProvider == .youTube else {
            return false
        }
        return phase == .loaded
            && submittedQuery != nil
            && resultsByScope[selectedScope] == nil
            && !hasDisplayedResults
    }

    var isShowingSuggestions: Bool {
        let sanitized = InputSanitizer.sanitizeLocalFilter(queryText)
        guard !sanitized.isEmpty else {
            return false
        }
        return submittedQuery == nil || sanitized.lowercased() != submittedQuery?.lowercased()
    }

    // MARK: - Actions

    func loadSearchHistory() {
        if let history = try? libraryRepository.fetchSearchHistory() {
            recentSearches = history
        }
        applyLocalSuggestionFilter()
    }

    func requestSearchFocus() {
        isSearchPresented = true
    }

    func onQueryTextChanged() {
        inlineValidationKey = nil
        debounceGeneration &+= 1
        taskCanceller.cancelDebounce()

        let sanitizedFilter = InputSanitizer.sanitizeLocalFilter(queryText)
        if sanitizedFilter.isEmpty {
            searchGeneration &+= 1
            taskCanceller.cancelSearch()
            taskCanceller.cancelLoadMore()
            submittedQuery = nil
            resultsByScope = [:]
            audiusTracksByQuery = [:]
            phase = .idle
            isLoadingMore = false
            paginationErrorKey = nil
            filteredSuggestions = recentSearches
            return
        }

        let currentGeneration = debounceGeneration
        let delay = debounceDuration
        if delay <= .zero {
            applyLocalSuggestionFilter()
            return
        }

        taskCanceller.setDebounceTask(Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, !Task.isCancelled, self.debounceGeneration == currentGeneration else {
                return
            }
            self.applyLocalSuggestionFilter()
        })
    }

    func submitSearch() {
        debounceGeneration &+= 1
        taskCanceller.cancelDebounce()

        let sanitized: String
        do {
            sanitized = try InputSanitizer.sanitizeSearchQuery(queryText)
        } catch {
            inlineValidationKey = "search.error.too_short.message"
            return
        }

        inlineValidationKey = nil
        queryText = sanitized

        try? libraryRepository.recordSearch(query: sanitized)
        if let updatedHistory = try? libraryRepository.fetchSearchHistory() {
            recentSearches = updatedHistory
        }
        applyLocalSuggestionFilter()

        if submittedQuery?.lowercased() != sanitized.lowercased() {
            resultsByScope = [:]
            submittedQuery = sanitized
        } else {
            submittedQuery = sanitized
        }

        switch selectedProvider {
        case .youTube:
            if resultsByScope[selectedScope] != nil {
                searchGeneration &+= 1
                taskCanceller.cancelSearch()
                taskCanceller.cancelLoadMore()
                isLoadingMore = false
                paginationErrorKey = nil
                phase = .loaded
                return
            }
            executeSearch(query: sanitized, scope: selectedScope)

        case .audius:
            let cacheKey = sanitized.lowercased()
            if audiusTracksByQuery[cacheKey] != nil {
                searchGeneration &+= 1
                taskCanceller.cancelSearch()
                taskCanceller.cancelLoadMore()
                isLoadingMore = false
                paginationErrorKey = nil
                phase = .loaded
                return
            }
            executeAudiusSearch(query: sanitized)
        }
    }

    func selectSuggestion(_ item: SearchHistoryItem) {
        queryText = item.displayQuery
        submitSearch()
    }

    func searchCurrentScopeTargeted() {
        guard selectedProvider == .youTube,
              let query = submittedQuery,
              resultsByScope[selectedScope] == nil
        else {
            return
        }
        executeSearch(query: query, scope: selectedScope)
    }

    func retry() {
        if let submittedQuery {
            switch selectedProvider {
            case .youTube:
                executeSearch(query: submittedQuery, scope: selectedScope)
            case .audius:
                executeAudiusSearch(query: submittedQuery)
            }
        } else {
            submitSearch()
        }
    }

    func loadMore() {
        guard selectedProvider == .youTube,
              phase == .loaded,
              !isLoadingMore,
              let query = submittedQuery,
              let currentPage = resultsByScope[selectedScope],
              let nextToken = currentPage.nextPageToken
        else {
            return
        }

        isLoadingMore = true
        paginationErrorKey = nil

        let targetScope = selectedScope
        let currentGeneration = searchGeneration
        let service = catalogService

        taskCanceller.setLoadMoreTask(Task { @MainActor [weak self] in
            do throws(NetworkError) {
                let nextPage = try await service.search(
                    query: query,
                    scope: targetScope,
                    pageToken: nextToken
                )
                guard let self, !Task.isCancelled, self.searchGeneration == currentGeneration else {
                    return
                }
                let basePage = self.resultsByScope[targetScope] ?? currentPage
                self.resultsByScope[targetScope] = Self.mergePages(basePage, with: nextPage)
                self.isLoadingMore = false
            } catch {
                guard let self, !Task.isCancelled, self.searchGeneration == currentGeneration else {
                    return
                }
                if error == .cancelled {
                    self.isLoadingMore = false
                    return
                }
                self.paginationErrorKey = NetworkErrorMessageResolver.resolve(error).messageKey
                self.isLoadingMore = false
            }
        })
    }

    func removeSearchHistoryItem(_ item: SearchHistoryItem) {
        try? libraryRepository.removeSearchHistoryItem(normalizedQuery: item.normalizedQuery)
        if let updatedHistory = try? libraryRepository.fetchSearchHistory() {
            recentSearches = updatedHistory
        } else {
            recentSearches.removeAll { $0.normalizedQuery == item.normalizedQuery }
        }
        applyLocalSuggestionFilter()
    }

    func clearSearchHistory() {
        try? libraryRepository.clearSearchHistory()
        recentSearches = []
        filteredSuggestions = []
    }

    func dismissPaginationError() {
        paginationErrorKey = nil
    }

    func dismissInlineValidation() {
        inlineValidationKey = nil
    }

    func tearDown() {
        debounceGeneration &+= 1
        searchGeneration &+= 1
        taskCanceller.cancelAll()
        isLoadingMore = false
    }

    // MARK: - Private Helpers

    private func handleProviderChange() {
        searchGeneration &+= 1
        taskCanceller.cancelSearch()
        taskCanceller.cancelLoadMore()
        isLoadingMore = false
        paginationErrorKey = nil

        guard let query = submittedQuery else {
            if phase != .idle {
                phase = .idle
            }
            return
        }

        switch selectedProvider {
        case .youTube:
            if activePageForSelectedScope != nil {
                phase = .loaded
            } else {
                executeSearch(query: query, scope: selectedScope)
            }
        case .audius:
            let cacheKey = query.lowercased()
            if audiusTracksByQuery[cacheKey] != nil {
                phase = .loaded
            } else {
                executeAudiusSearch(query: query)
            }
        }
    }

    private func executeAudiusSearch(query: String) {
        guard let service = audiusService else {
            phase = .idle
            return
        }

        searchGeneration &+= 1
        let currentGeneration = searchGeneration
        taskCanceller.cancelSearch()
        taskCanceller.cancelLoadMore()

        isLoadingMore = false
        paginationErrorKey = nil
        inlineValidationKey = nil
        phase = .loading

        let cacheKey = query.lowercased()
        taskCanceller.setSearchTask(Task { @MainActor [weak self] in
            do throws(NetworkError) {
                let tracks = try await service.searchTracks(query: query)
                guard let self, !Task.isCancelled, self.searchGeneration == currentGeneration else {
                    return
                }
                self.audiusTracksByQuery[cacheKey] = tracks
                self.phase = .loaded
            } catch {
                guard let self, !Task.isCancelled, self.searchGeneration == currentGeneration else {
                    return
                }
                if error == .cancelled {
                    self.phase = self.audiusTracksByQuery[cacheKey] != nil ? .loaded : .idle
                    return
                }
                self.phase = .failed(NetworkErrorMessageResolver.resolve(error))
            }
        })
    }

    private func executeSearch(query: String, scope: SearchScope) {
        searchGeneration &+= 1
        let currentGeneration = searchGeneration
        taskCanceller.cancelSearch()
        taskCanceller.cancelLoadMore()

        isLoadingMore = false
        paginationErrorKey = nil
        inlineValidationKey = nil
        phase = .loading

        let service = catalogService
        taskCanceller.setSearchTask(Task { @MainActor [weak self] in
            do throws(NetworkError) {
                let page = try await service.search(query: query, scope: scope, pageToken: nil)
                guard let self, !Task.isCancelled, self.searchGeneration == currentGeneration else {
                    return
                }
                self.resultsByScope[scope] = page
                self.phase = .loaded
            } catch {
                guard let self, !Task.isCancelled, self.searchGeneration == currentGeneration else {
                    return
                }
                if error == .cancelled {
                    self.phase = self.activePageForSelectedScope != nil ? .loaded : .idle
                    return
                }
                if self.selectedScope != scope && self.activePageForSelectedScope != nil {
                    self.phase = .loaded
                    return
                }
                self.phase = .failed(NetworkErrorMessageResolver.resolve(error))
            }
        })
    }

    private func applyLocalSuggestionFilter() {
        let filter = InputSanitizer.sanitizeLocalFilter(queryText)
        guard !filter.isEmpty else {
            filteredSuggestions = recentSearches
            return
        }
        filteredSuggestions = recentSearches.filter { item in
            item.displayQuery.localizedStandardContains(filter)
        }
    }

    private static func mergePages(
        _ existing: YouTubeSearchPage,
        with incoming: YouTubeSearchPage
    ) -> YouTubeSearchPage {
        YouTubeSearchPage(
            tracks: appendUnique(existing.tracks, incoming.tracks),
            artists: appendUnique(existing.artists, incoming.artists),
            playlists: appendUnique(existing.playlists, incoming.playlists),
            nextPageToken: incoming.nextPageToken
        )
    }

    private static func appendUnique<Element: Identifiable>(
        _ existing: [Element],
        _ incoming: [Element]
    ) -> [Element] where Element.ID: Hashable {
        var seen = Set(existing.map(\.id))
        var merged = existing
        merged.reserveCapacity(existing.count + incoming.count)
        for item in incoming where seen.insert(item.id).inserted {
            merged.append(item)
        }
        return merged
    }
}
