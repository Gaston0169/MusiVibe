import Foundation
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

        _ = RootTabView(container: container)

        container.openQuickSearch()
        #expect(container.selectedTab == .music)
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
