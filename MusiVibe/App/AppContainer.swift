import Observation
import SwiftData

/// Root dependency container coordinating tab navigation, API configuration, catalog access, and local library state.
@MainActor
@Observable
final class AppContainer {
    var selectedTab: AppTab = .discover
    let authorizer: any APIRequestAuthorizer
    let catalogService: any MusicCatalogService
    let modelContainer: ModelContainer
    let libraryRepository: any LibraryRepositoryProtocol
    let libraryViewModel: LibraryViewModel

    var isAPIKeyConfigured: Bool {
        authorizer.isConfigured
    }

    init(
        authorizer: any APIRequestAuthorizer,
        catalogService: (any MusicCatalogService)? = nil,
        modelContainer: ModelContainer? = nil,
        libraryRepository: (any LibraryRepositoryProtocol)? = nil
    ) {
        let resolvedContainer = modelContainer
            ?? (try? ModelContainerFactory.makeInMemory())
            ?? ModelContainerFactory.makeLiveWithFallback()
        let resolvedRepository = libraryRepository
            ?? SwiftDataLibraryRepository(modelContext: resolvedContainer.mainContext)
        let resolvedLibraryViewModel = LibraryViewModel(repository: resolvedRepository)

        self.authorizer = authorizer
        self.catalogService = catalogService ?? YouTubeAPIService(
            httpClient: URLSessionHTTPClient(authorizer: authorizer)
        )
        self.modelContainer = resolvedContainer
        self.libraryRepository = resolvedRepository
        self.libraryViewModel = resolvedLibraryViewModel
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
    }
}
