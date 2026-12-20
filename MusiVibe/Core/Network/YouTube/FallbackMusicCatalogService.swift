import Foundation

/// Hybrid `MusicCatalogService` prioritizing `primary` (YouTube Data API v3) when configured,
/// and falling back automatically to `fallback` (Invidious) when credentials are missing or quota is exceeded.
actor FallbackMusicCatalogService: MusicCatalogService {
    private let primary: any MusicCatalogService
    private let fallback: any MusicCatalogService
    private let isPrimaryEnabled: @Sendable () -> Bool

    init(
        primary: any MusicCatalogService,
        fallback: any MusicCatalogService,
        isPrimaryEnabled: @escaping @Sendable () -> Bool
    ) {
        self.primary = primary
        self.fallback = fallback
        self.isPrimaryEnabled = isPrimaryEnabled
    }

    /// Returns `true` for errors that warrant transparently switching from YouTube Data API v3 to Invidious.
    static func shouldFallback(for error: NetworkError) -> Bool {
        switch error {
        case .security(.missingAPIKey),
             .security(.missingBundleIdentifier),
             .quotaExceeded:
            return true
        case .security,
             .offline,
             .timeout,
             .cancelled,
             .rateLimited,
             .httpStatus,
             .invalidResponse,
             .decodingFailed:
            return false
        }
    }

    func fetchTrendingTracks(regionCode: String) async throws(NetworkError) -> [Track] {
        let primaryService = primary
        let fallbackService = fallback
        return try await executeWithFallback(
            primaryOperation: { () async throws(NetworkError) -> [Track] in
                try await primaryService.fetchTrendingTracks(regionCode: regionCode)
            },
            fallbackOperation: { () async throws(NetworkError) -> [Track] in
                try await fallbackService.fetchTrendingTracks(regionCode: regionCode)
            }
        )
    }

    func fetchMoodTracks(mood: MoodCategory) async throws(NetworkError) -> [Track] {
        let primaryService = primary
        let fallbackService = fallback
        return try await executeWithFallback(
            primaryOperation: { () async throws(NetworkError) -> [Track] in
                try await primaryService.fetchMoodTracks(mood: mood)
            },
            fallbackOperation: { () async throws(NetworkError) -> [Track] in
                try await fallbackService.fetchMoodTracks(mood: mood)
            }
        )
    }

    func search(
        query: String,
        scope: SearchScope,
        pageToken: String?
    ) async throws(NetworkError) -> YouTubeSearchPage {
        let primaryService = primary
        let fallbackService = fallback
        let fallbackPageToken = InvidiousEndpoint.isNumericPageToken(pageToken) ? pageToken : nil
        return try await executeWithFallback(
            primaryOperation: { () async throws(NetworkError) -> YouTubeSearchPage in
                try await primaryService.search(query: query, scope: scope, pageToken: pageToken)
            },
            fallbackOperation: { () async throws(NetworkError) -> YouTubeSearchPage in
                try await fallbackService.search(query: query, scope: scope, pageToken: fallbackPageToken)
            }
        )
    }

    func fetchArtistDetail(channelID: String) async throws(NetworkError) -> ArtistDetail {
        let primaryService = primary
        let fallbackService = fallback
        return try await executeWithFallback(
            primaryOperation: { () async throws(NetworkError) -> ArtistDetail in
                try await primaryService.fetchArtistDetail(channelID: channelID)
            },
            fallbackOperation: { () async throws(NetworkError) -> ArtistDetail in
                try await fallbackService.fetchArtistDetail(channelID: channelID)
            }
        )
    }

    func fetchPlaylistTracks(playlistID: String) async throws(NetworkError) -> [Track] {
        let primaryService = primary
        let fallbackService = fallback
        return try await executeWithFallback(
            primaryOperation: { () async throws(NetworkError) -> [Track] in
                try await primaryService.fetchPlaylistTracks(playlistID: playlistID)
            },
            fallbackOperation: { () async throws(NetworkError) -> [Track] in
                try await fallbackService.fetchPlaylistTracks(playlistID: playlistID)
            }
        )
    }

    private func executeWithFallback<Value: Sendable>(
        primaryOperation: () async throws(NetworkError) -> Value,
        fallbackOperation: () async throws(NetworkError) -> Value
    ) async throws(NetworkError) -> Value {
        guard isPrimaryEnabled() else {
            return try await fallbackOperation()
        }

        do throws(NetworkError) {
            return try await primaryOperation()
        } catch {
            guard Self.shouldFallback(for: error) else {
                throw error
            }
            return try await fallbackOperation()
        }
    }
}
