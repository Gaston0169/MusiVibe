import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import MusiVibe

@Suite("MusicSearchViewsTests")
@MainActor
struct MusicSearchViewsTests {
    @Test func searchArtistAndYouTubePlaylistViewsConstructCleanly() throws {
        let modelContainer = try ModelContainerFactory.makeInMemory()
        let repository = SwiftDataLibraryRepository(modelContext: modelContainer.mainContext)
        let catalog = StubSearchViewsCatalogService()
        let searchViewModel = MusicSearchViewModel(
            catalogService: catalog,
            libraryRepository: repository,
            debounceDuration: .zero
        )
        defer { searchViewModel.tearDown() }

        let coordinator = PlayerCoordinator(
            youTubeEngine: StubSearchViewsEngine(),
            directAudioEngine: StubSearchViewsEngine(),
            audioSessionManager: StubSearchViewsSession(),
            nowPlayingController: StubSearchViewsNowPlaying(),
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
            musicSearchViewModel: searchViewModel,
            playerCoordinator: coordinator
        )

        #expect(container.musicSearchViewModel === searchViewModel)

        let artist = Artist(
            id: "UC_views_test",
            name: "Daft Punk",
            description: "French electronic duo.",
            avatarURL: URL(string: "https://yt3.googleusercontent.com/avatar.jpg"),
            bannerURL: URL(string: "https://lh3.googleusercontent.com/banner.jpg"),
            subscriberCount: 4_200_000,
            uploadsPlaylistID: "UU_views_test"
        )
        let playlist = MusicPlaylist(
            id: "PL_views_test",
            title: "Discovery Essentials",
            subtitle: "Daft Punk",
            artworkURL: URL(string: "https://i.ytimg.com/vi/abc12345678/hqdefault.jpg"),
            trackCount: 14,
            origin: .youTube(playlistID: "PL_views_test")
        )

        _ = MusicSearchView(
            viewModel: container.musicSearchViewModel,
            libraryViewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator,
            catalogService: container.catalogService
        )
        _ = ArtistDetailView(
            artist: artist,
            catalogService: container.catalogService,
            libraryViewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator
        )
        _ = YouTubePlaylistDetailView(
            playlist: playlist,
            catalogService: container.catalogService,
            libraryViewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator
        )
        _ = RootTabView(container: container)
    }

    @Test func musicSearchViewConstructsCleanlyWithAudiusProviderEnabled() async throws {
        let modelContainer = try ModelContainerFactory.makeInMemory()
        let repository = SwiftDataLibraryRepository(modelContext: modelContainer.mainContext)
        let catalog = StubSearchViewsCatalogService()
        let streamURL = try #require(URL(string: "https://api.audius.co/v1/tracks/audSearch1/stream"))
        let audiusTrack = Track(
            id: "audius:audSearch1",
            title: "Midnight Pulse",
            artistName: "Audius Synth",
            durationSeconds: 205,
            source: .directAudio(url: streamURL)
        )
        let audius = StubSearchViewsAudiusService(result: .success([audiusTrack]))

        let searchViewModel = MusicSearchViewModel(
            catalogService: catalog,
            libraryRepository: repository,
            audiusService: audius,
            debounceDuration: .zero
        )
        defer { searchViewModel.tearDown() }

        let coordinator = PlayerCoordinator(
            youTubeEngine: StubSearchViewsEngine(),
            directAudioEngine: StubSearchViewsEngine(),
            audioSessionManager: StubSearchViewsSession(),
            nowPlayingController: StubSearchViewsNowPlaying(),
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
            audiusService: audius,
            modelContainer: modelContainer,
            libraryRepository: repository,
            musicSearchViewModel: searchViewModel,
            playerCoordinator: coordinator
        )

        #expect(searchViewModel.supportsAudiusSearch == true)
        #expect(searchViewModel.selectedProvider == .youTube)

        _ = MusicSearchView(
            viewModel: searchViewModel,
            libraryViewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator,
            catalogService: container.catalogService
        )

        searchViewModel.selectedProvider = .audius
        searchViewModel.queryText = "Midnight"
        searchViewModel.submitSearch()

        for _ in 0..<200 {
            if searchViewModel.phase == .loaded {
                break
            }
            try? await Task.sleep(for: .milliseconds(5))
        }

        #expect(searchViewModel.phase == .loaded)
        #expect(searchViewModel.displayedTracks == [audiusTrack])

        _ = MusicSearchView(
            viewModel: searchViewModel,
            libraryViewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator,
            catalogService: container.catalogService
        )
    }
}

private actor StubSearchViewsAudiusService: AudiusCatalogService {
    private let result: Result<[Track], NetworkError>

    init(result: Result<[Track], NetworkError>) {
        self.result = result
    }

    func fetchTrendingTracks(genre: String?) async throws(NetworkError) -> [Track] {
        []
    }

    func searchTracks(query: String) async throws(NetworkError) -> [Track] {
        switch result {
        case .success(let tracks):
            return tracks
        case .failure(let error):
            throw error
        }
    }
}

private actor StubSearchViewsCatalogService: MusicCatalogService {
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
        YouTubeSearchPage()
    }

    func fetchArtistDetail(channelID: String) async throws(NetworkError) -> ArtistDetail {
        ArtistDetail(artist: Artist(id: channelID, name: "Stub Artist"))
    }

    func fetchPlaylistTracks(playlistID: String) async throws(NetworkError) -> [Track] {
        []
    }
}

@MainActor
private final class StubSearchViewsEngine: PlaybackEngine {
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
private final class StubSearchViewsSession: AudioSessionManaging {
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
private final class StubSearchViewsNowPlaying: NowPlayingControlling {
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
