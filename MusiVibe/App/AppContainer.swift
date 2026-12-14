import Observation
import SwiftData

/// Root dependency container coordinating tab navigation, API configuration, catalog access, local library, and playback state.
@MainActor
@Observable
final class AppContainer {
    var selectedTab: AppTab = .discover
    let authorizer: any APIRequestAuthorizer
    let catalogService: any MusicCatalogService
    let audiusService: any AudiusCatalogService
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

    init(
        authorizer: any APIRequestAuthorizer,
        catalogService: (any MusicCatalogService)? = nil,
        audiusService: (any AudiusCatalogService)? = nil,
        modelContainer: ModelContainer? = nil,
        libraryRepository: (any LibraryRepositoryProtocol)? = nil,
        discoverViewModel: DiscoverViewModel? = nil,
        musicSearchViewModel: MusicSearchViewModel? = nil,
        playerCoordinator: PlayerCoordinator? = nil,
        artworkColorExtractor: ArtworkColorExtractor? = nil
    ) {
        let resolvedCatalogService = catalogService ?? YouTubeAPIService(
            httpClient: URLSessionHTTPClient(authorizer: authorizer)
        )
        let resolvedAudiusService = audiusService ?? AudiusAPIService()
        let resolvedContainer = modelContainer
            ?? (try? ModelContainerFactory.makeInMemory())
            ?? ModelContainerFactory.makeLiveWithFallback()
        let resolvedRepository = libraryRepository
            ?? SwiftDataLibraryRepository(modelContext: resolvedContainer.mainContext)
        let resolvedLibraryViewModel = LibraryViewModel(repository: resolvedRepository)
        let resolvedDiscoverViewModel = discoverViewModel ?? DiscoverViewModel(
            catalogService: resolvedCatalogService,
            audiusService: resolvedAudiusService
        )
        let resolvedMusicSearchViewModel = musicSearchViewModel ?? MusicSearchViewModel(
            catalogService: resolvedCatalogService,
            libraryRepository: resolvedRepository,
            audiusService: resolvedAudiusService
        )
        let resolvedPlayerCoordinator = playerCoordinator ?? PlayerCoordinator(
            youTubeEngine: YouTubePlayerEngine(),
            directAudioEngine: AVPlayerAudioEngine(),
            audioSessionManager: AudioSessionManager(),
            nowPlayingController: NowPlayingController(),
            libraryRepository: resolvedRepository,
            onListeningHistoryUpdated: { [weak resolvedLibraryViewModel] in
                resolvedLibraryViewModel?.load()
            }
        )

        self.authorizer = authorizer
        self.catalogService = resolvedCatalogService
        self.audiusService = resolvedAudiusService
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
        if isAPIKeyConfigured {
            musicSearchViewModel.requestSearchFocus()
        }
    }
}
