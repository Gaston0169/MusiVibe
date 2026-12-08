import Observation

/// Root dependency container coordinating tab navigation and API configuration state.
@MainActor
@Observable
final class AppContainer {
    var selectedTab: AppTab = .discover
    let authorizer: any APIRequestAuthorizer

    var isAPIKeyConfigured: Bool {
        authorizer.isConfigured
    }

    init(authorizer: any APIRequestAuthorizer) {
        self.authorizer = authorizer
    }

    static func live() -> AppContainer {
        AppContainer(authorizer: SecretsConfigAuthorizer.mainBundle())
    }

    func openQuickSearch() {
        selectedTab = .music
    }
}
