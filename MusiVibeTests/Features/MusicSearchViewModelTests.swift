import Foundation
import SwiftData
import Testing
@testable import MusiVibe

@Suite("MusicSearchViewModelTests")
@MainActor
struct MusicSearchViewModelTests {
    private struct SearchCall: Equatable, Hashable, Sendable {
        let query: String
        let scope: SearchScope
        let pageToken: String?
    }

    private actor MockCatalogService: MusicCatalogService {
        private(set) var searchCalls: [SearchCall] = []
        private var responses: [SearchCall: Result<YouTubeSearchPage, NetworkError>] = [:]

        private var gatedQueries: Set<String> = []
        private var startedGatedQueries: Set<String> = []
        private var gateContinuations: [String: CheckedContinuation<Void, Never>] = [:]
        private var startWaiters: [String: CheckedContinuation<Void, Never>] = [:]

        func setResponse(
            _ response: Result<YouTubeSearchPage, NetworkError>,
            forQuery query: String,
            scope: SearchScope,
            pageToken: String? = nil
        ) {
            responses[SearchCall(query: query, scope: scope, pageToken: pageToken)] = response
        }

        func gate(query: String) {
            startedGatedQueries.remove(query)
            gatedQueries.insert(query)
        }

        func waitUntilStarted(query: String) async {
            if startedGatedQueries.contains(query) {
                return
            }
            await withCheckedContinuation { continuation in
                startWaiters[query] = continuation
            }
        }

        func releaseGate(query: String) {
            gatedQueries.remove(query)
            if let continuation = gateContinuations.removeValue(forKey: query) {
                continuation.resume()
            }
        }

        func search(
            query: String,
            scope: SearchScope,
            pageToken: String?
        ) async throws(NetworkError) -> YouTubeSearchPage {
            let call = SearchCall(query: query, scope: scope, pageToken: pageToken)
            searchCalls.append(call)

            if gatedQueries.contains(query) {
                startedGatedQueries.insert(query)
                if let waiter = startWaiters.removeValue(forKey: query) {
                    waiter.resume()
                }
                await withCheckedContinuation { continuation in
                    gateContinuations[query] = continuation
                }
            }

            let result = responses[call] ?? .success(YouTubeSearchPage())
            switch result {
            case .success(let page):
                return page
            case .failure(let error):
                throw error
            }
        }

        func fetchTrendingTracks(regionCode: String) async throws(NetworkError) -> [Track] {
            []
        }

        func fetchMoodTracks(mood: MoodCategory) async throws(NetworkError) -> [Track] {
            []
        }

        func fetchArtistDetail(channelID: String) async throws(NetworkError) -> ArtistDetail {
            ArtistDetail(artist: Artist(id: channelID, name: "Stub Artist"))
        }

        func fetchPlaylistTracks(playlistID: String) async throws(NetworkError) -> [Track] {
            []
        }
    }

    private actor MockAudiusCatalogService: AudiusCatalogService {
        private(set) var searchCalls: [String] = []
        private var responses: [String: Result<[Track], NetworkError>] = [:]

        func setResponse(_ response: Result<[Track], NetworkError>, forQuery query: String) {
            responses[query] = response
        }

        func fetchTrendingTracks(genre: String?) async throws(NetworkError) -> [Track] {
            []
        }

        func searchTracks(query: String) async throws(NetworkError) -> [Track] {
            searchCalls.append(query)
            let result = responses[query] ?? .success([])
            switch result {
            case .success(let tracks):
                return tracks
            case .failure(let error):
                throw error
            }
        }
    }

    private struct Harness {
        let container: ModelContainer
        let clock: TestClock
        let repository: SwiftDataLibraryRepository
        let catalog: MockCatalogService
        let audius: MockAudiusCatalogService?
        let viewModel: MusicSearchViewModel
    }

    private func makeHarness(
        audiusService: MockAudiusCatalogService? = nil,
        debounceDuration: Duration = .zero
    ) throws -> Harness {
        let container = try ModelContainerFactory.makeInMemory()
        let clock = TestClock(initialDate: Date(timeIntervalSince1970: 1_734_000_000))
        let repository = SwiftDataLibraryRepository(
            modelContext: container.mainContext,
            timeProvider: clock
        )
        let catalog = MockCatalogService()
        let viewModel = MusicSearchViewModel(
            catalogService: catalog,
            libraryRepository: repository,
            audiusService: audiusService,
            debounceDuration: debounceDuration
        )
        return Harness(
            container: container,
            clock: clock,
            repository: repository,
            catalog: catalog,
            audius: audiusService,
            viewModel: viewModel
        )
    }

    private func makeAudiusTrack(id: String, title: String? = nil) throws -> Track {
        let streamURL = try #require(URL(string: "https://api.audius.co/v1/tracks/\(id)/stream"))
        return Track(
            id: "audius:\(id)",
            title: title ?? "Audius Track \(id)",
            artistName: "Audius Artist \(id)",
            durationSeconds: 215,
            source: .directAudio(url: streamURL)
        )
    }

    private func makeTrack(id: String, title: String? = nil) -> Track {
        Track(
            id: id,
            title: title ?? "Track \(id)",
            artistName: "Artist \(id)",
            durationSeconds: 195,
            source: .youTube(videoID: id)
        )
    }

    private func makeArtist(id: String, name: String? = nil) -> Artist {
        Artist(id: id, name: name ?? "Artist \(id)")
    }

    private func makePlaylist(id: String, title: String? = nil) -> MusicPlaylist {
        MusicPlaylist(
            id: id,
            title: title ?? "Playlist \(id)",
            subtitle: "Curator",
            trackCount: 12,
            origin: .youTube(playlistID: id)
        )
    }

    private func waitUntil(
        timeoutMilliseconds: Int = 2_000,
        condition: () -> Bool
    ) async -> Bool {
        let attempts = max(1, timeoutMilliseconds / 5)
        for _ in 0..<attempts {
            if condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    // MARK: - 1. Quota Discipline: Typing = 0 API Calls + Local Debounce

    @Test func typingSequentialQueriesTriggersZeroAPICallsAndDebouncesLocalSuggestions() async throws {
        let harness = try makeHarness(debounceDuration: .milliseconds(30))
        try harness.repository.recordSearch(query: "Daft Punk")
        harness.clock.advance(by: 10)
        try harness.repository.recordSearch(query: "David Bowie")
        harness.clock.advance(by: 10)
        try harness.repository.recordSearch(query: "Énergie Mix")

        harness.viewModel.loadSearchHistory()
        #expect(harness.viewModel.recentSearches.count == 3)
        #expect(harness.viewModel.filteredSuggestions.count == 3)

        for partial in ["d", "da", "daf", "daft punk"] {
            harness.viewModel.queryText = partial
            harness.viewModel.onQueryTextChanged()
        }

        let matchedDaft = await waitUntil {
            harness.viewModel.filteredSuggestions.map(\.displayQuery) == ["Daft Punk"]
        }
        #expect(matchedDaft == true)
        #expect(harness.viewModel.isShowingSuggestions == true)
        #expect(harness.viewModel.phase == .idle)
        #expect(await harness.catalog.searchCalls.isEmpty)

        harness.viewModel.queryText = "ener"
        harness.viewModel.onQueryTextChanged()

        let matchedAccent = await waitUntil {
            harness.viewModel.filteredSuggestions.map(\.displayQuery) == ["Énergie Mix"]
        }
        #expect(matchedAccent == true)
        #expect(await harness.catalog.searchCalls.isEmpty)

        harness.viewModel.tearDown()
    }

    // MARK: - 2. Clearing Query Resets State With 0 API Calls

    @Test func clearingQueryTextResetsToIdleAndRestoresRecentSearchesWithZeroAPICalls() async throws {
        let harness = try makeHarness()
        try harness.repository.recordSearch(query: "Justice")
        harness.viewModel.loadSearchHistory()

        let page = YouTubeSearchPage(
            tracks: [makeTrack(id: "v1")],
            artists: [makeArtist(id: "c1", name: "Daft Punk")],
            playlists: [makePlaylist(id: "pl1")],
            nextPageToken: "tok-2"
        )
        await harness.catalog.setResponse(.success(page), forQuery: "Daft Punk", scope: .all)

        harness.viewModel.queryText = "Daft Punk"
        harness.viewModel.submitSearch()
        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)
        #expect(await harness.catalog.searchCalls.count == 1)

        harness.viewModel.queryText = "   \t "
        harness.viewModel.onQueryTextChanged()

        #expect(harness.viewModel.phase == .idle)
        #expect(harness.viewModel.submittedQuery == nil)
        #expect(harness.viewModel.displayedTracks.isEmpty)
        #expect(harness.viewModel.displayedArtists.isEmpty)
        #expect(harness.viewModel.displayedPlaylists.isEmpty)
        #expect(harness.viewModel.hasDisplayedResults == false)
        #expect(harness.viewModel.topResult == nil)
        #expect(harness.viewModel.canLoadMore == false)
        #expect(harness.viewModel.isShowingSuggestions == false)
        #expect(harness.viewModel.filteredSuggestions == harness.viewModel.recentSearches)
        #expect(await harness.catalog.searchCalls.count == 1)
    }

    // MARK: - 3. Submit Validation, Sanitization, History Recording, Results & Top Result

    @Test func submitSearchSanitizesRejectsShortInputRecordsHistoryAndLoadsResults() async throws {
        let harness = try makeHarness()
        #expect(harness.viewModel.isSearchPresented == false)
        harness.viewModel.requestSearchFocus()
        #expect(harness.viewModel.isSearchPresented == true)

        harness.viewModel.queryText = "   "
        harness.viewModel.submitSearch()
        #expect(harness.viewModel.inlineValidationKey == "search.error.too_short.message")
        #expect(harness.viewModel.phase == .idle)
        #expect(await harness.catalog.searchCalls.isEmpty)

        harness.viewModel.queryText = "a"
        harness.viewModel.submitSearch()
        #expect(harness.viewModel.inlineValidationKey == "search.error.too_short.message")
        #expect(await harness.catalog.searchCalls.isEmpty)

        let artist = makeArtist(id: "ch-dp", name: "Daft Punk")
        let track = makeTrack(id: "trk-1", title: "Around the World")
        let playlist = makePlaylist(id: "pl-1", title: "Discovery Essentials")
        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [track], artists: [artist], playlists: [playlist])),
            forQuery: "Daft Punk",
            scope: .all
        )

        harness.viewModel.queryText = "  Daft   Punk \n "
        harness.viewModel.submitSearch()

        #expect(harness.viewModel.inlineValidationKey == nil)
        #expect(harness.viewModel.queryText == "Daft Punk")
        #expect(harness.viewModel.submittedQuery == "Daft Punk")
        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)

        #expect(harness.viewModel.displayedTracks == [track])
        #expect(harness.viewModel.displayedArtists == [artist])
        #expect(harness.viewModel.displayedPlaylists == [playlist])
        #expect(harness.viewModel.hasDisplayedResults == true)
        #expect(harness.viewModel.topResult == .artist(artist))
        #expect(harness.viewModel.isShowingSuggestions == false)

        let storedHistory = try harness.repository.fetchSearchHistory()
        #expect(storedHistory.map(\.displayQuery) == ["Daft Punk"])
        #expect(harness.viewModel.recentSearches.map(\.displayQuery) == ["Daft Punk"])

        // Re-submitting the exact same query in an already loaded scope triggers 0 extra API calls.
        harness.viewModel.queryText = "daft punk"
        harness.viewModel.submitSearch()
        #expect(harness.viewModel.phase == .loaded)
        #expect(await harness.catalog.searchCalls.count == 1)

        // When `.all` returns tracks without artists, `topResult` falls back to the first track.
        let trackOnly = makeTrack(id: "trk-only", title: "Genesis")
        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [trackOnly], artists: [], playlists: [])),
            forQuery: "Justice",
            scope: .all
        )
        harness.viewModel.queryText = "Justice"
        harness.viewModel.submitSearch()
        #expect(await waitUntil { harness.viewModel.displayedTracks == [trackOnly] } == true)
        #expect(harness.viewModel.topResult == .track(trackOnly))
    }

    // MARK: - 4. Scope Switching After `.all` = 0 Additional API Calls

    @Test func switchingScopeAfterAllFiltersLocallyWithZeroAdditionalAPICalls() async throws {
        let harness = try makeHarness()
        let track = makeTrack(id: "t1")
        let artist = makeArtist(id: "a1")
        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [track], artists: [artist], playlists: [], nextPageToken: "all-next")),
            forQuery: "French Touch",
            scope: .all
        )

        harness.viewModel.queryText = "French Touch"
        harness.viewModel.submitSearch()
        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)
        #expect(await harness.catalog.searchCalls.count == 1)
        #expect(harness.viewModel.canLoadMore == true)
        #expect(harness.viewModel.canRunTargetedScopeSearch == false)

        harness.viewModel.selectedScope = .tracks
        #expect(harness.viewModel.displayedTracks == [track])
        #expect(harness.viewModel.displayedArtists.isEmpty)
        #expect(harness.viewModel.displayedPlaylists.isEmpty)
        #expect(harness.viewModel.topResult == nil)
        #expect(harness.viewModel.canLoadMore == false)
        #expect(harness.viewModel.canRunTargetedScopeSearch == false)

        harness.viewModel.selectedScope = .artists
        #expect(harness.viewModel.displayedTracks.isEmpty)
        #expect(harness.viewModel.displayedArtists == [artist])
        #expect(harness.viewModel.displayedPlaylists.isEmpty)
        #expect(harness.viewModel.canRunTargetedScopeSearch == false)

        harness.viewModel.selectedScope = .playlists
        #expect(harness.viewModel.displayedTracks.isEmpty)
        #expect(harness.viewModel.displayedArtists.isEmpty)
        #expect(harness.viewModel.displayedPlaylists.isEmpty)
        #expect(harness.viewModel.hasDisplayedResults == false)
        #expect(harness.viewModel.canRunTargetedScopeSearch == true)

        #expect(await harness.catalog.searchCalls.count == 1)
    }

    // MARK: - 5. Targeted Scope Search on Empty Filtered Scope

    @Test func searchCurrentScopeTargetedFetchesScopedResultsWithoutDiscardingAllCache() async throws {
        let harness = try makeHarness()
        let track = makeTrack(id: "t1")
        let playlist = makePlaylist(id: "pl-targeted", title: "French Touch Classics")
        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [track], artists: [], playlists: [])),
            forQuery: "French Touch",
            scope: .all
        )
        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [], artists: [], playlists: [playlist], nextPageToken: "pl-p2")),
            forQuery: "French Touch",
            scope: .playlists
        )

        harness.viewModel.queryText = "French Touch"
        harness.viewModel.submitSearch()
        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)

        harness.viewModel.selectedScope = .playlists
        #expect(harness.viewModel.canRunTargetedScopeSearch == true)

        harness.viewModel.searchCurrentScopeTargeted()
        #expect(await waitUntil { harness.viewModel.phase == .loaded && !harness.viewModel.displayedPlaylists.isEmpty } == true)

        let calls = await harness.catalog.searchCalls
        #expect(calls == [
            SearchCall(query: "French Touch", scope: .all, pageToken: nil),
            SearchCall(query: "French Touch", scope: .playlists, pageToken: nil)
        ])
        #expect(harness.viewModel.displayedPlaylists == [playlist])
        #expect(harness.viewModel.canRunTargetedScopeSearch == false)
        #expect(harness.viewModel.canLoadMore == true)

        // Switching back to `.all` restores cached `.all` results with 0 extra API calls.
        harness.viewModel.selectedScope = .all
        #expect(harness.viewModel.displayedTracks == [track])
        #expect(await harness.catalog.searchCalls.count == 2)
    }

    // MARK: - 6. Pagination (`loadMore`) Deduplication & Termination

    @Test func loadMoreAppendsDeduplicatedResultsPreservingOrderAndStopsWhenNextPageTokenIsNil() async throws {
        let harness = try makeHarness()
        let t1 = makeTrack(id: "t1")
        let t2 = makeTrack(id: "t2")
        let t3 = makeTrack(id: "t3")
        let a1 = makeArtist(id: "a1")
        let a2 = makeArtist(id: "a2")
        let p1 = makePlaylist(id: "p1")
        let p2 = makePlaylist(id: "p2")

        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(
                tracks: [t1, t2],
                artists: [a1],
                playlists: [p1],
                nextPageToken: "token-page-2"
            )),
            forQuery: "Synthwave",
            scope: .all,
            pageToken: nil
        )
        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(
                tracks: [t2, t3, t3],
                artists: [a1, a2],
                playlists: [p1, p2],
                nextPageToken: nil
            )),
            forQuery: "Synthwave",
            scope: .all,
            pageToken: "token-page-2"
        )

        harness.viewModel.queryText = "Synthwave"
        harness.viewModel.submitSearch()
        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)
        #expect(harness.viewModel.canLoadMore == true)

        harness.viewModel.loadMore()
        #expect(await waitUntil { !harness.viewModel.isLoadingMore && harness.viewModel.displayedTracks.count == 3 } == true)

        #expect(harness.viewModel.displayedTracks.map(\.id) == ["t1", "t2", "t3"])
        #expect(harness.viewModel.displayedArtists.map(\.id) == ["a1", "a2"])
        #expect(harness.viewModel.displayedPlaylists.map(\.id) == ["p1", "p2"])
        #expect(harness.viewModel.canLoadMore == false)
        #expect(harness.viewModel.paginationErrorKey == nil)

        // Calling `loadMore()` after `nextPageToken` becomes nil does nothing.
        harness.viewModel.loadMore()
        #expect(await harness.catalog.searchCalls.count == 2)
    }

    // MARK: - 7. Error Handling, Retry & Pagination Error Resilience

    @Test func networkErrorsMapCleanlyAndPaginationErrorPreservesLoadedResults() async throws {
        let harness = try makeHarness()

        // Quota exceeded
        await harness.catalog.setResponse(.failure(.quotaExceeded), forQuery: "Quota Test", scope: .all)
        harness.viewModel.queryText = "Quota Test"
        harness.viewModel.submitSearch()
        let quotaFailed = await waitUntil {
            harness.viewModel.phase == .failed(
                ErrorPresentation(
                    titleKey: "error.quota.title",
                    messageKey: "error.quota.message",
                    isRetryable: false
                )
            )
        }
        #expect(quotaFailed == true)

        // Offline -> retry succeeds
        await harness.catalog.setResponse(.failure(.offline), forQuery: "Retry Test", scope: .all)
        harness.viewModel.queryText = "Retry Test"
        harness.viewModel.submitSearch()
        let offlineFailed = await waitUntil {
            harness.viewModel.phase == .failed(
                ErrorPresentation(
                    titleKey: "error.offline.title",
                    messageKey: "error.offline.message",
                    isRetryable: true
                )
            )
        }
        #expect(offlineFailed == true)

        let page1 = YouTubeSearchPage(
            tracks: [makeTrack(id: "ok-1")],
            nextPageToken: "page-2-token"
        )
        await harness.catalog.setResponse(.success(page1), forQuery: "Retry Test", scope: .all)
        harness.viewModel.retry()
        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)
        #expect(harness.viewModel.displayedTracks.map(\.id) == ["ok-1"])

        // Pagination failure preserves already-loaded tracks and surfaces `paginationErrorKey`
        await harness.catalog.setResponse(
            .failure(.timeout),
            forQuery: "Retry Test",
            scope: .all,
            pageToken: "page-2-token"
        )
        harness.viewModel.loadMore()
        #expect(await waitUntil { !harness.viewModel.isLoadingMore && harness.viewModel.paginationErrorKey != nil } == true)
        #expect(harness.viewModel.phase == .loaded)
        #expect(harness.viewModel.displayedTracks.map(\.id) == ["ok-1"])
        #expect(harness.viewModel.paginationErrorKey == "error.timeout.message")
        #expect(harness.viewModel.canLoadMore == true)

        harness.viewModel.dismissPaginationError()
        #expect(harness.viewModel.paginationErrorKey == nil)

        // Rate limited & missing API key
        await harness.catalog.setResponse(.failure(.rateLimited(retryAfterSeconds: 30)), forQuery: "Rate Test", scope: .all)
        harness.viewModel.queryText = "Rate Test"
        harness.viewModel.submitSearch()
        #expect(await waitUntil {
            harness.viewModel.phase == .failed(
                ErrorPresentation(
                    titleKey: "error.rate_limited.title",
                    messageKey: "error.rate_limited.message",
                    isRetryable: true
                )
            )
        } == true)

        await harness.catalog.setResponse(.failure(.security(.missingAPIKey)), forQuery: "Key Test", scope: .all)
        harness.viewModel.queryText = "Key Test"
        harness.viewModel.submitSearch()
        #expect(await waitUntil {
            harness.viewModel.phase == .failed(
                ErrorPresentation(
                    titleKey: "state.api_key_missing.title",
                    messageKey: "state.api_key_missing.message",
                    isRetryable: false
                )
            )
        } == true)
    }

    // MARK: - 8. Concurrent Submission Cancellation & Stale Response Protection

    @Test func rapidSequentialSubmissionsCancelFirstSearchAndIgnoreStaleResponse() async throws {
        let harness = try makeHarness()
        let staleTrack = makeTrack(id: "stale-1", title: "Stale")
        let freshTrack = makeTrack(id: "fresh-1", title: "Fresh")

        await harness.catalog.gate(query: "First Query")
        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [staleTrack])),
            forQuery: "First Query",
            scope: .all
        )
        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [freshTrack])),
            forQuery: "Second Query",
            scope: .all
        )

        harness.viewModel.queryText = "First Query"
        harness.viewModel.submitSearch()
        await harness.catalog.waitUntilStarted(query: "First Query")
        #expect(harness.viewModel.phase == .loading)

        harness.viewModel.queryText = "Second Query"
        harness.viewModel.submitSearch()
        #expect(await waitUntil {
            harness.viewModel.phase == .loaded && harness.viewModel.displayedTracks.map(\.id) == ["fresh-1"]
        } == true)

        // Release the stale in-flight request and ensure it cannot overwrite the newer search results.
        await harness.catalog.releaseGate(query: "First Query")
        try? await Task.sleep(for: .milliseconds(30))

        #expect(harness.viewModel.submittedQuery == "Second Query")
        #expect(harness.viewModel.phase == .loaded)
        #expect(harness.viewModel.displayedTracks.map(\.id) == ["fresh-1"])

        // Also ensure a stale failure never overwrites a newer succeeded search.
        await harness.catalog.gate(query: "Stale Error")
        await harness.catalog.setResponse(.failure(.offline), forQuery: "Stale Error", scope: .all)
        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [freshTrack])),
            forQuery: "Third Query",
            scope: .all
        )

        harness.viewModel.queryText = "Stale Error"
        harness.viewModel.submitSearch()
        await harness.catalog.waitUntilStarted(query: "Stale Error")

        harness.viewModel.queryText = "Third Query"
        harness.viewModel.submitSearch()
        #expect(await waitUntil { harness.viewModel.phase == .loaded && harness.viewModel.submittedQuery == "Third Query" } == true)

        await harness.catalog.releaseGate(query: "Stale Error")
        try? await Task.sleep(for: .milliseconds(30))

        #expect(harness.viewModel.phase == .loaded)
        #expect(harness.viewModel.displayedTracks.map(\.id) == ["fresh-1"])
    }

    // MARK: - 9. Search History Mutations Persist in SwiftData

    @Test func selectSuggestionRemoveItemAndClearSearchHistoryPersistInSwiftData() async throws {
        let harness = try makeHarness()
        try harness.repository.recordSearch(query: "Daft Punk")
        harness.clock.advance(by: 10)
        try harness.repository.recordSearch(query: "Justice")
        harness.clock.advance(by: 10)
        try harness.repository.recordSearch(query: "Kavinsky")

        harness.viewModel.loadSearchHistory()
        #expect(harness.viewModel.recentSearches.map(\.displayQuery) == ["Kavinsky", "Justice", "Daft Punk"])

        let justiceItem = try #require(
            harness.viewModel.recentSearches.first { $0.normalizedQuery == "justice" }
        )
        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [makeTrack(id: "j1")])),
            forQuery: "Justice",
            scope: .all
        )
        harness.clock.advance(by: 10)
        harness.viewModel.selectSuggestion(justiceItem)
        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)
        #expect(harness.viewModel.submittedQuery == "Justice")
        #expect(harness.viewModel.recentSearches.first?.displayQuery == "Justice")

        let daftItem = try #require(
            harness.viewModel.recentSearches.first { $0.normalizedQuery == "daft punk" }
        )
        harness.viewModel.removeSearchHistoryItem(daftItem)
        #expect(harness.viewModel.recentSearches.map(\.normalizedQuery) == ["justice", "kavinsky"])
        #expect(try harness.repository.fetchSearchHistory().map(\.normalizedQuery) == ["justice", "kavinsky"])

        harness.viewModel.clearSearchHistory()
        #expect(harness.viewModel.recentSearches.isEmpty)
        #expect(harness.viewModel.filteredSuggestions.isEmpty)
        #expect(try harness.repository.fetchSearchHistory().isEmpty)

        harness.viewModel.tearDown()
    }

    // MARK: - 10. Exhaustive `NetworkErrorMessageResolver` Coverage

    @Test func networkErrorMessageResolverCoversAllNetworkErrorVariants() {
        #expect(
            NetworkErrorMessageResolver.resolve(.offline)
                == ErrorPresentation(titleKey: "error.offline.title", messageKey: "error.offline.message", isRetryable: true)
        )
        #expect(
            NetworkErrorMessageResolver.resolve(.timeout)
                == ErrorPresentation(titleKey: "error.timeout.title", messageKey: "error.timeout.message", isRetryable: true)
        )
        #expect(
            NetworkErrorMessageResolver.resolve(.quotaExceeded)
                == ErrorPresentation(titleKey: "error.quota.title", messageKey: "error.quota.message", isRetryable: false)
        )
        #expect(
            NetworkErrorMessageResolver.resolve(.rateLimited(retryAfterSeconds: nil))
                == ErrorPresentation(titleKey: "error.rate_limited.title", messageKey: "error.rate_limited.message", isRetryable: true)
        )
        #expect(
            NetworkErrorMessageResolver.resolve(.rateLimited(retryAfterSeconds: 45))
                == ErrorPresentation(titleKey: "error.rate_limited.title", messageKey: "error.rate_limited.message", isRetryable: true)
        )
        #expect(
            NetworkErrorMessageResolver.resolve(.security(.missingAPIKey))
                == ErrorPresentation(titleKey: "state.api_key_missing.title", messageKey: "state.api_key_missing.message", isRetryable: false)
        )
        #expect(
            NetworkErrorMessageResolver.resolve(.security(.missingBundleIdentifier))
                == ErrorPresentation(titleKey: "state.api_key_missing.title", messageKey: "state.api_key_missing.message", isRetryable: false)
        )
        #expect(
            NetworkErrorMessageResolver.resolve(.security(.emptyInput))
                == ErrorPresentation(titleKey: "search.error.too_short.title", messageKey: "search.error.too_short.message", isRetryable: false)
        )
        #expect(
            NetworkErrorMessageResolver.resolve(.security(.inputTooShort(minimum: 2)))
                == ErrorPresentation(titleKey: "search.error.too_short.title", messageKey: "search.error.too_short.message", isRetryable: false)
        )

        let generic = ErrorPresentation(
            titleKey: "error.generic.title",
            messageKey: "error.generic.message",
            isRetryable: true
        )
        let genericErrors: [NetworkError] = [
            .cancelled,
            .security(.invalidURL),
            .security(.insecureScheme("http")),
            .security(.credentialsNotAllowed),
            .security(.disallowedHost("example.com")),
            .security(.disallowedPort(8080)),
            .httpStatus(code: 500, message: "Internal Server Error"),
            .invalidResponse,
            .decodingFailed
        ]
        for error in genericErrors {
            #expect(NetworkErrorMessageResolver.resolve(error) == generic)
        }
    }

    // MARK: - 11. Narrower Initial Scope -> Targeted Search on `.artists` and `.all`

    @Test func submittingInTracksAllowsTargetedSearchOnArtistsAndAll() async throws {
        let harness = try makeHarness()
        let tracksOnlyTrack = makeTrack(id: "t-narrow", title: "Harder Better")
        let allTrack = makeTrack(id: "t-all", title: "One More Time")
        let allArtist = makeArtist(id: "a-all", name: "Daft Punk")

        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [tracksOnlyTrack])),
            forQuery: "Daft Punk",
            scope: .tracks
        )
        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [allTrack], artists: [allArtist])),
            forQuery: "Daft Punk",
            scope: .all
        )

        harness.viewModel.selectedScope = .tracks
        harness.viewModel.queryText = "Daft Punk"
        harness.viewModel.submitSearch()
        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)
        #expect(harness.viewModel.displayedTracks == [tracksOnlyTrack])
        #expect(harness.viewModel.canRunTargetedScopeSearch == false)

        // Switching to `.artists` or `.all` has no cached results and allows on-demand targeted search (0 extra API calls).
        harness.viewModel.selectedScope = .artists
        #expect(harness.viewModel.hasDisplayedResults == false)
        #expect(harness.viewModel.canRunTargetedScopeSearch == true)

        harness.viewModel.selectedScope = .all
        #expect(harness.viewModel.hasDisplayedResults == false)
        #expect(harness.viewModel.canRunTargetedScopeSearch == true)
        #expect(await harness.catalog.searchCalls.count == 1)

        harness.viewModel.searchCurrentScopeTargeted()
        #expect(await waitUntil { harness.viewModel.phase == .loaded && !harness.viewModel.displayedArtists.isEmpty } == true)

        let calls = await harness.catalog.searchCalls
        #expect(calls == [
            SearchCall(query: "Daft Punk", scope: .tracks, pageToken: nil),
            SearchCall(query: "Daft Punk", scope: .all, pageToken: nil)
        ])
        #expect(harness.viewModel.displayedTracks == [allTrack])
        #expect(harness.viewModel.displayedArtists == [allArtist])
        #expect(harness.viewModel.topResult == .artist(allArtist))
        #expect(harness.viewModel.canRunTargetedScopeSearch == false)
    }

    // MARK: - 12. Recovery When Switching Back to Cached Scope After Failed Targeted Search

    @Test func failedTargetedSearchRestoresLoadedWhenSwitchingBackToCachedAllScope() async throws {
        let harness = try makeHarness()
        let track = makeTrack(id: "all-track-1", title: "Nightcall")
        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [track], artists: [], playlists: [])),
            forQuery: "Kavinsky",
            scope: .all
        )
        await harness.catalog.setResponse(
            .failure(.offline),
            forQuery: "Kavinsky",
            scope: .playlists
        )

        harness.viewModel.queryText = "Kavinsky"
        harness.viewModel.submitSearch()
        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)

        harness.viewModel.selectedScope = .playlists
        #expect(harness.viewModel.canRunTargetedScopeSearch == true)
        harness.viewModel.searchCurrentScopeTargeted()

        let failedOnPlaylists = await waitUntil {
            harness.viewModel.phase == .failed(
                ErrorPresentation(
                    titleKey: "error.offline.title",
                    messageKey: "error.offline.message",
                    isRetryable: true
                )
            )
        }
        #expect(failedOnPlaylists == true)
        #expect(await harness.catalog.searchCalls.count == 2)

        // Switching back to `.all` restores `.loaded` with cached `.all` results and 0 extra API calls.
        harness.viewModel.selectedScope = .all
        #expect(harness.viewModel.phase == .loaded)
        #expect(harness.viewModel.displayedTracks == [track])
        #expect(await harness.catalog.searchCalls.count == 2)

        // Switching back while a targeted `.playlists` search fails in flight also restores `.loaded` instead of `.failed`.
        await harness.catalog.gate(query: "Kavinsky")
        harness.viewModel.selectedScope = .playlists
        harness.viewModel.searchCurrentScopeTargeted()
        await harness.catalog.waitUntilStarted(query: "Kavinsky")
        #expect(harness.viewModel.phase == .loading)

        harness.viewModel.selectedScope = .all
        await harness.catalog.releaseGate(query: "Kavinsky")
        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)
        #expect(harness.viewModel.displayedTracks == [track])
    }

    // MARK: - 13. In-Flight `loadMore()` on `.all` While Switching Scope to `.tracks`

    @Test func loadMoreInFlightOnAllWhileSwitchingToTracksMergesIntoAllAndUpdatesDisplayedTracks() async throws {
        let harness = try makeHarness()
        let t1 = makeTrack(id: "sw-1", title: "Turbo Killer")
        let t2 = makeTrack(id: "sw-2", title: "Roller Mobster")

        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [t1], nextPageToken: "page-2")),
            forQuery: "Carpenter Brut",
            scope: .all,
            pageToken: nil
        )
        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [t1, t2], nextPageToken: nil)),
            forQuery: "Carpenter Brut",
            scope: .all,
            pageToken: "page-2"
        )

        harness.viewModel.queryText = "Carpenter Brut"
        harness.viewModel.submitSearch()
        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)
        #expect(harness.viewModel.displayedTracks.map(\.id) == ["sw-1"])

        await harness.catalog.gate(query: "Carpenter Brut")
        harness.viewModel.loadMore()
        await harness.catalog.waitUntilStarted(query: "Carpenter Brut")
        #expect(harness.viewModel.isLoadingMore == true)

        harness.viewModel.selectedScope = .tracks
        await harness.catalog.releaseGate(query: "Carpenter Brut")
        #expect(await waitUntil { !harness.viewModel.isLoadingMore } == true)

        #expect(harness.viewModel.phase == .loaded)
        #expect(harness.viewModel.isLoadingMore == false)
        #expect(harness.viewModel.displayedTracks.map(\.id) == ["sw-1", "sw-2"])

        harness.viewModel.selectedScope = .all
        #expect(harness.viewModel.displayedTracks.map(\.id) == ["sw-1", "sw-2"])
        #expect(harness.viewModel.canLoadMore == false)
    }

    // MARK: - 14. `NetworkError.cancelled` on Uncancelled Task Exits `.loading` Cleanly

    @Test func cancelledNetworkErrorOnUncancelledTaskExitsLoadingCleanly() async throws {
        let harness = try makeHarness()

        // Without cached results, `.cancelled` transitions out of `.loading` back to `.idle`.
        await harness.catalog.setResponse(
            .failure(.cancelled),
            forQuery: "Cancelled Query",
            scope: .all
        )
        harness.viewModel.queryText = "Cancelled Query"
        harness.viewModel.submitSearch()
        #expect(harness.viewModel.phase == .loading)
        #expect(await waitUntil { harness.viewModel.phase == .idle } == true)

        // With cached results already present, `.cancelled` on retry restores `.loaded` with existing results.
        let cachedTrack = makeTrack(id: "cached-1", title: "Veridis Quo")
        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [cachedTrack])),
            forQuery: "Cached Query",
            scope: .all
        )
        harness.viewModel.queryText = "Cached Query"
        harness.viewModel.submitSearch()
        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)
        #expect(harness.viewModel.displayedTracks == [cachedTrack])

        await harness.catalog.setResponse(
            .failure(.cancelled),
            forQuery: "Cached Query",
            scope: .all
        )
        harness.viewModel.retry()
        #expect(harness.viewModel.phase == .loading)
        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)
        #expect(harness.viewModel.displayedTracks == [cachedTrack])
        #expect(await harness.catalog.searchCalls.count == 3)
    }

    // MARK: - 15. Audius Background Audio Provider: Search, Caching, Switching & Retry

    @Test func audiusSearchUsesZeroYouTubeCallsCachesPerQuerySwitchesProvidersAndRetriesErrors() async throws {
        // Provider enum invariants
        #expect(MusicSearchProvider.allCases == [.youTube, .audius])
        #expect(MusicSearchProvider.youTube.id == "youTube")
        #expect(MusicSearchProvider.audius.id == "audius")
        #expect(MusicSearchProvider.youTube.localizedTitleKey == "search.provider.youtube")
        #expect(MusicSearchProvider.audius.localizedTitleKey == "search.provider.audius")

        // Without audiusService, supportsAudiusSearch is false.
        let defaultHarness = try makeHarness()
        #expect(defaultHarness.viewModel.supportsAudiusSearch == false)

        // With audiusService injected:
        let audius = MockAudiusCatalogService()
        let harness = try makeHarness(audiusService: audius)
        #expect(harness.viewModel.supportsAudiusSearch == true)
        #expect(harness.viewModel.selectedProvider == .youTube)

        let audiusTrack1 = try makeAudiusTrack(id: "a1", title: "Sunset Synth")
        let audiusTrack2 = try makeAudiusTrack(id: "a2", title: "Night Cruise")
        let ytTrack = makeTrack(id: "yt-1", title: "YouTube Synth")
        let ytArtist = makeArtist(id: "yt-a1", name: "Synth Artist")

        await audius.setResponse(.success([audiusTrack1, audiusTrack2]), forQuery: "Synthwave")
        await harness.catalog.setResponse(
            .success(YouTubeSearchPage(tracks: [ytTrack], artists: [ytArtist], nextPageToken: "next-yt")),
            forQuery: "Synthwave",
            scope: .all
        )

        // Search on Audius -> 0 YouTube calls!
        harness.viewModel.selectedProvider = .audius
        harness.viewModel.queryText = "Synthwave"
        harness.viewModel.submitSearch()

        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)
        #expect(await harness.catalog.searchCalls.isEmpty)
        #expect(await audius.searchCalls == ["Synthwave"])
        #expect(harness.viewModel.displayedTracks == [audiusTrack1, audiusTrack2])
        #expect(harness.viewModel.displayedArtists.isEmpty)
        #expect(harness.viewModel.displayedPlaylists.isEmpty)
        #expect(harness.viewModel.topResult == .track(audiusTrack1))
        #expect(harness.viewModel.canLoadMore == false)
        #expect(harness.viewModel.canRunTargetedScopeSearch == false)

        // Re-submitting same query (different case) uses audiusTracksByQuery cache -> 0 extra Audius calls.
        harness.viewModel.queryText = "synthwave"
        harness.viewModel.submitSearch()
        #expect(harness.viewModel.phase == .loaded)
        #expect(await audius.searchCalls == ["Synthwave"])
        #expect(await harness.catalog.searchCalls.isEmpty)

        // Switching to `.youTube` fetches YouTube once for the same submitted query.
        harness.viewModel.selectedProvider = .youTube
        #expect(await waitUntil {
            harness.viewModel.phase == .loaded && harness.viewModel.displayedTracks == [ytTrack]
        } == true)
        #expect(await harness.catalog.searchCalls.count == 1)
        #expect(harness.viewModel.displayedArtists == [ytArtist])
        #expect(harness.viewModel.topResult == .artist(ytArtist))
        #expect(harness.viewModel.canLoadMore == true)

        // Switching back to `.audius` restores cached Audius tracks with 0 extra network calls!
        harness.viewModel.selectedProvider = .audius
        #expect(harness.viewModel.phase == .loaded)
        #expect(harness.viewModel.displayedTracks == [audiusTrack1, audiusTrack2])
        #expect(await audius.searchCalls == ["Synthwave"])
        #expect(await harness.catalog.searchCalls.count == 1)

        // Switching back to `.youTube` restores cached YouTube page with 0 extra network calls!
        harness.viewModel.selectedProvider = .youTube
        #expect(harness.viewModel.phase == .loaded)
        #expect(harness.viewModel.displayedTracks == [ytTrack])
        #expect(await harness.catalog.searchCalls.count == 1)

        // Audius error & retry recovery
        harness.viewModel.selectedProvider = .audius
        await audius.setResponse(.failure(.offline), forQuery: "LoFi")
        harness.viewModel.queryText = "LoFi"
        harness.viewModel.submitSearch()
        #expect(await waitUntil {
            harness.viewModel.phase == .failed(
                ErrorPresentation(
                    titleKey: "error.offline.title",
                    messageKey: "error.offline.message",
                    isRetryable: true
                )
            )
        } == true)

        let lofiTrack = try makeAudiusTrack(id: "lofi1", title: "Rainy Study")
        await audius.setResponse(.success([lofiTrack]), forQuery: "LoFi")
        harness.viewModel.retry()
        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)
        #expect(harness.viewModel.displayedTracks == [lofiTrack])
        #expect(await audius.searchCalls == ["Synthwave", "LoFi", "LoFi"])

        // Clearing queryText resets both YouTube and Audius caches cleanly.
        harness.viewModel.queryText = ""
        harness.viewModel.onQueryTextChanged()
        #expect(harness.viewModel.phase == .idle)
        #expect(harness.viewModel.submittedQuery == nil)
        #expect(harness.viewModel.displayedTracks.isEmpty)

        // Submitting "Synthwave" again on Audius now performs a fresh fetch because cache was cleared.
        harness.viewModel.queryText = "Synthwave"
        harness.viewModel.submitSearch()
        #expect(await waitUntil { harness.viewModel.phase == .loaded } == true)
        #expect(await audius.searchCalls == ["Synthwave", "LoFi", "LoFi", "Synthwave"])

        harness.viewModel.tearDown()
    }
}
