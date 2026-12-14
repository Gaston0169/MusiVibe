import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import MusiVibe

@Suite("AppContainerTests")
struct AppContainerTests {
    @MainActor
    @Test func appContainerStartsOnDiscoverAndRoutesQuickSearchToMusic() {
        let authorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "TEST_YOUTUBE_API_KEY_VALUE"],
            bundleIdentifier: "com.musivibe.ios"
        )
        let container = AppContainer(authorizer: authorizer)

        #expect(container.selectedTab == .discover)
        #expect(container.isAPIKeyConfigured == true)
        #expect(container.musicSearchViewModel.isSearchPresented == false)

        _ = RootTabView(container: container)

        container.openQuickSearch()
        #expect(container.selectedTab == .music)
        #expect(container.musicSearchViewModel.isSearchPresented == true)
    }

    @MainActor
    @Test func appContainerReportsUnconfiguredAPIKeyWithoutCrashing() {
        let unconfiguredAuthorizers: [SecretsConfigAuthorizer] = [
            SecretsConfigAuthorizer(infoDictionary: [:], bundleIdentifier: "com.musivibe.ios"),
            SecretsConfigAuthorizer(
                infoDictionary: ["YOUTUBE_API_KEY": "YOUR_API_KEY_HERE"],
                bundleIdentifier: "com.musivibe.ios"
            ),
            SecretsConfigAuthorizer(
                infoDictionary: ["YOUTUBE_API_KEY": "$(YOUTUBE_API_KEY)"],
                bundleIdentifier: "com.musivibe.ios"
            ),
            SecretsConfigAuthorizer(
                infoDictionary: ["YOUTUBE_API_KEY": "TEST_YOUTUBE_API_KEY_VALUE"],
                bundleIdentifier: nil
            )
        ]

        for authorizer in unconfiguredAuthorizers {
            let container = AppContainer(authorizer: authorizer)
            #expect(container.selectedTab == .discover)
            #expect(container.isAPIKeyConfigured == false)

            _ = RootTabView(container: container)

            container.openQuickSearch()
            #expect(container.selectedTab == .music)
            #expect(container.musicSearchViewModel.isSearchPresented == false)

            container.selectedTab = .library
            #expect(container.selectedTab == .library)
        }
    }

    @Test func appTabUsesThreeSingleWordTabsWithCanonicalKeysAndFilledSymbols() {
        #expect(AppTab.allCases == [.discover, .music, .library])

        for tab in AppTab.allCases {
            #expect(tab.id == tab.rawValue)
        }

        #expect(AppTab.discover.titleKey == "tab.discover")
        #expect(AppTab.music.titleKey == "tab.music")
        #expect(AppTab.library.titleKey == "tab.library")

        #expect(AppTab.discover.localizedTitleKey == LocalizedStringKey("tab.discover"))
        #expect(AppTab.music.localizedTitleKey == LocalizedStringKey("tab.music"))
        #expect(AppTab.library.localizedTitleKey == LocalizedStringKey("tab.library"))

        #expect(AppTab.discover.symbolName == "sparkles")
        #expect(AppTab.music.symbolName == "music.note.list")
        #expect(AppTab.library.symbolName == "square.stack.fill")
    }

    @MainActor
    @Test func liveContainerFactoryConstructsCleanly() {
        let container = AppContainer.live()
        #expect(container.selectedTab == .discover)
        #expect(container.catalogService is YouTubeAPIService)
        #expect(container.audiusService is AudiusAPIService)
        #expect(container.discoverViewModel.supportsBackgroundAudio == true)
        #expect(container.musicSearchViewModel.supportsAudiusSearch == true)
        _ = container.isAPIKeyConfigured
        _ = RootTabView(container: container)
    }

    @MainActor
    @Test func catalogServiceDefaultsToYouTubeAPIServiceAndSupportsInjection() async throws {
        let authorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "TEST_YOUTUBE_API_KEY_VALUE"],
            bundleIdentifier: "com.musivibe.ios"
        )
        let defaultContainer = AppContainer(authorizer: authorizer)
        #expect(defaultContainer.catalogService is YouTubeAPIService)

        let stubTrack = Track(
            id: "mock-track-1",
            title: "Mock Song",
            artistName: "Mock Artist",
            source: .youTube(videoID: "mock-track-1")
        )
        let mockService = MockMusicCatalogService(stubbedTracks: [stubTrack])
        let injectedContainer = AppContainer(authorizer: authorizer, catalogService: mockService)

        #expect(injectedContainer.catalogService is MockMusicCatalogService)
        let tracks = try await injectedContainer.catalogService.fetchTrendingTracks()
        #expect(tracks == [stubTrack])
        #expect(await mockService.trendingCallCount == 1)
    }

    @MainActor
    @Test func audiusServiceDefaultsToAudiusAPIServiceAndSupportsInjection() async throws {
        let authorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "TEST_YOUTUBE_API_KEY_VALUE"],
            bundleIdentifier: "com.musivibe.ios"
        )
        let defaultContainer = AppContainer(authorizer: authorizer)
        defer {
            defaultContainer.discoverViewModel.tearDown()
            defaultContainer.musicSearchViewModel.tearDown()
            defaultContainer.playerCoordinator.tearDown()
        }
        #expect(defaultContainer.audiusService is AudiusAPIService)
        #expect(defaultContainer.discoverViewModel.supportsBackgroundAudio == true)
        #expect(defaultContainer.musicSearchViewModel.supportsAudiusSearch == true)

        let streamURL = try #require(URL(string: "https://api.audius.co/v1/tracks/aud-1/stream"))
        let audiusTrack = Track(
            id: "audius:aud-1",
            title: "Background Groove",
            artistName: "Audius Artist",
            durationSeconds: 210,
            source: .directAudio(url: streamURL)
        )
        let mockAudius = MockAudiusCatalogService(
            stubbedTrending: [audiusTrack],
            stubbedSearch: [audiusTrack]
        )
        let injectedContainer = AppContainer(
            authorizer: authorizer,
            audiusService: mockAudius
        )
        defer {
            injectedContainer.discoverViewModel.tearDown()
            injectedContainer.musicSearchViewModel.tearDown()
            injectedContainer.playerCoordinator.tearDown()
        }

        #expect(injectedContainer.audiusService is MockAudiusCatalogService)
        #expect(injectedContainer.discoverViewModel.supportsBackgroundAudio == true)
        #expect(injectedContainer.musicSearchViewModel.supportsAudiusSearch == true)

        let trending = try await injectedContainer.audiusService.fetchTrendingTracks()
        #expect(trending == [audiusTrack])
        #expect(await mockAudius.trendingCallCount == 1)

        let searched = try await injectedContainer.audiusService.searchTracks(query: "Groove")
        #expect(searched == [audiusTrack])
        #expect(await mockAudius.searchCalls == ["Groove"])
    }

    @MainActor
    @Test func appContainerWiresLibraryRepositoryAndViewModel() throws {
        let authorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "TEST_YOUTUBE_API_KEY_VALUE"],
            bundleIdentifier: "com.musivibe.ios"
        )
        let container = AppContainer(authorizer: authorizer)

        #expect(container.libraryRepository is SwiftDataLibraryRepository)
        #expect(container.libraryViewModel.playlists.isEmpty)

        let created = try #require(
            container.libraryViewModel.createPlaylist(name: "Morning Mix")
        )
        #expect(created.name == "Morning Mix")
        #expect(container.libraryViewModel.playlists.map(\.id) == [created.id])

        let persisted = try container.libraryRepository.fetchPlaylists()
        #expect(persisted.map(\.id) == [created.id])
        #expect(persisted.first?.name == "Morning Mix")
    }

    @MainActor
    @Test func appContainerWiresDefaultPlayerCoordinatorWithPersistentYouTubeWebView() {
        let authorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "TEST_YOUTUBE_API_KEY_VALUE"],
            bundleIdentifier: "com.musivibe.ios"
        )
        let container = AppContainer(authorizer: authorizer)
        defer { container.playerCoordinator.tearDown() }

        #expect(container.playerCoordinator.youTubeWebView != nil)
        #expect(container.playerCoordinator.playbackState == .idle)
        #expect(container.playerCoordinator.hasActiveSession == false)
    }

    @MainActor
    @Test func appContainerSupportsInjectedPlayerCoordinatorAndSyncsListeningHistory() async throws {
        let authorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "TEST_YOUTUBE_API_KEY_VALUE"],
            bundleIdentifier: "com.musivibe.ios"
        )
        let modelContainer = try ModelContainerFactory.makeInMemory()
        let repository = SwiftDataLibraryRepository(modelContext: modelContainer.mainContext)
        let mockYouTube = AppContainerMockPlaybackEngine()
        let mockDirectAudio = AppContainerMockPlaybackEngine()
        let mockSession = AppContainerMockAudioSessionManager()
        let mockNowPlaying = AppContainerMockNowPlayingController()

        let reloadHook = AppContainerHistoryReloadHook()
        let injectedCoordinator = PlayerCoordinator(
            youTubeEngine: mockYouTube,
            directAudioEngine: mockDirectAudio,
            audioSessionManager: mockSession,
            nowPlayingController: mockNowPlaying,
            libraryRepository: repository,
            onListeningHistoryUpdated: {
                reloadHook.action?()
            }
        )
        defer { injectedCoordinator.tearDown() }

        let container = AppContainer(
            authorizer: authorizer,
            modelContainer: modelContainer,
            libraryRepository: repository,
            playerCoordinator: injectedCoordinator
        )
        reloadHook.action = { [weak container] in
            container?.libraryViewModel.load()
        }

        #expect(container.playerCoordinator === injectedCoordinator)
        #expect(container.playerCoordinator.youTubeWebView == nil)
        #expect(container.libraryViewModel.listeningHistory.isEmpty)

        let track = Track(
            id: "app-container-track-1",
            title: "Container Song",
            artistName: "Container Artist",
            source: .youTube(videoID: "appVid00001")
        )
        container.playerCoordinator.play(track)
        mockYouTube.emit(.stateChanged(.playing))

        for _ in 0..<200 {
            if !container.libraryViewModel.listeningHistory.isEmpty {
                break
            }
            await Task.yield()
        }

        #expect(container.playerCoordinator.isPlaying)
        #expect(container.libraryViewModel.listeningHistory.map(\.track.id) == [track.id])
        #expect(container.libraryViewModel.listeningHistory.first?.playCount == 1)
    }

    @MainActor
    @Test func appContainerWiresArtworkColorExtractorAndRootTabViewAcrossPlayerStates() async throws {
        let authorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "TEST_YOUTUBE_API_KEY_VALUE"],
            bundleIdentifier: "com.musivibe.ios"
        )
        let modelContainer = try ModelContainerFactory.makeInMemory()
        let repository = SwiftDataLibraryRepository(modelContext: modelContainer.mainContext)
        let mockYouTube = AppContainerMockPlaybackEngine()
        let mockDirectAudio = AppContainerMockPlaybackEngine()
        let mockSession = AppContainerMockAudioSessionManager()
        let mockNowPlaying = AppContainerMockNowPlayingController()
        let coordinator = PlayerCoordinator(
            youTubeEngine: mockYouTube,
            directAudioEngine: mockDirectAudio,
            audioSessionManager: mockSession,
            nowPlayingController: mockNowPlaying,
            libraryRepository: repository
        )
        defer { coordinator.tearDown() }

        let customExtractor = ArtworkColorExtractor { _ in
            throw URLError(.notConnectedToInternet)
        }
        let container = AppContainer(
            authorizer: authorizer,
            modelContainer: modelContainer,
            libraryRepository: repository,
            playerCoordinator: coordinator,
            artworkColorExtractor: customExtractor
        )

        #expect(container.artworkColorExtractor === customExtractor)

        let defaultPalette = await container.artworkColorExtractor.palette(for: nil)
        #expect(defaultPalette == .defaultDark)

        let untrustedURL = try #require(URL(string: "http://evil.example.com/cover.jpg"))
        let rejectedPalette = await container.artworkColorExtractor.palette(for: untrustedURL)
        #expect(rejectedPalette == .defaultDark)

        // Idle RootTabView
        _ = RootTabView(container: container)

        // Active collapsed & expanded states
        let track = Track(
            id: "root-tab-track-1",
            title: "Night Drive",
            artistName: "MusiVibe",
            source: .youTube(videoID: "nightVid001")
        )
        container.playerCoordinator.play(track)
        #expect(container.playerCoordinator.hasActiveSession == true)
        #expect(container.playerCoordinator.isPlayerExpanded == false)
        _ = RootTabView(container: container)

        container.playerCoordinator.isPlayerExpanded = true
        #expect(container.playerCoordinator.isPlayerExpanded == true)
        _ = RootTabView(container: container)
    }

    @MainActor
    @Test func appContainerWiresDefaultAndInjectedDiscoverViewModel() async throws {
        let authorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "TEST_YOUTUBE_API_KEY_VALUE"],
            bundleIdentifier: "com.musivibe.ios"
        )
        let stubTrack = Track(
            id: "discover-container-track-1",
            title: "Trending Hit",
            artistName: "Trending Artist",
            source: .youTube(videoID: "trendVid001")
        )
        let mockService = MockMusicCatalogService(stubbedTracks: [stubTrack])
        let audiusStreamURL = try #require(URL(string: "https://api.audius.co/v1/tracks/aud-bg-1/stream"))
        let audiusStubTrack = Track(
            id: "audius:aud-bg-1",
            title: "Audius Trending",
            artistName: "Audius Creator",
            source: .directAudio(url: audiusStreamURL)
        )
        let mockAudiusService = MockAudiusCatalogService(stubbedTrending: [audiusStubTrack])

        let defaultContainer = AppContainer(
            authorizer: authorizer,
            catalogService: mockService,
            audiusService: mockAudiusService
        )
        defer {
            defaultContainer.discoverViewModel.tearDown()
            defaultContainer.playerCoordinator.tearDown()
        }

        #expect(defaultContainer.discoverViewModel.phase == .idle)
        #expect(defaultContainer.discoverViewModel.backgroundAudioPhase == .idle)
        #expect(defaultContainer.discoverViewModel.supportsBackgroundAudio == true)
        #expect(defaultContainer.discoverViewModel.moods == MoodCategory.defaults)
        await defaultContainer.discoverViewModel.refresh()
        #expect(defaultContainer.discoverViewModel.phase == .loaded)
        #expect(defaultContainer.discoverViewModel.trendingTracks == [stubTrack])
        #expect(defaultContainer.discoverViewModel.backgroundAudioPhase == .loaded)
        #expect(defaultContainer.discoverViewModel.backgroundAudioTracks == [audiusStubTrack])
        #expect(await mockService.trendingCallCount == 1)
        #expect(await mockAudiusService.trendingCallCount == 1)

        let injectedDiscoverViewModel = DiscoverViewModel(
            catalogService: mockService,
            regionCode: "US"
        )
        defer { injectedDiscoverViewModel.tearDown() }

        let injectedContainer = AppContainer(
            authorizer: authorizer,
            catalogService: mockService,
            discoverViewModel: injectedDiscoverViewModel
        )
        defer { injectedContainer.playerCoordinator.tearDown() }

        #expect(injectedContainer.discoverViewModel === injectedDiscoverViewModel)
        #expect(injectedContainer.discoverViewModel.regionCode == "US")
    }
}

@MainActor
private final class AppContainerHistoryReloadHook {
    var action: (@MainActor () -> Void)?
}

@MainActor
private final class AppContainerMockPlaybackEngine: PlaybackEngine {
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

    func emit(_ event: PlaybackEngineEvent) {
        continuation.yield(event)
    }
}

@MainActor
private final class AppContainerMockAudioSessionManager: AudioSessionManaging {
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
private final class AppContainerMockNowPlayingController: NowPlayingControlling {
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

private actor MockMusicCatalogService: MusicCatalogService {
    private(set) var trendingCallCount = 0
    private let stubbedTracks: [Track]

    init(stubbedTracks: [Track]) {
        self.stubbedTracks = stubbedTracks
    }

    func fetchTrendingTracks(regionCode: String) async throws(NetworkError) -> [Track] {
        trendingCallCount += 1
        return stubbedTracks
    }

    func fetchMoodTracks(mood: MoodCategory) async throws(NetworkError) -> [Track] {
        []
    }

    func search(query: String, scope: SearchScope, pageToken: String?) async throws(NetworkError) -> YouTubeSearchPage {
        YouTubeSearchPage()
    }

    func fetchArtistDetail(channelID: String) async throws(NetworkError) -> ArtistDetail {
        ArtistDetail(artist: Artist(id: channelID, name: "Mock"))
    }

    func fetchPlaylistTracks(playlistID: String) async throws(NetworkError) -> [Track] {
        []
    }
}

private actor MockAudiusCatalogService: AudiusCatalogService {
    private(set) var trendingCallCount = 0
    private(set) var searchCalls: [String] = []
    private let stubbedTrending: [Track]
    private let stubbedSearch: [Track]

    init(stubbedTrending: [Track] = [], stubbedSearch: [Track] = []) {
        self.stubbedTrending = stubbedTrending
        self.stubbedSearch = stubbedSearch
    }

    func fetchTrendingTracks(genre: String?) async throws(NetworkError) -> [Track] {
        trendingCallCount += 1
        return stubbedTrending
    }

    func searchTracks(query: String) async throws(NetworkError) -> [Track] {
        searchCalls.append(query)
        return stubbedSearch
    }
}
