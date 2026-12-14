import Foundation
import Testing
@testable import MusiVibe

@Suite("DiscoverViewModelTests")
@MainActor
struct DiscoverViewModelTests {
    private actor DiscoverMockCatalogService: MusicCatalogService {
        private(set) var trendingCalls: [String] = []
        private(set) var moodCalls: [MoodCategory] = []
        private(set) var searchCalls: Int = 0
        private(set) var artistDetailCalls: Int = 0
        private(set) var playlistTracksCalls: Int = 0
        private(set) var lastTrendingCallSawCancellation: Bool = false

        private var trendingResponse: Result<[Track], NetworkError> = .success([])
        private var moodResponses: [String: Result<[Track], NetworkError>] = [:]

        private var gateTrending: Bool = false
        private var enteredTrendingGate: Bool = false
        private var trendingStartWaiter: CheckedContinuation<Void, Never>?
        private var trendingGateContinuation: CheckedContinuation<Void, Never>?

        private var gatedMoodIDs: Set<String> = []
        private var enteredMoodGates: Set<String> = []
        private var moodStartWaiters: [String: CheckedContinuation<Void, Never>] = [:]
        private var moodGateContinuations: [String: CheckedContinuation<Void, Never>] = [:]

        func setTrendingResponse(_ response: Result<[Track], NetworkError>) {
            trendingResponse = response
        }

        func setMoodResponse(
            _ response: Result<[Track], NetworkError>,
            for moodID: String
        ) {
            moodResponses[moodID] = response
        }

        func gateNextTrendingCall() {
            enteredTrendingGate = false
            gateTrending = true
        }

        func waitUntilTrendingGateEntered() async {
            if enteredTrendingGate {
                enteredTrendingGate = false
                return
            }
            await withCheckedContinuation { continuation in
                trendingStartWaiter = continuation
            }
            enteredTrendingGate = false
        }

        func releaseTrendingGate() {
            gateTrending = false
            enteredTrendingGate = false
            if let continuation = trendingGateContinuation {
                trendingGateContinuation = nil
                continuation.resume()
            }
        }

        func gateNextMoodCall(moodID: String) {
            enteredMoodGates.remove(moodID)
            gatedMoodIDs.insert(moodID)
        }

        func waitUntilMoodGateEntered(moodID: String) async {
            if enteredMoodGates.remove(moodID) != nil {
                return
            }
            await withCheckedContinuation { continuation in
                moodStartWaiters[moodID] = continuation
            }
            enteredMoodGates.remove(moodID)
        }

        func releaseMoodGate(moodID: String) {
            gatedMoodIDs.remove(moodID)
            enteredMoodGates.remove(moodID)
            if let continuation = moodGateContinuations.removeValue(forKey: moodID) {
                continuation.resume()
            }
        }

        func fetchTrendingTracks(regionCode: String) async throws(NetworkError) -> [Track] {
            trendingCalls.append(regionCode)
            let response = trendingResponse

            if gateTrending {
                gateTrending = false
                if let waiter = trendingStartWaiter {
                    trendingStartWaiter = nil
                    waiter.resume()
                } else {
                    enteredTrendingGate = true
                }
                await withCheckedContinuation { continuation in
                    trendingGateContinuation = continuation
                }
            }

            lastTrendingCallSawCancellation = Task.isCancelled

            switch response {
            case .success(let tracks):
                return tracks
            case .failure(let error):
                throw error
            }
        }

        func fetchMoodTracks(mood: MoodCategory) async throws(NetworkError) -> [Track] {
            moodCalls.append(mood)
            let response = moodResponses[mood.id] ?? .success([])

            if gatedMoodIDs.remove(mood.id) != nil {
                if let waiter = moodStartWaiters.removeValue(forKey: mood.id) {
                    waiter.resume()
                } else {
                    enteredMoodGates.insert(mood.id)
                }
                await withCheckedContinuation { continuation in
                    moodGateContinuations[mood.id] = continuation
                }
            }

            switch response {
            case .success(let tracks):
                return tracks
            case .failure(let error):
                throw error
            }
        }

        func search(
            query: String,
            scope: SearchScope,
            pageToken: String?
        ) async throws(NetworkError) -> YouTubeSearchPage {
            searchCalls += 1
            return YouTubeSearchPage()
        }

        func fetchArtistDetail(channelID: String) async throws(NetworkError) -> ArtistDetail {
            artistDetailCalls += 1
            return ArtistDetail(artist: Artist(id: channelID, name: "Stub Artist"))
        }

        func fetchPlaylistTracks(playlistID: String) async throws(NetworkError) -> [Track] {
            playlistTracksCalls += 1
            return []
        }
    }

    private actor DiscoverMockAudiusService: AudiusCatalogService {
        private(set) var trendingCallCount: Int = 0
        private(set) var lastCallSawCancellation: Bool = false
        private var trendingResponse: Result<[Track], NetworkError> = .success([])

        private var gateTrending: Bool = false
        private var enteredTrendingGate: Bool = false
        private var trendingStartWaiter: CheckedContinuation<Void, Never>?
        private var trendingGateContinuation: CheckedContinuation<Void, Never>?

        func setTrendingResponse(_ response: Result<[Track], NetworkError>) {
            trendingResponse = response
        }

        func gateNextTrendingCall() {
            enteredTrendingGate = false
            gateTrending = true
        }

        func waitUntilTrendingGateEntered() async {
            if enteredTrendingGate {
                enteredTrendingGate = false
                return
            }
            await withCheckedContinuation { continuation in
                trendingStartWaiter = continuation
            }
            enteredTrendingGate = false
        }

        func releaseTrendingGate() {
            gateTrending = false
            enteredTrendingGate = false
            if let continuation = trendingGateContinuation {
                trendingGateContinuation = nil
                continuation.resume()
            }
        }

        func fetchTrendingTracks(genre: String?) async throws(NetworkError) -> [Track] {
            trendingCallCount += 1
            let response = trendingResponse

            if gateTrending {
                gateTrending = false
                if let waiter = trendingStartWaiter {
                    trendingStartWaiter = nil
                    waiter.resume()
                } else {
                    enteredTrendingGate = true
                }
                await withCheckedContinuation { continuation in
                    trendingGateContinuation = continuation
                }
            }

            lastCallSawCancellation = Task.isCancelled

            switch response {
            case .success(let tracks):
                return tracks
            case .failure(let error):
                throw error
            }
        }

        func searchTracks(query: String) async throws(NetworkError) -> [Track] {
            []
        }
    }

    private func makeAudiusTrack(id: String, title: String? = nil) throws -> Track {
        let streamURL = try #require(URL(string: "https://api.audius.co/v1/tracks/\(id)/stream"))
        return Track(
            id: "audius:\(id)",
            title: title ?? "Audius Track \(id)",
            artistName: "Audius Artist",
            durationSeconds: 210,
            source: .directAudio(url: streamURL)
        )
    }

    private func makeTrack(id: String, title: String? = nil) -> Track {
        Track(
            id: id,
            title: title ?? "Track \(id)",
            artistName: "MusiVibe Artist",
            artistChannelID: "UC-artist",
            durationSeconds: 195,
            source: .youTube(videoID: id)
        )
    }

    private func makeTracks(count: Int, prefix: String = "trk") -> [Track] {
        guard count > 0 else {
            return []
        }
        return (1...count).map { index in
            makeTrack(id: "\(prefix)-\(index)", title: "Song \(index)")
        }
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

    // MARK: - 1. DiscoverViewModel: Region Normalization & Default Moods

    @Test func regionCodeNormalizationAndDefaultMoods() {
        let catalog = DiscoverMockCatalogService()

        let explicitUS = DiscoverViewModel(catalogService: catalog, regionCode: " us ")
        #expect(explicitUS.regionCode == "US")
        #expect(explicitUS.moods == MoodCategory.defaults)
        #expect(explicitUS.phase == .idle)
        #expect(explicitUS.isRefreshing == false)
        #expect(explicitUS.refreshErrorKey == nil)
        #expect(explicitUS.hasTrendingContent == false)

        let invalidRegion = DiscoverViewModel(catalogService: catalog, regionCode: "invalid-123")
        #expect(invalidRegion.regionCode == "FR")

        let emptyRegion = DiscoverViewModel(catalogService: catalog, regionCode: "   ")
        #expect(emptyRegion.regionCode == "FR")

        let defaultRegion = DiscoverViewModel(catalogService: catalog)
        let expectedDefault = YouTubeEndpoint.normalizeRegionCode(
            Locale.current.region?.identifier ?? "FR"
        )
        #expect(defaultRegion.regionCode == expectedDefault)
        #expect(defaultRegion.moods == MoodCategory.defaults)
    }

    // MARK: - 2. DiscoverViewModel: loadIfNeeded(), Featured Split & Quota Discipline

    @Test func loadIfNeededFetchesTrendingOnceSplitsFeaturedAndRespectsQuotaDiscipline() async {
        let catalog = DiscoverMockCatalogService()
        let tracks = makeTracks(count: 10, prefix: "trend")
        await catalog.setTrendingResponse(.success(tracks))

        let viewModel = DiscoverViewModel(catalogService: catalog, regionCode: "us")
        #expect(viewModel.phase == .idle)
        #expect(viewModel.featuredTracks.isEmpty)
        #expect(viewModel.remainingTrendingTracks.isEmpty)
        #expect(viewModel.hasTrendingContent == false)

        viewModel.loadIfNeeded()
        #expect(await waitUntil { viewModel.phase == .loaded } == true)

        #expect(viewModel.trendingTracks == tracks)
        #expect(viewModel.featuredTracks.count == DiscoverViewModel.maxFeaturedCount)
        #expect(viewModel.featuredTracks.map(\.id) == (1...6).map { "trend-\($0)" })
        #expect(viewModel.remainingTrendingTracks.map(\.id) == (7...10).map { "trend-\($0)" })
        #expect(viewModel.hasTrendingContent == true)
        #expect(await catalog.trendingCalls == ["US"])
        #expect(await catalog.moodCalls.isEmpty)
        #expect(await catalog.searchCalls == 0)
        #expect(await catalog.artistDetailCalls == 0)
        #expect(await catalog.playlistTracksCalls == 0)

        // Duplicate `loadIfNeeded()` once loaded must not trigger another network call.
        viewModel.loadIfNeeded()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(await catalog.trendingCalls == ["US"])
        #expect(await catalog.moodCalls.isEmpty)
        #expect(await catalog.searchCalls == 0)

        // Six or fewer tracks populate `featuredTracks` and leave `remainingTrendingTracks` empty.
        let smallCatalog = DiscoverMockCatalogService()
        let sixTracks = makeTracks(count: 6, prefix: "small")
        await smallCatalog.setTrendingResponse(.success(sixTracks))
        let smallVM = DiscoverViewModel(catalogService: smallCatalog, regionCode: "FR")
        smallVM.loadIfNeeded()
        #expect(await waitUntil { smallVM.phase == .loaded } == true)
        #expect(smallVM.featuredTracks == sixTracks)
        #expect(smallVM.remainingTrendingTracks.isEmpty)
        #expect(smallVM.hasTrendingContent == true)

        viewModel.tearDown()
        smallVM.tearDown()
    }

    // MARK: - 3. DiscoverViewModel: reload() Errors, `.cancelled` & Recovery

    @Test func reloadHandlesOfflineQuotaCancelledAndRecoversOnRetry() async {
        let catalog = DiscoverMockCatalogService()
        let viewModel = DiscoverViewModel(catalogService: catalog, regionCode: "FR")

        // `.offline` error -> retryable offline presentation.
        await catalog.setTrendingResponse(.failure(.offline))
        viewModel.reload()
        #expect(await waitUntil {
            viewModel.phase == .failed(
                ErrorPresentation(
                    titleKey: "error.offline.title",
                    messageKey: "error.offline.message",
                    isRetryable: true
                )
            )
        } == true)

        // `.quotaExceeded` error -> non-retryable quota presentation.
        await catalog.setTrendingResponse(.failure(.quotaExceeded))
        viewModel.reload()
        #expect(await waitUntil {
            viewModel.phase == .failed(
                ErrorPresentation(
                    titleKey: "error.quota.title",
                    messageKey: "error.quota.message",
                    isRetryable: false
                )
            )
        } == true)

        // `.cancelled` before first successful load transitions cleanly back to `.idle`.
        await catalog.setTrendingResponse(.failure(.cancelled))
        viewModel.reload()
        #expect(viewModel.phase == .loading)
        #expect(await waitUntil { viewModel.phase == .idle } == true)

        // Retry recovers and loads trending tracks.
        let loadedTracks = makeTracks(count: 4, prefix: "ok")
        await catalog.setTrendingResponse(.success(loadedTracks))
        viewModel.reload()
        #expect(await waitUntil { viewModel.phase == .loaded } == true)
        #expect(viewModel.trendingTracks == loadedTracks)
        #expect(viewModel.hasTrendingContent == true)

        // `.cancelled` after first successful load transitions cleanly back to `.loaded`, preserving tracks.
        await catalog.setTrendingResponse(.failure(.cancelled))
        viewModel.reload()
        #expect(viewModel.phase == .loading)
        #expect(await waitUntil { viewModel.phase == .loaded } == true)
        #expect(viewModel.trendingTracks == loadedTracks)
        #expect(await catalog.moodCalls.isEmpty)
        #expect(await catalog.searchCalls == 0)
    }

    // MARK: - 4. DiscoverViewModel: refresh() Success, Error Preservation, Dismiss & Cancellation

    @Test func refreshUpdatesContentPreservesTracksOnErrorAndHandlesInitialFailureAndCancellation() async {
        let catalog = DiscoverMockCatalogService()
        let viewModel = DiscoverViewModel(catalogService: catalog, regionCode: "FR")

        // Refresh failure before any loaded content transitions to `.failed` without setting `refreshErrorKey`.
        await catalog.setTrendingResponse(.failure(.offline))
        await viewModel.refresh()
        #expect(viewModel.isRefreshing == false)
        #expect(viewModel.refreshErrorKey == nil)
        #expect(viewModel.phase == .failed(
            ErrorPresentation(
                titleKey: "error.offline.title",
                messageKey: "error.offline.message",
                isRetryable: true
            )
        ))

        // Initial refresh succeeds and transitions cleanly to `.loaded`.
        let initialTracks = makeTracks(count: 7, prefix: "v1")
        await catalog.setTrendingResponse(.success(initialTracks))
        await viewModel.refresh()
        #expect(viewModel.isRefreshing == false)
        #expect(viewModel.phase == .loaded)
        #expect(viewModel.refreshErrorKey == nil)
        #expect(viewModel.trendingTracks == initialTracks)

        // Refresh while content is loaded keeps `phase == .loaded` and sets `isRefreshing == true` in-flight.
        let updatedTracks = makeTracks(count: 8, prefix: "v2")
        await catalog.setTrendingResponse(.success(updatedTracks))
        await catalog.gateNextTrendingCall()

        let inFlightRefresh = Task { await viewModel.refresh() }
        await catalog.waitUntilTrendingGateEntered()
        #expect(viewModel.phase == .loaded)
        #expect(viewModel.isRefreshing == true)
        #expect(viewModel.trendingTracks == initialTracks)

        await catalog.releaseTrendingGate()
        await inFlightRefresh.value
        #expect(viewModel.phase == .loaded)
        #expect(viewModel.isRefreshing == false)
        #expect(viewModel.refreshErrorKey == nil)
        #expect(viewModel.trendingTracks == updatedTracks)

        // Refresh failure when content is already loaded preserves tracks & `.loaded`, exposing `refreshErrorKey`.
        await catalog.setTrendingResponse(.failure(.timeout))
        await viewModel.refresh()
        #expect(viewModel.phase == .loaded)
        #expect(viewModel.isRefreshing == false)
        #expect(viewModel.trendingTracks == updatedTracks)
        #expect(viewModel.refreshErrorKey == "error.timeout.message")

        // `dismissRefreshError()` clears the banner key without affecting tracks.
        viewModel.dismissRefreshError()
        #expect(viewModel.refreshErrorKey == nil)
        #expect(viewModel.trendingTracks == updatedTracks)

        // Cancelling the `.refreshable` task propagates cancellation and never leaves `isRefreshing == true`.
        let cancelledTracks = makeTracks(count: 2, prefix: "stale-refresh")
        await catalog.setTrendingResponse(.success(cancelledTracks))
        await catalog.gateNextTrendingCall()

        let cancellableRefresh = Task { await viewModel.refresh() }
        await catalog.waitUntilTrendingGateEntered()
        #expect(viewModel.isRefreshing == true)

        cancellableRefresh.cancel()
        await catalog.releaseTrendingGate()
        await cancellableRefresh.value
        #expect(await catalog.lastTrendingCallSawCancellation == true)
        #expect(viewModel.isRefreshing == false)
        #expect(viewModel.phase == .loaded)
        #expect(viewModel.refreshErrorKey == nil)
        #expect(viewModel.trendingTracks == updatedTracks)

        // `.cancelled` error during refresh on empty VM exits `.loading` cleanly back to `.idle`.
        let freshCatalog = DiscoverMockCatalogService()
        await freshCatalog.setTrendingResponse(.failure(.cancelled))
        let freshVM = DiscoverViewModel(catalogService: freshCatalog, regionCode: "FR")
        await freshVM.refresh()
        #expect(freshVM.isRefreshing == false)
        #expect(freshVM.phase == .idle)
        #expect(freshVM.refreshErrorKey == nil)

        #expect(await catalog.moodCalls.isEmpty)
        #expect(await catalog.searchCalls == 0)
    }

    // MARK: - 5. DiscoverViewModel: Stale Reload Cancellation & tearDown()

    @Test func staleReloadCannotOverwriteNewerStateAndTearDownExitsLoadingCleanly() async {
        let catalog = DiscoverMockCatalogService()
        let viewModel = DiscoverViewModel(catalogService: catalog, regionCode: "FR")

        let staleTracks = makeTracks(count: 3, prefix: "stale")
        let freshTracks = makeTracks(count: 3, prefix: "fresh")

        await catalog.setTrendingResponse(.success(staleTracks))
        await catalog.gateNextTrendingCall()
        viewModel.reload()
        await catalog.waitUntilTrendingGateEntered()
        #expect(viewModel.phase == .loading)

        // Trigger a newer reload that finishes immediately while the first call is suspended.
        await catalog.setTrendingResponse(.success(freshTracks))
        viewModel.reload()
        #expect(await waitUntil {
            viewModel.phase == .loaded && viewModel.trendingTracks == freshTracks
        } == true)

        // Release the stale request and verify it does not overwrite the newer result.
        await catalog.releaseTrendingGate()
        try? await Task.sleep(for: .milliseconds(25))
        #expect(viewModel.phase == .loaded)
        #expect(viewModel.trendingTracks == freshTracks)

        // `tearDown()` during an in-flight reload after load exits `.loading` back to `.loaded`.
        await catalog.setTrendingResponse(.failure(.offline))
        await catalog.gateNextTrendingCall()
        viewModel.reload()
        await catalog.waitUntilTrendingGateEntered()
        #expect(viewModel.phase == .loading)

        viewModel.tearDown()
        #expect(viewModel.phase == .loaded)
        #expect(viewModel.isRefreshing == false)

        await catalog.releaseTrendingGate()
        try? await Task.sleep(for: .milliseconds(25))
        #expect(viewModel.phase == .loaded)
        #expect(viewModel.trendingTracks == freshTracks)

        // `tearDown()` during an initial load before any success exits `.loading` back to `.idle`.
        let initialCatalog = DiscoverMockCatalogService()
        await initialCatalog.setTrendingResponse(.success(freshTracks))
        await initialCatalog.gateNextTrendingCall()
        let initialVM = DiscoverViewModel(catalogService: initialCatalog, regionCode: "FR")
        initialVM.reload()
        await initialCatalog.waitUntilTrendingGateEntered()
        #expect(initialVM.phase == .loading)

        initialVM.tearDown()
        #expect(initialVM.phase == .idle)
        #expect(initialVM.isRefreshing == false)

        await initialCatalog.releaseTrendingGate()
        try? await Task.sleep(for: .milliseconds(25))
        #expect(initialVM.phase == .idle)
        #expect(initialVM.trendingTracks.isEmpty)
        #expect(await catalog.moodCalls.isEmpty)
        #expect(await catalog.searchCalls == 0)
    }

    // MARK: - 6. MoodTracksDetailViewModel: On-Demand Fetch, Idempotence & Empty State

    @Test func moodDetailLoadsOnDemandIgnoresDuplicateLoadAndHandlesEmpty() async throws {
        let catalog = DiscoverMockCatalogService()
        let focusMood = try #require(MoodCategory.defaults.first)
        let moodTracks = makeTracks(count: 5, prefix: "focus")
        await catalog.setMoodResponse(.success(moodTracks), for: focusMood.id)

        let viewModel = MoodTracksDetailViewModel(mood: focusMood, catalogService: catalog)
        #expect(viewModel.mood == focusMood)
        #expect(viewModel.phase == .idle)
        #expect(viewModel.tracks.isEmpty)

        // Nothing is fetched before `loadIfNeeded()` is explicitly invoked.
        #expect(await catalog.moodCalls.isEmpty)
        #expect(await catalog.trendingCalls.isEmpty)
        #expect(await catalog.searchCalls == 0)

        viewModel.loadIfNeeded()
        #expect(await waitUntil { viewModel.phase == .loaded } == true)
        #expect(viewModel.tracks == moodTracks)
        #expect(await catalog.moodCalls == [focusMood])
        #expect(await catalog.trendingCalls.isEmpty)
        #expect(await catalog.searchCalls == 0)

        // Duplicate `loadIfNeeded()` once loaded is a no-op.
        viewModel.loadIfNeeded()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(await catalog.moodCalls == [focusMood])

        // Empty mood result transitions cleanly to `.loaded` and preserves `.loaded` on `.cancelled` reload.
        let chillMood = try #require(MoodCategory.defaults.dropFirst().first)
        await catalog.setMoodResponse(.success([]), for: chillMood.id)
        let emptyVM = MoodTracksDetailViewModel(mood: chillMood, catalogService: catalog)
        emptyVM.loadIfNeeded()
        #expect(await waitUntil { emptyVM.phase == .loaded } == true)
        #expect(emptyVM.tracks.isEmpty)

        await catalog.setMoodResponse(.failure(.cancelled), for: chillMood.id)
        emptyVM.reload()
        #expect(emptyVM.phase == .loading)
        #expect(await waitUntil { emptyVM.phase == .loaded } == true)
        #expect(emptyVM.tracks.isEmpty)
        #expect(await catalog.trendingCalls.isEmpty)
        #expect(await catalog.searchCalls == 0)
    }

    // MARK: - 7. MoodTracksDetailViewModel: Errors, `.cancelled`, Stale Reload & tearDown()

    @Test func moodDetailHandlesErrorsCancelledStaleReloadAndTearDown() async throws {
        let catalog = DiscoverMockCatalogService()
        let mood = try #require(MoodCategory.defaults.last)
        let viewModel = MoodTracksDetailViewModel(mood: mood, catalogService: catalog)

        // `.offline` error -> retryable presentation.
        await catalog.setMoodResponse(.failure(.offline), for: mood.id)
        viewModel.loadIfNeeded()
        #expect(await waitUntil {
            viewModel.phase == .failed(
                ErrorPresentation(
                    titleKey: "error.offline.title",
                    messageKey: "error.offline.message",
                    isRetryable: true
                )
            )
        } == true)

        // `.cancelled` before any successful load exits `.loading` cleanly back to `.idle`.
        await catalog.setMoodResponse(.failure(.cancelled), for: mood.id)
        viewModel.reload()
        #expect(viewModel.phase == .loading)
        #expect(await waitUntil { viewModel.phase == .idle } == true)

        // `.quotaExceeded` maps to non-retryable quota presentation.
        await catalog.setMoodResponse(.failure(.quotaExceeded), for: mood.id)
        viewModel.reload()
        #expect(await waitUntil {
            viewModel.phase == .failed(
                ErrorPresentation(
                    titleKey: "error.quota.title",
                    messageKey: "error.quota.message",
                    isRetryable: false
                )
            )
        } == true)

        // Stale reload cancellation: first call suspended, second call succeeds immediately.
        let staleTracks = makeTracks(count: 2, prefix: "mood-stale")
        let freshTracks = makeTracks(count: 2, prefix: "mood-fresh")

        await catalog.setMoodResponse(.success(staleTracks), for: mood.id)
        await catalog.gateNextMoodCall(moodID: mood.id)
        viewModel.reload()
        await catalog.waitUntilMoodGateEntered(moodID: mood.id)
        #expect(viewModel.phase == .loading)

        await catalog.setMoodResponse(.success(freshTracks), for: mood.id)
        viewModel.reload()
        #expect(await waitUntil {
            viewModel.phase == .loaded && viewModel.tracks == freshTracks
        } == true)

        await catalog.releaseMoodGate(moodID: mood.id)
        try? await Task.sleep(for: .milliseconds(25))
        #expect(viewModel.phase == .loaded)
        #expect(viewModel.tracks == freshTracks)

        // `.cancelled` after a successful load exits `.loading` cleanly back to `.loaded`, preserving `tracks`.
        await catalog.setMoodResponse(.failure(.cancelled), for: mood.id)
        viewModel.reload()
        #expect(viewModel.phase == .loading)
        #expect(await waitUntil { viewModel.phase == .loaded } == true)
        #expect(viewModel.tracks == freshTracks)

        // `tearDown()` cancels an in-flight reload cleanly and prevents late failures from mutating state.
        await catalog.setMoodResponse(.failure(.timeout), for: mood.id)
        await catalog.gateNextMoodCall(moodID: mood.id)
        viewModel.reload()
        await catalog.waitUntilMoodGateEntered(moodID: mood.id)
        #expect(viewModel.phase == .loading)

        viewModel.tearDown()
        #expect(viewModel.phase == .loaded)

        await catalog.releaseMoodGate(moodID: mood.id)
        try? await Task.sleep(for: .milliseconds(25))
        #expect(viewModel.phase == .loaded)
        #expect(viewModel.tracks == freshTracks)
        #expect(await catalog.trendingCalls.isEmpty)
        #expect(await catalog.searchCalls == 0)
    }

    // MARK: - 8. DiscoverViewModel: Audius Background Audio Load, Retry, Cancelled & Refresh

    @Test func backgroundAudioLoadsAlongsideYouTubeHandlesErrorsAndPreservesTracksOnRefreshFailure() async throws {
        let catalog = DiscoverMockCatalogService()
        let audius = DiscoverMockAudiusService()

        // Without audiusService, supportsBackgroundAudio is false and no Audius calls occur.
        let withoutAudiusVM = DiscoverViewModel(catalogService: catalog, regionCode: "FR")
        #expect(withoutAudiusVM.supportsBackgroundAudio == false)
        #expect(withoutAudiusVM.backgroundAudioPhase == .idle)
        withoutAudiusVM.loadBackgroundAudioIfNeeded()
        withoutAudiusVM.reloadBackgroundAudio()
        #expect(withoutAudiusVM.backgroundAudioPhase == .idle)
        #expect(withoutAudiusVM.backgroundAudioTracks.isEmpty)

        // With audiusService, loadIfNeeded() fetches both YouTube trending and Audius trending.
        let ytTracks = makeTracks(count: 4, prefix: "yt")
        let audiusV1 = [
            try makeAudiusTrack(id: "bg1", title: "Sunset Drive"),
            try makeAudiusTrack(id: "bg2", title: "Neon Drift")
        ]
        await catalog.setTrendingResponse(.success(ytTracks))
        await audius.setTrendingResponse(.success(audiusV1))

        let viewModel = DiscoverViewModel(
            catalogService: catalog,
            audiusService: audius,
            regionCode: "FR"
        )
        #expect(viewModel.supportsBackgroundAudio == true)
        #expect(viewModel.backgroundAudioPhase == .idle)

        viewModel.loadIfNeeded()
        #expect(await waitUntil {
            viewModel.phase == .loaded && viewModel.backgroundAudioPhase == .loaded
        } == true)
        #expect(viewModel.trendingTracks == ytTracks)
        #expect(viewModel.backgroundAudioTracks == audiusV1)
        #expect(await audius.trendingCallCount == 1)

        // Duplicate loadIfNeeded() triggers zero extra Audius calls.
        viewModel.loadIfNeeded()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(await audius.trendingCallCount == 1)

        // Refresh error on Audius preserves already-loaded backgroundAudioTracks and stays `.loaded`.
        await audius.setTrendingResponse(.failure(.offline))
        await viewModel.refresh()
        #expect(viewModel.phase == .loaded)
        #expect(viewModel.backgroundAudioPhase == .loaded)
        #expect(viewModel.backgroundAudioTracks == audiusV1)
        #expect(await audius.trendingCallCount == 2)

        // Refresh success updates backgroundAudioTracks cleanly.
        let audiusV2 = [
            try makeAudiusTrack(id: "bg3", title: "Midnight Horizon")
        ]
        await audius.setTrendingResponse(.success(audiusV2))
        await viewModel.refresh()
        #expect(viewModel.backgroundAudioPhase == .loaded)
        #expect(viewModel.backgroundAudioTracks == audiusV2)
        #expect(await audius.trendingCallCount == 3)

        // `.cancelled` on reloadBackgroundAudio after load returns cleanly to `.loaded`, preserving tracks.
        await audius.setTrendingResponse(.failure(.cancelled))
        viewModel.reloadBackgroundAudio()
        #expect(viewModel.backgroundAudioPhase == .loading)
        #expect(await waitUntil { viewModel.backgroundAudioPhase == .loaded } == true)
        #expect(viewModel.backgroundAudioTracks == audiusV2)

        // Initial failure, `.cancelled` before first load, retry recovery, and tearDown().
        let freshAudius = DiscoverMockAudiusService()
        let freshVM = DiscoverViewModel(
            catalogService: catalog,
            audiusService: freshAudius,
            regionCode: "FR"
        )

        await freshAudius.setTrendingResponse(.failure(.offline))
        freshVM.loadBackgroundAudioIfNeeded()
        #expect(await waitUntil {
            freshVM.backgroundAudioPhase == .failed(
                ErrorPresentation(
                    titleKey: "error.offline.title",
                    messageKey: "error.offline.message",
                    isRetryable: true
                )
            )
        } == true)

        await freshAudius.setTrendingResponse(.failure(.cancelled))
        freshVM.reloadBackgroundAudio()
        #expect(freshVM.backgroundAudioPhase == .loading)
        #expect(await waitUntil { freshVM.backgroundAudioPhase == .idle } == true)

        // `tearDown()` during an in-flight initial load exits `.loading` back to `.idle`.
        await freshAudius.setTrendingResponse(.success(audiusV1))
        await freshAudius.gateNextTrendingCall()
        freshVM.reloadBackgroundAudio()
        await freshAudius.waitUntilTrendingGateEntered()
        #expect(freshVM.backgroundAudioPhase == .loading)

        freshVM.tearDown()
        #expect(freshVM.backgroundAudioPhase == .idle)

        await freshAudius.releaseTrendingGate()
        try? await Task.sleep(for: .milliseconds(25))
        #expect(freshVM.backgroundAudioPhase == .idle)
        #expect(freshVM.backgroundAudioTracks.isEmpty)

        // Retry recovers and populates tracks.
        await freshAudius.setTrendingResponse(.success(audiusV1))
        freshVM.reloadBackgroundAudio()
        #expect(await waitUntil { freshVM.backgroundAudioPhase == .loaded } == true)
        #expect(freshVM.backgroundAudioTracks == audiusV1)

        viewModel.tearDown()
        freshVM.tearDown()
    }
}
