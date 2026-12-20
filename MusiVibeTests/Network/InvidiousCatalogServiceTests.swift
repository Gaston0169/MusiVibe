import Foundation
import Testing
@testable import MusiVibe

@Suite("InvidiousCatalogServiceTests")
struct InvidiousCatalogServiceTests {
    private static func makeCacheDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusiVibe-InvidiousCatalogTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func makeJSONResponse(_ json: String, statusCode: Int = 200) -> HTTPResponse {
        HTTPResponse(data: Data(json.utf8), statusCode: statusCode)
    }

    private static func makeSeedInstances() throws -> [InvidiousInstance] {
        let primary = try InvidiousEndpoint.normalizedBaseURL("https://primary.invidious.example")
        let backup = try InvidiousEndpoint.normalizedBaseURL("https://backup.invidious.example")
        return [
            InvidiousInstance(name: "primary", baseURL: primary, region: "FR"),
            InvidiousInstance(name: "backup", baseURL: backup, region: "DE")
        ]
    }

    @Test func trendingMoodSearchArtistAndPlaylistDecodeFixturesAndCacheCorrectly() async throws {
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let clock = TestClock()
        let cache = APICache(directoryURL: cacheDir, maxMemoryEntries: 50, timeProvider: clock)
        let registry = InvidiousInstanceRegistry(seedInstances: try Self.makeSeedInstances(), timeProvider: clock)
        let client = MockInvidiousHTTPClient()

        let trendingJSON = #"""
        [
          {
            "title": "Night &amp; Lights",
            "videoId": "vidTrend001",
            "author": "Pulse &amp; Wave",
            "authorId": "UC_pulse",
            "lengthSeconds": 215,
            "videoThumbnails": [
              { "quality": "sddefault", "url": "/vi/vidTrend001/sddefault.jpg", "width": 640, "height": 480 }
            ]
          }
        ]
        """#

        let searchJSON = #"""
        [
          {
            "type": "video",
            "title": "One More Time",
            "videoId": "vidSearch01",
            "author": "Daft Punk",
            "authorId": "UC_daft",
            "lengthSeconds": 320,
            "videoThumbnails": [
              { "quality": "high", "url": "https://primary.invidious.example/vi/vidSearch01/hqdefault.jpg", "width": 480, "height": 360 }
            ]
          },
          {
            "type": "channel",
            "author": "Daft Punk",
            "authorId": "UC_daft",
            "description": "French electronic duo",
            "subCount": 5200000,
            "authorThumbnails": [
              { "url": "//yt3.ggpht.com/daft_avatar.jpg", "width": 176, "height": 176 }
            ]
          },
          {
            "type": "playlist",
            "title": "Discovery Album",
            "playlistId": "PL_discovery",
            "author": "Daft Punk",
            "videoCount": 14,
            "playlistThumbnail": "/vi/vidSearch01/hqdefault.jpg"
          }
        ]
        """#

        let channelJSON = #"""
        {
          "author": "Daft Punk",
          "authorId": "UC_daft",
          "description": "Official channel",
          "subCount": 5200000,
          "authorThumbnails": [
            { "url": "//yt3.ggpht.com/daft_avatar.jpg", "width": 176, "height": 176 }
          ],
          "authorBanners": [
            { "url": "https://lh3.googleusercontent.com/daft_banner.jpg", "width": 1060, "height": 175 }
          ],
          "latestVideos": [
            { "title": "Track Low Views", "videoId": "vidLow00001", "viewCount": 1000, "lengthSeconds": 180 },
            { "title": "Track Top Hit", "videoId": "vidTop00001", "viewCount": 950000, "lengthSeconds": 240 }
          ]
        }
        """#

        let playlistJSON = #"""
        {
          "playlistId": "PL_discovery",
          "title": "Discovery Album",
          "author": "Daft Punk",
          "videos": [
            { "title": "Aerodynamic", "videoId": "vidAero0001", "author": "Daft Punk", "lengthSeconds": 212 },
            { "title": "Aerodynamic Duplicate", "videoId": "vidAero0001", "author": "Daft Punk", "lengthSeconds": 212 },
            { "title": "Digital Love", "videoId": "vidDigi0002", "author": "Daft Punk", "lengthSeconds": 301 }
          ]
        }
        """#

        await client.enqueue(
            .success(Self.makeJSONResponse(trendingJSON)),
            .success(Self.makeJSONResponse(searchJSON)),
            .success(Self.makeJSONResponse(channelJSON)),
            .failure(.httpStatus(code: 404, message: "Not Found")), // best-effort channel playlists failure
            .success(Self.makeJSONResponse(playlistJSON))
        )

        let service = InvidiousCatalogService(
            httpClient: client,
            instanceRegistry: registry,
            cache: cache
        )

        let trending = try await service.fetchTrendingTracks(regionCode: "FR")
        #expect(trending.count == 1)
        #expect(trending[0].id == "vidTrend001")
        #expect(trending[0].title == "Night & Lights")
        #expect(trending[0].artistName == "Pulse & Wave")
        #expect(trending[0].durationSeconds == 215)
        #expect(trending[0].artworkURL?.absoluteString == "https://i.ytimg.com/vi/vidTrend001/sddefault.jpg")

        // Cached hit within 6 hours -> no extra HTTP call
        clock.advance(by: 3600)
        let cachedTrending = try await service.fetchTrendingTracks(regionCode: "FR")
        #expect(cachedTrending == trending)
        #expect(await client.requestCount() == 1)

        let searchPage = try await service.search(query: "Daft Punk", scope: .all, pageToken: nil)
        #expect(searchPage.tracks.map(\.id) == ["vidSearch01"])
        #expect(searchPage.tracks[0].artworkURL?.absoluteString == "https://i.ytimg.com/vi/vidSearch01/hqdefault.jpg")
        #expect(searchPage.artists.map(\.id) == ["UC_daft"])
        #expect(searchPage.artists[0].avatarURL?.absoluteString == "https://yt3.ggpht.com/daft_avatar.jpg")
        #expect(searchPage.playlists.map(\.id) == ["PL_discovery"])
        #expect(searchPage.playlists[0].trackCount == 14)
        #expect(searchPage.nextPageToken == "2")

        let artistDetail = try await service.fetchArtistDetail(channelID: "UC_daft")
        #expect(artistDetail.artist.name == "Daft Punk")
        #expect(artistDetail.artist.bannerURL?.absoluteString == "https://lh3.googleusercontent.com/daft_banner.jpg")
        #expect(artistDetail.topTracks.map(\.id) == ["vidTop00001", "vidLow00001"])
        #expect(artistDetail.playlists.isEmpty)

        let playlistTracks = try await service.fetchPlaylistTracks(playlistID: "PL_discovery")
        #expect(playlistTracks.map(\.id) == ["vidAero0001", "vidDigi0002"])
    }

    @Test func instanceFailoverRotatesAwayFromFailingInstanceAndPinsHealthyBackup() async throws {
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let clock = TestClock()
        let cache = APICache(directoryURL: cacheDir, maxMemoryEntries: 50, timeProvider: clock)
        let registry = InvidiousInstanceRegistry(seedInstances: try Self.makeSeedInstances(), timeProvider: clock)
        let client = MockInvidiousHTTPClient()

        let okTrendingJSON = #"""
        [
          { "title": "Backup Hit", "videoId": "vidBackup01", "author": "Backup Artist", "lengthSeconds": 190 }
        ]
        """#

        await client.enqueue(
            .failure(.httpStatus(code: 503, message: "Service Unavailable")),
            .success(Self.makeJSONResponse(okTrendingJSON)),
            .success(Self.makeJSONResponse(okTrendingJSON))
        )

        let service = InvidiousCatalogService(
            httpClient: client,
            instanceRegistry: registry,
            cache: cache
        )

        let first = try await service.fetchTrendingTracks(regionCode: "FR")
        #expect(first.map(\.id) == ["vidBackup01"])

        let recordedRequests = await client.requests()
        #expect(recordedRequests.count == 2)
        #expect(recordedRequests[0].url?.host(percentEncoded: false) == "primary.invidious.example")
        #expect(recordedRequests[1].url?.host(percentEncoded: false) == "backup.invidious.example")

        // Next distinct request should immediately target the pinned healthy backup instance.
        let second = try await service.fetchTrendingTracks(regionCode: "US")
        #expect(second.map(\.id) == ["vidBackup01"])
        let allRequests = await client.requests()
        #expect(allRequests.count == 3)
        #expect(allRequests[2].url?.host(percentEncoded: false) == "backup.invidious.example")
    }

    @Test func fallbackMusicCatalogServicePrioritizesYouTubeWhenConfiguredAndFallsBackOnMissingKeyOrQuota() async throws {
        let ytTrack = Track(
            id: "yt001",
            title: "YouTube Primary Track",
            artistName: "Primary Artist",
            source: .youTube(videoID: "yt001")
        )
        let invTrack = Track(
            id: "inv001",
            title: "Invidious Fallback Track",
            artistName: "Fallback Artist",
            source: .youTube(videoID: "inv001")
        )

        // 1. API key configured & primary succeeds -> uses YouTube, never touches Invidious.
        let primaryOK = StubCatalogService(trendingResult: .success([ytTrack]))
        let fallbackUnused = StubCatalogService(trendingResult: .success([invTrack]))
        let configuredHybrid = FallbackMusicCatalogService(
            primary: primaryOK,
            fallback: fallbackUnused,
            isPrimaryEnabled: { true }
        )
        let primaryResult = try await configuredHybrid.fetchTrendingTracks(regionCode: "FR")
        #expect(primaryResult == [ytTrack])
        #expect(await primaryOK.callCount == 1)
        #expect(await fallbackUnused.callCount == 0)

        // 2. API key missing (`isPrimaryEnabled == false`) -> skips primary completely and uses Invidious.
        let primarySkipped = StubCatalogService(trendingResult: .failure(.security(.missingAPIKey)))
        let fallbackActive = StubCatalogService(trendingResult: .success([invTrack]))
        let unconfiguredHybrid = FallbackMusicCatalogService(
            primary: primarySkipped,
            fallback: fallbackActive,
            isPrimaryEnabled: { false }
        )
        let unconfiguredResult = try await unconfiguredHybrid.fetchTrendingTracks(regionCode: "FR")
        #expect(unconfiguredResult == [invTrack])
        #expect(await primarySkipped.callCount == 0)
        #expect(await fallbackActive.callCount == 1)

        // 3. API key configured, primary hits quotaExceeded mid-search with opaque Google pageToken -> falls back cleanly with nil pageToken.
        let primaryQuota = StubCatalogService(searchResult: .failure(.quotaExceeded))
        let fallbackSearch = StubCatalogService(
            searchResult: .success(YouTubeSearchPage(tracks: [invTrack], nextPageToken: "2"))
        )
        let quotaHybrid = FallbackMusicCatalogService(
            primary: primaryQuota,
            fallback: fallbackSearch,
            isPrimaryEnabled: { true }
        )
        let searchResult = try await quotaHybrid.search(query: "Daft Punk", scope: .all, pageToken: "CAoQAA")
        #expect(searchResult.tracks == [invTrack])
        #expect(await primaryQuota.callCount == 1)
        #expect(await fallbackSearch.callCount == 1)
        #expect(await fallbackSearch.lastSearchPageToken == nil)

        // 4. Primary throws non-fallback error (.offline) -> propagates without hitting fallback.
        let primaryOffline = StubCatalogService(trendingResult: .failure(.offline))
        let fallbackNotCalled = StubCatalogService(trendingResult: .success([invTrack]))
        let offlineHybrid = FallbackMusicCatalogService(
            primary: primaryOffline,
            fallback: fallbackNotCalled,
            isPrimaryEnabled: { true }
        )
        await #expect(throws: NetworkError.offline) {
            _ = try await offlineHybrid.fetchTrendingTracks(regionCode: "FR")
        }
        #expect(await fallbackNotCalled.callCount == 0)
    }

    @Test func instanceRegistryRefreshesDirectoryAndProbesWorkingInstance() async throws {
        let clock = TestClock()
        let seedURL = try InvidiousEndpoint.normalizedBaseURL("https://broken.invidious.example")
        let registry = InvidiousInstanceRegistry(
            seedInstances: [InvidiousInstance(name: "broken", baseURL: seedURL, region: "US")],
            timeProvider: clock
        )
        let client = MockInvidiousHTTPClient()

        let directoryJSON = #"""
        [
          ["healthy.invidious.example", { "type": "https", "uri": "https://healthy.invidious.example", "api": true, "region": "FR" }]
        ]
        """#
        let okTrendingJSON = #"""
        [
          { "title": "Probe OK", "videoId": "vidProbe001", "author": "Artist", "lengthSeconds": 120 }
        ]
        """#

        await client.enqueue(
            .success(Self.makeJSONResponse(directoryJSON)),
            .failure(.timeout),
            .success(Self.makeJSONResponse(okTrendingJSON))
        )

        let added = await registry.refreshDirectoryIfNeeded(using: client)
        #expect(added == 1)
        #expect(await registry.registeredInstances().count == 2)

        // Second refresh within TTL is a no-op.
        let skipped = await registry.refreshDirectoryIfNeeded(using: client)
        #expect(skipped == 0)

        let selected = await registry.probeAndSelectWorkingInstance(using: client)
        #expect(selected?.absoluteString == "https://healthy.invidious.example")
    }
}

private actor MockInvidiousHTTPClient: HTTPClientProtocol {
    private var queuedResults: [Result<HTTPResponse, NetworkError>] = []
    private var recordedRequests: [URLRequest] = []

    func enqueue(_ results: Result<HTTPResponse, NetworkError>...) {
        queuedResults.append(contentsOf: results)
    }

    func send(_ request: URLRequest) async throws(NetworkError) -> HTTPResponse {
        recordedRequests.append(request)
        guard !queuedResults.isEmpty else {
            throw .invalidResponse
        }
        let next = queuedResults.removeFirst()
        switch next {
        case .success(let response):
            return response
        case .failure(let error):
            throw error
        }
    }

    func requestCount() -> Int {
        recordedRequests.count
    }

    func requests() -> [URLRequest] {
        recordedRequests
    }
}

private actor StubCatalogService: MusicCatalogService {
    private(set) var callCount: Int = 0
    private(set) var lastSearchPageToken: String? = "UNSET"

    private let trendingResult: Result<[Track], NetworkError>
    private let searchResult: Result<YouTubeSearchPage, NetworkError>

    init(
        trendingResult: Result<[Track], NetworkError> = .success([]),
        searchResult: Result<YouTubeSearchPage, NetworkError> = .success(YouTubeSearchPage())
    ) {
        self.trendingResult = trendingResult
        self.searchResult = searchResult
    }

    func fetchTrendingTracks(regionCode: String) async throws(NetworkError) -> [Track] {
        callCount += 1
        switch trendingResult {
        case .success(let tracks):
            return tracks
        case .failure(let error):
            throw error
        }
    }

    func fetchMoodTracks(mood: MoodCategory) async throws(NetworkError) -> [Track] {
        callCount += 1
        switch trendingResult {
        case .success(let tracks):
            return tracks
        case .failure(let error):
            throw error
        }
    }

    func search(query: String, scope: SearchScope, pageToken: String?) async throws(NetworkError) -> YouTubeSearchPage {
        callCount += 1
        lastSearchPageToken = pageToken
        switch searchResult {
        case .success(let page):
            return page
        case .failure(let error):
            throw error
        }
    }

    func fetchArtistDetail(channelID: String) async throws(NetworkError) -> ArtistDetail {
        callCount += 1
        return ArtistDetail(artist: Artist(id: channelID, name: "Stub"))
    }

    func fetchPlaylistTracks(playlistID: String) async throws(NetworkError) -> [Track] {
        callCount += 1
        switch trendingResult {
        case .success(let tracks):
            return tracks
        case .failure(let error):
            throw error
        }
    }
}
