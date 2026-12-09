import Observation

/// Root dependency container coordinating tab navigation, API configuration, and catalog access.
@MainActor
@Observable
final class AppContainer {
    var selectedTab: AppTab = .discover
    let authorizer: any APIRequestAuthorizer
    let catalogService: any MusicCatalogService

    var isAPIKeyConfigured: Bool {
        authorizer.isConfigured
    }

    init(
        authorizer: any APIRequestAuthorizer,
        catalogService: (any MusicCatalogService)? = nil
    ) {
        self.authorizer = authorizer
        self.catalogService = catalogService ?? YouTubeAPIService(
            httpClient: URLSessionHTTPClient(authorizer: authorizer)
        )
    }

    static func live() -> AppContainer {
        AppContainer(authorizer: SecretsConfigAuthorizer.mainBundle())
    }

    func openQuickSearch() {
        selectedTab = .music
    }
}
