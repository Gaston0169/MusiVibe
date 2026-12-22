import Observation
import SwiftData

/// Root dependency container coordinating tab navigation, API configuration, catalog access, local library, and playback state.
@MainActor
@Observable
final class AppContainer {
    var selectedTab: AppTab = .home
    let authorizer: any APIRequestAuthorizer
    let catalogService: any MusicCatalogService
    let modelContainer: ModelContainer
    let libraryRepository: any LibraryRepositoryProtocol
    let libraryViewModel: LibraryViewModel
    let discoverViewModel: DiscoverViewModel
    let musicSearchViewModel: MusicSearchViewModel
    let playerCoordinator: PlayerCoordinator
    let artworkColorExtractor: ArtworkColorExtractor

    var isAPIKeyConfigured: Bool {
        authorizer.isConfigured
    }

    var isCatalogAvailable: Bool {
        true
    }

    init(
        authorizer: any APIRequestAuthorizer,
        catalogService: (any MusicCatalogService)? = nil,
        streamResolver: (any YouTubeAudioStreamResolving)? = nil,
        modelContainer: ModelContainer? = nil,
        libraryRepository: (any LibraryRepositoryProtocol)? = nil,
        discoverViewModel: DiscoverViewModel? = nil,
        musicSearchViewModel: MusicSearchViewModel? = nil,
        playerCoordinator: PlayerCoordinator? = nil,
        artworkColorExtractor: ArtworkColorExtractor? = nil
    ) {
        let invidiousRegistry = InvidiousInstanceRegistry()
        let invidiousHTTPClient = InvidiousHTTPClient()
        let resolvedCatalogService: any MusicCatalogService
        if let catalogService {
            resolvedCatalogService = catalogService
        } else {
            let primaryYouTubeService = YouTubeAPIService(
                httpClient: URLSessionHTTPClient(authorizer: authorizer)
            )
            let fallbackInvidiousService = InvidiousCatalogService(
                httpClient: invidiousHTTPClient,
                instanceRegistry: invidiousRegistry
            )
            resolvedCatalogService = FallbackMusicCatalogService(
                primary: primaryYouTubeService,
                fallback: fallbackInvidiousService,
                isPrimaryEnabled: { authorizer.isConfigured }
            )
        }
        let resolvedStreamResolver = streamResolver ?? CompositeYouTubeAudioStreamResolver(
            primary: OnDeviceYouTubeStreamResolver(),
            fallback: InvidiousAudioStreamResolver(
                httpClient: invidiousHTTPClient,
                instanceRegistry: invidiousRegistry,
                maxInstanceAttempts: 1,
                requestTimeout: 5
            )
        )
        let resolvedContainer = modelContainer
            ?? (try? ModelContainerFactory.makeInMemory())
            ?? ModelContainerFactory.makeLiveWithFallback()
        let resolvedRepository = libraryRepository
            ?? SwiftDataLibraryRepository(modelContext: resolvedContainer.mainContext)
        let resolvedLibraryViewModel = LibraryViewModel(repository: resolvedRepository)
        let resolvedDiscoverViewModel = discoverViewModel ?? DiscoverViewModel(
            catalogService: resolvedCatalogService
        )
        let resolvedMusicSearchViewModel = musicSearchViewModel ?? MusicSearchViewModel(
            catalogService: resolvedCatalogService,
            libraryRepository: resolvedRepository
        )
        let resolvedPlayerCoordinator = playerCoordinator ?? PlayerCoordinator(
            youTubeEngine: YouTubePlayerEngine(),
            directAudioEngine: AVPlayerAudioEngine(),
            audioSessionManager: AudioSessionManager(),
            nowPlayingController: NowPlayingController(),
            libraryRepository: resolvedRepository,
            streamResolver: resolvedStreamResolver,
            onListeningHistoryUpdated: { [weak resolvedLibraryViewModel] in
                resolvedLibraryViewModel?.load()
            }
        )

        self.authorizer = authorizer
        self.catalogService = resolvedCatalogService
        self.modelContainer = resolvedContainer
        self.libraryRepository = resolvedRepository
        self.libraryViewModel = resolvedLibraryViewModel
        self.discoverViewModel = resolvedDiscoverViewModel
        self.musicSearchViewModel = resolvedMusicSearchViewModel
        self.playerCoordinator = resolvedPlayerCoordinator
        self.artworkColorExtractor = artworkColorExtractor ?? ArtworkColorExtractor()
        self.libraryViewModel.load()
    }

    static func live() -> AppContainer {
        AppContainer(
            authorizer: SecretsConfigAuthorizer.mainBundle(),
            modelContainer: ModelContainerFactory.makeLiveWithFallback()
        )
    }

    func openQuickSearch() {
        selectedTab = .music
        if isCatalogAvailable {
            musicSearchViewModel.requestSearchFocus()
        }
    }

    func openSearch(for query: String) {
        selectedTab = .music
        guard isCatalogAvailable else { return }
        musicSearchViewModel.queryText = query
        musicSearchViewModel.submitSearch()
    }
}
