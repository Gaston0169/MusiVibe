import Foundation
import Testing
@testable import MusiVibe

@Suite("ArtistAndPlaylistDetailViewModelTests")
@MainActor
struct ArtistAndPlaylistDetailViewModelTests {
    private actor DetailMockCatalogService: MusicCatalogService {
        private(set) var searchCalls: Int = 0
        private(set) var artistDetailCalls: [String] = []
        private(set) var playlistTracksCalls: [String] = []

        private var artistResponses: [String: Result<ArtistDetail, NetworkError>] = [:]
        private var playlistResponses: [String: Result<[Track], NetworkError>] = [:]

        private var gatedArtistIDs: Set<String> = []
        private var enteredArtistGates: Set<String> = []
        private var artistStartWaiters: [String: CheckedContinuation<Void, Never>] = [:]
        private var artistGateContinuations: [String: CheckedContinuation<Void, Never>] = [:]

        private var gatedPlaylistIDs: Set<String> = []
        private var enteredPlaylistGates: Set<String> = []
        private var playlistStartWaiters: [String: CheckedContinuation<Void, Never>] = [:]
        private var playlistGateContinuations: [String: CheckedContinuation<Void, Never>] = [:]

        func setArtistDetailResponse(
            _ response: Result<ArtistDetail, NetworkError>,
            for channelID: String
        ) {
            artistResponses[channelID] = response
        }

        func setPlaylistTracksResponse(
            _ response: Result<[Track], NetworkError>,
            for playlistID: String
        ) {
            playlistResponses[playlistID] = response
        }

        func gateNextArtistCall(channelID: String) {
            enteredArtistGates.remove(channelID)
            gatedArtistIDs.insert(channelID)
        }

        func waitUntilArtistGateEntered(channelID: String) async {
            if enteredArtistGates.remove(channelID) != nil {
                return
            }
            await withCheckedContinuation { continuation in
                artistStartWaiters[channelID] = continuation
            }
            enteredArtistGates.remove(channelID)
        }

        func releaseArtistGate(channelID: String) {
            gatedArtistIDs.remove(channelID)
            enteredArtistGates.remove(channelID)
            if let continuation = artistGateContinuations.removeValue(forKey: channelID) {
                continuation.resume()
            }
        }

        func gateNextPlaylistCall(playlistID: String) {
            enteredPlaylistGates.remove(playlistID)
            gatedPlaylistIDs.insert(playlistID)
        }

        func waitUntilPlaylistGateEntered(playlistID: String) async {
            if enteredPlaylistGates.remove(playlistID) != nil {
                return
            }
            await withCheckedContinuation { continuation in
                playlistStartWaiters[playlistID] = continuation
            }
            enteredPlaylistGates.remove(playlistID)
        }

        func releasePlaylistGate(playlistID: String) {
            gatedPlaylistIDs.remove(playlistID)
            enteredPlaylistGates.remove(playlistID)
            if let continuation = playlistGateContinuations.removeValue(forKey: playlistID) {
                continuation.resume()
            }
        }

        func fetchTrendingTracks(regionCode: String) async throws(NetworkError) -> [Track] {
            []
        }

        func fetchMoodTracks(mood: MoodCategory) async throws(NetworkError) -> [Track] {
            []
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
            artistDetailCalls.append(channelID)
            let response = artistResponses[channelID]
                ?? .success(ArtistDetail(artist: Artist(id: channelID, name: "Stub Artist")))

            if gatedArtistIDs.remove(channelID) != nil {
                if let waiter = artistStartWaiters.removeValue(forKey: channelID) {
                    waiter.resume()
                } else {
                    enteredArtistGates.insert(channelID)
                }
                await withCheckedContinuation { continuation in
                    artistGateContinuations[channelID] = continuation
                }
            }

            switch response {
            case .success(let detail):
                return detail
            case .failure(let error):
                throw error
            }
        }

        func fetchPlaylistTracks(playlistID: String) async throws(NetworkError) -> [Track] {
            playlistTracksCalls.append(playlistID)
            let response = playlistResponses[playlistID] ?? .success([])

            if gatedPlaylistIDs.remove(playlistID) != nil {
                if let waiter = playlistStartWaiters.removeValue(forKey: playlistID) {
                    waiter.resume()
                } else {
                    enteredPlaylistGates.insert(playlistID)
                }
                await withCheckedContinuation { continuation in
                    playlistGateContinuations[playlistID] = continuation
                }
            }

            switch response {
            case .success(let tracks):
                return tracks
            case .failure(let error):
                throw error
            }
        }
    }

    private func makeTrack(id: String, title: String? = nil) -> Track {
        Track(
            id: id,
            title: title ?? "Track \(id)",
            artistName: "Daft Punk",
            artistChannelID: "UC-daft",
            durationSeconds: 210,
            source: .youTube(videoID: id)
        )
    }

    private func makePlaylist(
        id: String,
        title: String? = nil,
        origin: PlaylistOrigin? = nil
    ) -> MusicPlaylist {
        MusicPlaylist(
            id: id,
            title: title ?? "Playlist \(id)",
            subtitle: "Official Channel",
            trackCount: 14,
            origin: origin ?? .youTube(playlistID: id)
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

    // MARK: - 1. ArtistDetailViewModel: Initial Display, Single Fetch & Idempotence

    @Test func artistLoadIfNeededDisplaysInitialArtistFetchesDetailOnceAndIgnoresDuplicateLoads() async {
        let catalog = DetailMockCatalogService()
        let stubArtist = Artist(id: "UC-daft", name: "Daft Punk", description: "   \n  ")
        let fullArtist = Artist(
            id: "UC-daft",
            name: "Daft Punk",
            description: "French electronic music duo formed in Paris.",
            subscriberCount: 4_500_000,
            uploadsPlaylistID: "UU-daft"
        )
        let topTracks = [
            makeTrack(id: "trk-1", title: "One More Time"),
            makeTrack(id: "trk-2", title: "Harder, Better, Faster, Stronger")
        ]
        let playlists = [makePlaylist(id: "PL-daft-1", title: "Discovery")]
        let detail = ArtistDetail(artist: fullArtist, topTracks: topTracks, playlists: playlists)

        await catalog.setArtistDetailResponse(.success(detail), for: "UC-daft")

        // Without initialArtist, `displayedArtist` safely falls back to a placeholder with `channelID`.
        let fallbackVM = ArtistDetailViewModel(channelID: "UC-empty", catalogService: catalog)
        #expect(fallbackVM.displayedArtist == Artist(id: "UC-empty", name: ""))
        #expect(fallbackVM.hasBio == false)
        #expect(fallbackVM.phase == .idle)

        let viewModel = ArtistDetailViewModel(
            channelID: "UC-daft",
            initialArtist: stubArtist,
            catalogService: catalog
        )
        #expect(viewModel.phase == .idle)
        #expect(viewModel.displayedArtist == stubArtist)
        #expect(viewModel.topTracks.isEmpty)
        #expect(viewModel.playlists.isEmpty)
        #expect(viewModel.hasBio == false)

        viewModel.loadIfNeeded()
        #expect(await waitUntil { viewModel.phase == .loaded } == true)

        #expect(viewModel.detail == detail)
        #expect(viewModel.displayedArtist == fullArtist)
        #expect(viewModel.topTracks == topTracks)
        #expect(viewModel.playlists == playlists)
        #expect(viewModel.hasBio == true)
        #expect(await catalog.artistDetailCalls == ["UC-daft"])
        #expect(await catalog.searchCalls == 0)

        // Subsequent `loadIfNeeded()` calls once loaded are no-ops.
        viewModel.loadIfNeeded()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(await catalog.artistDetailCalls == ["UC-daft"])
        #expect(await catalog.searchCalls == 0)

        viewModel.tearDown()
    }

    // MARK: - 2. ArtistDetailViewModel: Errors, Retry & `.cancelled` Handling

    @Test func artistReloadHandlesErrorsRecoversOnRetryAndExitsLoadingOnCancelled() async {
        let catalog = DetailMockCatalogService()
        let viewModel = ArtistDetailViewModel(channelID: "UC-err", catalogService: catalog)

        // `.quotaExceeded` maps to non-retryable quota presentation.
        await catalog.setArtistDetailResponse(.failure(.quotaExceeded), for: "UC-err")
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

        // `.offline` maps to retryable offline presentation.
        await catalog.setArtistDetailResponse(.failure(.offline), for: "UC-err")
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

        // `.cancelled` before any successful load exits `.loading` cleanly to `.idle`.
        await catalog.setArtistDetailResponse(.failure(.cancelled), for: "UC-err")
        viewModel.reload()
        #expect(viewModel.phase == .loading)
        #expect(await waitUntil { viewModel.phase == .idle } == true)

        // Subsequent retry succeeds.
        let loadedDetail = ArtistDetail(
            artist: Artist(id: "UC-err", name: "Justice", description: "French duo"),
            topTracks: [makeTrack(id: "trk-j1", title: "D.A.N.C.E.")],
            playlists: []
        )
        await catalog.setArtistDetailResponse(.success(loadedDetail), for: "UC-err")
        viewModel.reload()
        #expect(await waitUntil { viewModel.phase == .loaded } == true)
        #expect(viewModel.displayedArtist.name == "Justice")
        #expect(viewModel.topTracks.map(\.id) == ["trk-j1"])

        // `.cancelled` after a successful load exits `.loading` cleanly back to `.loaded`, preserving `detail`.
        await catalog.setArtistDetailResponse(.failure(.cancelled), for: "UC-err")
        viewModel.reload()
        #expect(viewModel.phase == .loading)
        #expect(await waitUntil { viewModel.phase == .loaded } == true)
        #expect(viewModel.detail == loadedDetail)
        #expect(await catalog.searchCalls == 0)
    }

    // MARK: - 3. ArtistDetailViewModel: Stale Reload Cancellation & TearDown

    @Test func artistReloadCancelsStaleRequestAndTearDownExitsLoading() async {
        let catalog = DetailMockCatalogService()
        let staleDetail = ArtistDetail(
            artist: Artist(id: "UC-race", name: "Stale Name"),
            topTracks: [makeTrack(id: "trk-stale", title: "Stale")]
        )
        let freshDetail = ArtistDetail(
            artist: Artist(id: "UC-race", name: "Fresh Name"),
            topTracks: [makeTrack(id: "trk-fresh", title: "Fresh")]
        )

        let viewModel = ArtistDetailViewModel(channelID: "UC-race", catalogService: catalog)

        await catalog.setArtistDetailResponse(.success(staleDetail), for: "UC-race")
        await catalog.gateNextArtistCall(channelID: "UC-race")
        viewModel.reload()
        await catalog.waitUntilArtistGateEntered(channelID: "UC-race")
        #expect(viewModel.phase == .loading)

        // Start a newer reload that finishes immediately while the first call is still suspended.
        await catalog.setArtistDetailResponse(.success(freshDetail), for: "UC-race")
        viewModel.reload()
        #expect(await waitUntil {
            viewModel.phase == .loaded && viewModel.topTracks.map(\.id) == ["trk-fresh"]
        } == true)

        // Release the stale in-flight request and ensure it cannot overwrite the newer result.
        await catalog.releaseArtistGate(channelID: "UC-race")
        try? await Task.sleep(for: .milliseconds(25))
        #expect(viewModel.phase == .loaded)
        #expect(viewModel.displayedArtist.name == "Fresh Name")
        #expect(viewModel.topTracks.map(\.id) == ["trk-fresh"])

        // `tearDown()` cancels an in-flight reload and does not leave `phase == .loading`.
        await catalog.setArtistDetailResponse(.failure(.offline), for: "UC-race")
        await catalog.gateNextArtistCall(channelID: "UC-race")
        viewModel.reload()
        await catalog.waitUntilArtistGateEntered(channelID: "UC-race")
        #expect(viewModel.phase == .loading)

        viewModel.tearDown()
        #expect(viewModel.phase == .loaded)

        await catalog.releaseArtistGate(channelID: "UC-race")
        try? await Task.sleep(for: .milliseconds(25))
        #expect(viewModel.phase == .loaded)
        #expect(viewModel.topTracks.map(\.id) == ["trk-fresh"])
        #expect(await catalog.searchCalls == 0)
    }

    // MARK: - 4. ArtistDetailViewModel: Compact Subscriber Count Formatting

    @Test func formattedSubscriberCountHandlesNilNegativeZeroAndCompactLocales() throws {
        let enUS = Locale(identifier: "en_US")
        let frFR = Locale(identifier: "fr_FR")

        #expect(ArtistDetailViewModel.formattedSubscriberCount(nil, locale: enUS) == nil)
        #expect(ArtistDetailViewModel.formattedSubscriberCount(-1, locale: enUS) == nil)
        #expect(ArtistDetailViewModel.formattedSubscriberCount(-42_000, locale: frFR) == nil)

        #expect(ArtistDetailViewModel.formattedSubscriberCount(0, locale: enUS) == "0")
        #expect(ArtistDetailViewModel.formattedSubscriberCount(0, locale: frFR) == "0")
        #expect(ArtistDetailViewModel.formattedSubscriberCount(950, locale: enUS) == "950")
        #expect(ArtistDetailViewModel.formattedSubscriberCount(950, locale: frFR) == "950")

        let enTwelveThousand = try #require(
            ArtistDetailViewModel.formattedSubscriberCount(12_500, locale: enUS)
        )
        let frTwelveThousand = try #require(
            ArtistDetailViewModel.formattedSubscriberCount(12_500, locale: frFR)
        )
        #expect(enTwelveThousand == 12_500.formatted(.number.notation(.compactName).locale(enUS)))
        #expect(frTwelveThousand == 12_500.formatted(.number.notation(.compactName).locale(frFR)))
        #expect(enTwelveThousand.localizedCaseInsensitiveContains("k"))
        #expect(frTwelveThousand.localizedCaseInsensitiveContains("k"))

        let enMillion = try #require(
            ArtistDetailViewModel.formattedSubscriberCount(1_250_000, locale: enUS)
        )
        let frMillion = try #require(
            ArtistDetailViewModel.formattedSubscriberCount(1_250_000, locale: frFR)
        )
        #expect(enMillion == 1_250_000.formatted(.number.notation(.compactName).locale(enUS)))
        #expect(frMillion == 1_250_000.formatted(.number.notation(.compactName).locale(frFR)))
        #expect(enMillion.contains("M"))
        #expect(frMillion.contains("M"))
    }

    // MARK: - 5. YouTubePlaylistDetailViewModel: Origin Resolution, Tracks, Empty & Idempotence

    @Test func playlistViewModelResolvesOriginLoadsTracksHandlesEmptyAndIgnoresDuplicateLoadIfNeeded() async {
        let catalog = DetailMockCatalogService()

        // Distinct wrapper `id` vs `.youTube(playlistID:)` must resolve the remote YouTube ID.
        let remotePlaylist = makePlaylist(
            id: "wrapper-id-1",
            title: "French Touch Essentials",
            origin: .youTube(playlistID: "PL-remote-42")
        )
        let tracks = [
            makeTrack(id: "pl-t1", title: "Music Sounds Better With You"),
            makeTrack(id: "pl-t2", title: "Lady (Hear Me Tonight)")
        ]
        await catalog.setPlaylistTracksResponse(.success(tracks), for: "PL-remote-42")

        let viewModel = YouTubePlaylistDetailViewModel(
            playlist: remotePlaylist,
            catalogService: catalog
        )
        #expect(viewModel.playlistID == "PL-remote-42")
        #expect(viewModel.phase == .idle)
        #expect(viewModel.tracks.isEmpty)

        viewModel.loadIfNeeded()
        #expect(await waitUntil { viewModel.phase == .loaded } == true)
        #expect(viewModel.tracks == tracks)
        #expect(await catalog.playlistTracksCalls == ["PL-remote-42"])
        #expect(await catalog.searchCalls == 0)

        // Duplicate `loadIfNeeded()` once loaded does not refetch.
        viewModel.loadIfNeeded()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(await catalog.playlistTracksCalls == ["PL-remote-42"])

        // Fallback to `playlist.id` when origin is `.local`.
        let localUUID = UUID()
        let localPlaylist = makePlaylist(
            id: "local-fallback-id",
            title: "Local",
            origin: .local(uuid: localUUID)
        )
        let localVM = YouTubePlaylistDetailViewModel(playlist: localPlaylist, catalogService: catalog)
        #expect(localVM.playlistID == "local-fallback-id")

        // Empty YouTube playlist transitions cleanly to `.loaded` with empty `tracks`.
        let emptyPlaylist = makePlaylist(id: "PL-empty", title: "Empty")
        await catalog.setPlaylistTracksResponse(.success([]), for: "PL-empty")
        let emptyVM = YouTubePlaylistDetailViewModel(playlist: emptyPlaylist, catalogService: catalog)
        emptyVM.loadIfNeeded()
        #expect(await waitUntil { emptyVM.phase == .loaded } == true)
        #expect(emptyVM.tracks.isEmpty)

        // `.cancelled` on reload of an already-loaded empty playlist still returns to `.loaded`.
        await catalog.setPlaylistTracksResponse(.failure(.cancelled), for: "PL-empty")
        emptyVM.reload()
        #expect(emptyVM.phase == .loading)
        #expect(await waitUntil { emptyVM.phase == .loaded } == true)
        #expect(emptyVM.tracks.isEmpty)
        #expect(await catalog.searchCalls == 0)
    }

    // MARK: - 6. YouTubePlaylistDetailViewModel: Errors, Retry, `.cancelled` & Stale Reload Cancellation

    @Test func playlistReloadHandlesErrorsRetryCancelledAndCancelsStaleReload() async {
        let catalog = DetailMockCatalogService()
        let playlist = makePlaylist(id: "PL-resilience", title: "Resilience Mix")
        let viewModel = YouTubePlaylistDetailViewModel(playlist: playlist, catalogService: catalog)

        // `.offline` error -> retry succeeds.
        await catalog.setPlaylistTracksResponse(.failure(.offline), for: "PL-resilience")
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

        // `.cancelled` before any load exits `.loading` cleanly back to `.idle`.
        await catalog.setPlaylistTracksResponse(.failure(.cancelled), for: "PL-resilience")
        viewModel.reload()
        #expect(viewModel.phase == .loading)
        #expect(await waitUntil { viewModel.phase == .idle } == true)

        // `.quotaExceeded` maps to non-retryable quota presentation.
        await catalog.setPlaylistTracksResponse(.failure(.quotaExceeded), for: "PL-resilience")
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

        // Stale reload cancellation: first reload suspended, second reload succeeds immediately.
        let staleTracks = [makeTrack(id: "stale-pl-1", title: "Stale")]
        let freshTracks = [makeTrack(id: "fresh-pl-1", title: "Fresh")]

        await catalog.setPlaylistTracksResponse(.success(staleTracks), for: "PL-resilience")
        await catalog.gateNextPlaylistCall(playlistID: "PL-resilience")
        viewModel.reload()
        await catalog.waitUntilPlaylistGateEntered(playlistID: "PL-resilience")
        #expect(viewModel.phase == .loading)

        await catalog.setPlaylistTracksResponse(.success(freshTracks), for: "PL-resilience")
        viewModel.reload()
        #expect(await waitUntil {
            viewModel.phase == .loaded && viewModel.tracks.map(\.id) == ["fresh-pl-1"]
        } == true)

        await catalog.releasePlaylistGate(playlistID: "PL-resilience")
        try? await Task.sleep(for: .milliseconds(25))
        #expect(viewModel.phase == .loaded)
        #expect(viewModel.tracks.map(\.id) == ["fresh-pl-1"])

        // `.cancelled` after a successful load exits `.loading` cleanly back to `.loaded`.
        await catalog.setPlaylistTracksResponse(.failure(.cancelled), for: "PL-resilience")
        viewModel.reload()
        #expect(viewModel.phase == .loading)
        #expect(await waitUntil { viewModel.phase == .loaded } == true)
        #expect(viewModel.tracks.map(\.id) == ["fresh-pl-1"])

        // `tearDown()` cancels an in-flight reload cleanly.
        await catalog.setPlaylistTracksResponse(.failure(.timeout), for: "PL-resilience")
        await catalog.gateNextPlaylistCall(playlistID: "PL-resilience")
        viewModel.reload()
        await catalog.waitUntilPlaylistGateEntered(playlistID: "PL-resilience")
        #expect(viewModel.phase == .loading)

        viewModel.tearDown()
        #expect(viewModel.phase == .loaded)

        await catalog.releasePlaylistGate(playlistID: "PL-resilience")
        try? await Task.sleep(for: .milliseconds(25))
        #expect(viewModel.phase == .loaded)
        #expect(viewModel.tracks.map(\.id) == ["fresh-pl-1"])
        #expect(await catalog.searchCalls == 0)
    }
}
