import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import MusiVibe

@Suite("DiscoverViewsTests")
@MainActor
struct DiscoverViewsTests {
    @Test func discoverViewsAndMoodDetailConstructCleanlyAcrossStates() async throws {
        let modelContainer = try ModelContainerFactory.makeInMemory()
        let repository = SwiftDataLibraryRepository(modelContext: modelContainer.mainContext)
        let catalog = StubDiscoverViewsCatalogService()
        let discoverViewModel = DiscoverViewModel(
            catalogService: catalog,
            regionCode: "FR"
        )
        defer { discoverViewModel.tearDown() }

        let coordinator = PlayerCoordinator(
            youTubeEngine: StubDiscoverViewsEngine(),
            directAudioEngine: StubDiscoverViewsEngine(),
            audioSessionManager: StubDiscoverViewsSession(),
            nowPlayingController: StubDiscoverViewsNowPlaying(),
            libraryRepository: repository
        )
        defer { coordinator.tearDown() }

        let authorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "TEST_YOUTUBE_API_KEY_VALUE"],
            bundleIdentifier: "com.musivibe.ios"
        )
        let container = AppContainer(
            authorizer: authorizer,
            catalogService: catalog,
            modelContainer: modelContainer,
            libraryRepository: repository,
            discoverViewModel: discoverViewModel,
            playerCoordinator: coordinator
        )

        #expect(container.discoverViewModel === discoverViewModel)
        #expect(discoverViewModel.phase == .idle)

        // Idle state
        _ = DiscoverView(
            viewModel: container.discoverViewModel,
            libraryViewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator,
            catalogService: container.catalogService,
            onOpenSearch: {}
        )
        _ = RootTabView(container: container)

        // Loaded state with both featured (6) and remaining trending tracks (2)
        let sampleTracks = (1...8).map { index in
            Track(
                id: "discover-track-\(index)",
                title: "Trending Track \(index)",
                artistName: "Artist \(index)",
                artworkURL: URL(string: "https://i.ytimg.com/vi/track00000\(index)/hqdefault.jpg"),
                durationSeconds: TimeInterval(180 + index * 10),
                source: .youTube(videoID: "track00000\(index)")
            )
        }
        await catalog.setNextTrendingResult(.success(sampleTracks))
        await discoverViewModel.refresh()

        #expect(discoverViewModel.phase == .loaded)
        #expect(discoverViewModel.featuredTracks.count == DiscoverViewModel.maxFeaturedCount)
        #expect(discoverViewModel.remainingTrendingTracks.count == 2)

        _ = HeroFeaturedCarousel(
            tracks: discoverViewModel.featuredTracks,
            allTrendingTracks: discoverViewModel.trendingTracks,
            favoriteTrackIDs: container.libraryViewModel.favoriteTrackIDs,
            onPlayTrack: { index in
                container.playerCoordinator.play(
                    tracks: discoverViewModel.trendingTracks,
                    startingAt: index
                )
            },
            onPlayNext: { track in
                container.playerCoordinator.insertNext(track)
            },
            onAddToQueue: { track in
                container.playerCoordinator.appendToQueue(track)
            },
            onToggleFavorite: { track in
                container.libraryViewModel.toggleFavorite(track)
            },
            onAddToPlaylist: { _ in }
        )

        _ = MoodGenreGridView(
            moods: discoverViewModel.moods,
            catalogService: container.catalogService,
            libraryViewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator
        )

        for mood in MoodCategory.defaults {
            _ = MoodTracksDetailView(
                mood: mood,
                catalogService: container.catalogService,
                libraryViewModel: container.libraryViewModel,
                playerCoordinator: container.playerCoordinator
            )
        }

        _ = DiscoverView(
            viewModel: container.discoverViewModel,
            libraryViewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator,
            catalogService: container.catalogService,
            onOpenSearch: {}
        )

        // Resilient refresh error banner state (existing tracks preserved)
        await catalog.setNextTrendingResult(.failure(.offline))
        await discoverViewModel.refresh()
        #expect(discoverViewModel.phase == .loaded)
        #expect(discoverViewModel.refreshErrorKey == "error.offline.message")

        _ = DiscoverView(
            viewModel: container.discoverViewModel,
            libraryViewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator,
            catalogService: container.catalogService,
            onOpenSearch: {}
        )

        // Empty loaded state
        await catalog.setNextTrendingResult(.success([]))
        await discoverViewModel.refresh()
        #expect(discoverViewModel.phase == .loaded)
        #expect(discoverViewModel.featuredTracks.isEmpty)

        _ = DiscoverView(
            viewModel: container.discoverViewModel,
            libraryViewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator,
            catalogService: container.catalogService,
            onOpenSearch: {}
        )

        // Failed states (retryable & non-retryable)
        await catalog.setNextTrendingResult(.failure(.offline))
        await discoverViewModel.refresh()
        #expect(
            discoverViewModel.phase
                == .failed(NetworkErrorMessageResolver.resolve(.offline))
        )
        _ = DiscoverView(
            viewModel: container.discoverViewModel,
            libraryViewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator,
            catalogService: container.catalogService,
            onOpenSearch: {}
        )

        await catalog.setNextTrendingResult(.failure(.quotaExceeded))
        await discoverViewModel.refresh()
        #expect(
            discoverViewModel.phase
                == .failed(NetworkErrorMessageResolver.resolve(.quotaExceeded))
        )
        _ = DiscoverView(
            viewModel: container.discoverViewModel,
            libraryViewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator,
            catalogService: container.catalogService,
            onOpenSearch: {}
        )

        // Quota discipline: Discover views never trigger mood or search calls on construction
        #expect(await catalog.moodCallCount == 0)
        #expect(await catalog.searchCallCount == 0)
    }

    @Test func rootTabViewHandlesUnconfiguredAPIKeyWithoutConstructingDiscoverCalls() throws {
        let modelContainer = try ModelContainerFactory.makeInMemory()
        let repository = SwiftDataLibraryRepository(modelContext: modelContainer.mainContext)
        let catalog = StubDiscoverViewsCatalogService()
        let discoverViewModel = DiscoverViewModel(
            catalogService: catalog,
            regionCode: "FR"
        )
        defer { discoverViewModel.tearDown() }

        let coordinator = PlayerCoordinator(
            youTubeEngine: StubDiscoverViewsEngine(),
            directAudioEngine: StubDiscoverViewsEngine(),
            audioSessionManager: StubDiscoverViewsSession(),
            nowPlayingController: StubDiscoverViewsNowPlaying(),
            libraryRepository: repository
        )
        defer { coordinator.tearDown() }

        let unconfiguredAuthorizer = SecretsConfigAuthorizer(
            infoDictionary: [:],
            bundleIdentifier: "com.musivibe.ios"
        )
        let container = AppContainer(
            authorizer: unconfiguredAuthorizer,
            catalogService: catalog,
            modelContainer: modelContainer,
            libraryRepository: repository,
            discoverViewModel: discoverViewModel,
            playerCoordinator: coordinator
        )

        #expect(container.isAPIKeyConfigured == false)
        _ = RootTabView(container: container)
    }
}

private actor StubDiscoverViewsCatalogService: MusicCatalogService {
    private var nextTrendingResult: Result<[Track], NetworkError> = .success([])
    private(set) var trendingCallCount = 0
    private(set) var moodCallCount = 0
    private(set) var searchCallCount = 0

    func setNextTrendingResult(_ result: Result<[Track], NetworkError>) {
        nextTrendingResult = result
    }

    func fetchTrendingTracks(regionCode: String) async throws(NetworkError) -> [Track] {
        trendingCallCount += 1
        switch nextTrendingResult {
        case .success(let tracks):
            return tracks
        case .failure(let error):
            throw error
        }
    }

    func fetchMoodTracks(mood: MoodCategory) async throws(NetworkError) -> [Track] {
        moodCallCount += 1
        return []
    }

    func search(
        query: String,
        scope: SearchScope,
        pageToken: String?
    ) async throws(NetworkError) -> YouTubeSearchPage {
        searchCallCount += 1
        return YouTubeSearchPage()
    }

    func fetchArtistDetail(channelID: String) async throws(NetworkError) -> ArtistDetail {
        ArtistDetail(artist: Artist(id: channelID, name: "Stub Artist"))
    }

    func fetchPlaylistTracks(playlistID: String) async throws(NetworkError) -> [Track] {
        []
    }
}

@MainActor
private final class StubDiscoverViewsEngine: PlaybackEngine {
    let events: AsyncStream<PlaybackEngineEvent>
    private let continuation: AsyncStream<PlaybackEngineEvent>.Continuation

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: PlaybackEngineEvent.self)
        self.events = stream
        self.continuation = continuation
    }

    deinit {
        continuation.finish()
    }

    func load(_ track: Track, autoPlay: Bool) {}
    func play() {}
    func pause() {}
    func seek(to time: TimeInterval) {}
    func stop() {}
}

@MainActor
private final class StubDiscoverViewsSession: AudioSessionManaging {
    let events: AsyncStream<AudioSessionEvent>
    private let continuation: AsyncStream<AudioSessionEvent>.Continuation
    private(set) var isActive: Bool = false

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: AudioSessionEvent.self)
        self.events = stream
        self.continuation = continuation
    }

    deinit {
        continuation.finish()
    }

    func activateForPlayback() throws {
        isActive = true
    }

    func deactivate() {
        isActive = false
    }
}

@MainActor
private final class StubDiscoverViewsNowPlaying: NowPlayingControlling {
    let commands: AsyncStream<RemotePlaybackCommand>
    private let continuation: AsyncStream<RemotePlaybackCommand>.Continuation

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: RemotePlaybackCommand.self)
        self.commands = stream
        self.continuation = continuation
    }

    deinit {
        continuation.finish()
    }

    func setActive(_ active: Bool, mode: NowPlayingMode) {}
    func update(with snapshot: NowPlayingSnapshot?) {}
    func updateQueueAvailability(hasNext: Bool, hasPrevious: Bool) {}
    func clear() {}
}
