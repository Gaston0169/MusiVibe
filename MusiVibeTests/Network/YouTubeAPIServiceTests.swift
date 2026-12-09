import Foundation
import Testing
@testable import MusiVibe

@Suite("YouTubeAPIServiceTests")
struct YouTubeAPIServiceTests {
    private static func makeCacheDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusiVibe-YouTubeAPIServiceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func makeJSONResponse(_ json: String, statusCode: Int = 200) -> HTTPResponse {
        HTTPResponse(data: Data(json.utf8), statusCode: statusCode)
    }

    private static func queryMap(for request: URLRequest) throws -> [String: String] {
        let url = try #require(request.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        var map: [String: String] = [:]
        for item in components.queryItems ?? [] {
            map[item.name] = item.value ?? ""
        }
        return map
    }

    @Test func fetchTrendingTracksFiltersNonEmbeddableFirstAndCaches6Hours() async throws {
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let clock = TestClock()
        let cache = APICache(directoryURL: cacheDir, maxMemoryEntries: 50, timeProvider: clock)
        let client = MockHTTPClient()

        let mixedTrendingJSON = #"""
        {
          "items": [
            {
              "id": "v1",
              "snippet": {
                "title": "Song &amp; One",
                "channelTitle": "Artist &amp; Co",
                "channelId": "UC_1",
                "thumbnails": {
                  "high": { "url": "https://i.ytimg.com/vi/v1/hqdefault.jpg" }
                }
              },
              "contentDetails": { "duration": "PT3M10S" },
              "status": { "embeddable": true }
            },
            {
              "id": "v2",
              "snippet": {
                "title": "Blocked Track",
                "channelTitle": "Blocked Artist",
                "channelId": "UC_2"
              },
              "contentDetails": { "duration": "PT4M00S" },
              "status": { "embeddable": false }
            },
            {
              "id": "v3",
              "snippet": {
                "title": "Song &#39;Three&#39;",
                "channelTitle": "Artist Three",
                "channelId": "UC_3"
              },
              "contentDetails": { "duration": "PT2M30S" },
              "status": { "embeddable": true }
            }
          ]
        }
        """#

        let allBlockedTrendingJSON = #"""
        {
          "items": [
            {
              "id": "b1",
              "snippet": {
                "title": "Fallback One",
                "channelTitle": "Label A"
              },
              "contentDetails": { "duration": "PT2M00S" },
              "status": { "embeddable": false }
            },
            {
              "id": "b2",
              "snippet": {
                "title": "Fallback Two",
                "channelTitle": "Label B"
              },
              "contentDetails": { "duration": "PT3M00S" },
              "status": { "embeddable": false }
            }
          ]
        }
        """#

        await client.enqueue(
            .success(Self.makeJSONResponse(mixedTrendingJSON)),
            .success(Self.makeJSONResponse(mixedTrendingJSON)),
            .success(Self.makeJSONResponse(allBlockedTrendingJSON))
        )

        let service = YouTubeAPIService(httpClient: client, cache: cache)

        let first = try await service.fetchTrendingTracks(regionCode: "fr")
        #expect(first.map(\.id) == ["v1", "v3"])
        #expect(first[0].title == "Song & One")
        #expect(first[0].artistName == "Artist & Co")
        #expect(first[0].durationSeconds == 190)
        #expect(first[0].isEmbeddable == true)
        #expect(first[1].title == "Song 'Three'")
        #expect(first[1].isEmbeddable == true)
        #expect(await client.requestCount() == 1)

        let requestsAfterFirst = await client.requests()
        #expect(requestsAfterFirst[0].url?.path(percentEncoded: false) == "/youtube/v3/videos")
        let params = try Self.queryMap(for: requestsAfterFirst[0])
        #expect(params["chart"] == "mostPopular")
        #expect(params["videoCategoryId"] == "10")
        #expect(params["regionCode"] == "FR")

        clock.advance(by: 5 * 3600)
        let cached = try await service.fetchTrendingTracks(regionCode: "FR")
        #expect(cached == first)
        #expect(await client.requestCount() == 1)

        let cachedViaConcreteDefault = try await service.fetchTrendingTracks()
        #expect(cachedViaConcreteDefault == first)
        #expect(await client.requestCount() == 1)

        let catalog: any MusicCatalogService = service
        let cachedViaProtocolDefault = try await catalog.fetchTrendingTracks()
        #expect(cachedViaProtocolDefault == first)
        #expect(await client.requestCount() == 1)

        clock.advance(by: 1 * 3600 + 1)
        let refreshed = try await service.fetchTrendingTracks(regionCode: "FR")
        #expect(refreshed == first)
        #expect(await client.requestCount() == 2)

        let fallback = try await service.fetchTrendingTracks(regionCode: "US")
        #expect(fallback.map(\.id) == ["b1", "b2"])
        #expect(fallback.allSatisfy { !$0.isEmbeddable })
        #expect(await client.requestCount() == 3)
    }

    @Test func searchAllOmitsCategoryParamsEnrichesTracksInSingleBatchAndCaches30Minutes() async throws {
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let clock = TestClock()
        let cache = APICache(directoryURL: cacheDir, maxMemoryEntries: 50, timeProvider: clock)
        let client = MockHTTPClient()

        let searchAllJSON = #"""
        {
          "items": [
            {
              "id": { "kind": "youtube#video", "videoId": "v1" },
              "snippet": {
                "title": "One More &amp; Time",
                "channelId": "UC_daft",
                "channelTitle": "Daft &amp; Punk",
                "thumbnails": {
                  "high": { "url": "https://i.ytimg.com/vi/v1/hqdefault.jpg" }
                }
              }
            },
            {
              "id": { "kind": "youtube#channel", "channelId": "UC_daft" },
              "snippet": {
                "title": "Daft &amp; Punk",
                "description": "French &quot;Electronic&quot; Duo",
                "thumbnails": {
                  "medium": { "url": "https://yt3.ggpht.com/daft.jpg" }
                }
              }
            },
            {
              "id": { "kind": "youtube#playlist", "playlistId": "PL_daft" },
              "snippet": {
                "title": "Discovery &apos;Mix&apos;",
                "channelTitle": "Daft &amp; Punk",
                "thumbnails": {
                  "default": { "url": "https://i.ytimg.com/vi/v1/default.jpg" }
                }
              }
            }
          ],
          "nextPageToken": "PAGE_2"
        }
        """#

        let batchVideosJSON = #"""
        {
          "items": [
            {
              "id": "v1",
              "snippet": {
                "title": "One More &amp; Time",
                "channelTitle": "Daft &amp; Punk",
                "channelId": "UC_daft",
                "thumbnails": {
                  "maxres": { "url": "https://i.ytimg.com/vi/v1/maxresdefault.jpg" }
                }
              },
              "contentDetails": { "duration": "PT5M20S" },
              "status": { "embeddable": false }
            }
          ]
        }
        """#

        await client.setHandler { (request, _) throws(NetworkError) -> HTTPResponse in
            switch request.url?.path(percentEncoded: false) {
            case "/youtube/v3/search":
                return Self.makeJSONResponse(searchAllJSON)
            case "/youtube/v3/videos":
                return Self.makeJSONResponse(batchVideosJSON)
            default:
                throw NetworkError.invalidResponse
            }
        }

        let service = YouTubeAPIService(httpClient: client, cache: cache)
        let page = try await service.search(query: "  Daft   Punk  ", scope: .all)

        #expect(await client.requestCount() == 2)
        let recorded = await client.requests()
        let searchParams = try Self.queryMap(for: recorded[0])
        #expect(recorded[0].url?.path(percentEncoded: false) == "/youtube/v3/search")
        #expect(searchParams["q"] == "Daft Punk")
        #expect(searchParams["type"] == "video,channel,playlist")
        #expect(searchParams["videoCategoryId"] == nil)
        #expect(searchParams["videoEmbeddable"] == nil)

        let batchParams = try Self.queryMap(for: recorded[1])
        #expect(recorded[1].url?.path(percentEncoded: false) == "/youtube/v3/videos")
        #expect(batchParams["id"] == "v1")
        #expect(batchParams["part"] == "snippet,contentDetails,status,statistics")

        #expect(page.tracks.count == 1)
        #expect(page.tracks[0].id == "v1")
        #expect(page.tracks[0].title == "One More & Time")
        #expect(page.tracks[0].artistName == "Daft & Punk")
        #expect(page.tracks[0].durationSeconds == 320)
        #expect(page.tracks[0].isEmbeddable == false)
        #expect(page.tracks[0].artworkURL?.absoluteString == "https://i.ytimg.com/vi/v1/maxresdefault.jpg")

        #expect(page.artists.count == 1)
        #expect(page.artists[0].id == "UC_daft")
        #expect(page.artists[0].name == "Daft & Punk")
        #expect(page.artists[0].description == "French \"Electronic\" Duo")

        #expect(page.playlists.count == 1)
        #expect(page.playlists[0].id == "PL_daft")
        #expect(page.playlists[0].title == "Discovery 'Mix'")
        #expect(page.nextPageToken == "PAGE_2")

        clock.advance(by: 29 * 60)
        let cachedPage = try await service.search(query: "daft punk", scope: .all)
        #expect(cachedPage == page)
        #expect(await client.requestCount() == 2)

        clock.advance(by: 61)
        let refreshedPage = try await service.search(query: "daft punk", scope: .all)
        #expect(refreshedPage == page)
        #expect(await client.requestCount() == 4)
    }

    @Test func searchArtistsSkipsBatchVideosCall() async throws {
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let clock = TestClock()
        let cache = APICache(directoryURL: cacheDir, maxMemoryEntries: 50, timeProvider: clock)
        let client = MockHTTPClient()

        let artistsJSON = #"""
        {
          "items": [
            {
              "id": { "kind": "youtube#channel", "channelId": "UC_1" },
              "snippet": {
                "title": "Daft Punk",
                "description": "Electronic"
              }
            },
            {
              "id": { "kind": "youtube#channel", "channelId": "UC_2" },
              "snippet": {
                "title": "Justice",
                "description": "French House"
              }
            }
          ]
        }
        """#

        await client.enqueue(.success(Self.makeJSONResponse(artistsJSON)))

        let service = YouTubeAPIService(httpClient: client, cache: cache)
        let page = try await service.search(query: "Daft Punk", scope: .artists)

        #expect(await client.requestCount() == 1)
        let recorded = await client.requests()
        #expect(recorded[0].url?.path(percentEncoded: false) == "/youtube/v3/search")
        let params = try Self.queryMap(for: recorded[0])
        #expect(params["type"] == "channel")
        #expect(params["videoCategoryId"] == nil)
        #expect(params["videoEmbeddable"] == nil)

        #expect(page.tracks.isEmpty)
        #expect(page.playlists.isEmpty)
        #expect(page.artists.map(\.id) == ["UC_1", "UC_2"])

        let catalog: any MusicCatalogService = service
        let cachedViaProtocolDefault = try await catalog.search(query: "Daft Punk", scope: .artists)
        #expect(cachedViaProtocolDefault == page)
        #expect(await client.requestCount() == 1)
    }

    @Test func fetchArtistDetailUsesUploadsAndViewCountSortWithoutSearchListAndCaches24Hours() async throws {
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let clock = TestClock()
        let cache = APICache(directoryURL: cacheDir, maxMemoryEntries: 50, timeProvider: clock)
        let client = MockHTTPClient()

        let channelJSON = #"""
        {
          "items": [
            {
              "id": "UC_artist1",
              "snippet": {
                "title": "Electro &amp; Co",
                "description": "Official &#39;Artist&#39;",
                "thumbnails": {
                  "high": { "url": "https://yt3.googleusercontent.com/avatar.jpg" }
                }
              },
              "statistics": { "subscriberCount": "900000" },
              "contentDetails": {
                "relatedPlaylists": { "uploads": "UU_artist1" }
              },
              "brandingSettings": {
                "image": { "bannerExternalUrl": "https://lh3.googleusercontent.com/banner.jpg" }
              }
            }
          ]
        }
        """#

        let uploadsJSON = #"""
        {
          "items": [
            { "contentDetails": { "videoId": "v_low" } },
            { "contentDetails": { "videoId": "v_tie_first" } },
            { "contentDetails": { "videoId": "v_top" } },
            { "contentDetails": { "videoId": "v_tie_second" } },
            { "contentDetails": { "videoId": "v_top" } }
          ]
        }
        """#

        let videosJSON = #"""
        {
          "items": [
            {
              "id": "v_low",
              "snippet": { "title": "Low Views", "channelTitle": "Electro &amp; Co" },
              "contentDetails": { "duration": "PT2M00S" },
              "statistics": { "viewCount": "100" }
            },
            {
              "id": "v_tie_first",
              "snippet": { "title": "Tie First", "channelTitle": "Electro &amp; Co" },
              "contentDetails": { "duration": "PT3M00S" },
              "statistics": { "viewCount": "5000" }
            },
            {
              "id": "v_top",
              "snippet": { "title": "Top Hit", "channelTitle": "Electro &amp; Co" },
              "contentDetails": { "duration": "PT4M00S" },
              "statistics": { "viewCount": "99000" }
            },
            {
              "id": "v_tie_second",
              "snippet": { "title": "Tie Second", "channelTitle": "Electro &amp; Co" },
              "contentDetails": { "duration": "PT3M30S" },
              "statistics": { "viewCount": "5000" }
            }
          ]
        }
        """#

        let playlistsJSON = #"""
        {
          "items": [
            {
              "id": "PL_1",
              "snippet": {
                "title": "Essential &amp; Mixes",
                "channelTitle": "Electro &amp; Co"
              },
              "contentDetails": { "itemCount": 12 }
            }
          ]
        }
        """#

        await client.setHandler { (request, _) throws(NetworkError) -> HTTPResponse in
            switch request.url?.path(percentEncoded: false) {
            case "/youtube/v3/channels":
                return Self.makeJSONResponse(channelJSON)
            case "/youtube/v3/playlistItems":
                return Self.makeJSONResponse(uploadsJSON)
            case "/youtube/v3/videos":
                return Self.makeJSONResponse(videosJSON)
            case "/youtube/v3/playlists":
                return Self.makeJSONResponse(playlistsJSON)
            default:
                throw NetworkError.invalidResponse
            }
        }

        let service = YouTubeAPIService(httpClient: client, cache: cache)
        let detail = try await service.fetchArtistDetail(channelID: " UC_artist1 ")

        let recorded = await client.requests()
        let paths = recorded.compactMap { $0.url?.path(percentEncoded: false) }
        #expect(paths == [
            "/youtube/v3/channels",
            "/youtube/v3/playlistItems",
            "/youtube/v3/videos",
            "/youtube/v3/playlists"
        ])
        #expect(!paths.contains("/youtube/v3/search"))

        let uploadsParams = try Self.queryMap(for: recorded[1])
        #expect(uploadsParams["playlistId"] == "UU_artist1")
        let videosParams = try Self.queryMap(for: recorded[2])
        #expect(videosParams["id"] == "v_low,v_tie_first,v_top,v_tie_second")

        #expect(detail.artist.id == "UC_artist1")
        #expect(detail.artist.name == "Electro & Co")
        #expect(detail.artist.subscriberCount == 900_000)
        #expect(detail.topTracks.map(\.id) == ["v_top", "v_tie_first", "v_tie_second", "v_low"])
        #expect(detail.playlists.map(\.id) == ["PL_1"])
        #expect(detail.playlists[0].title == "Essential & Mixes")

        clock.advance(by: 23 * 3600)
        let cached = try await service.fetchArtistDetail(channelID: "UC_artist1")
        #expect(cached == detail)
        #expect(await client.requestCount() == 4)

        clock.advance(by: 1 * 3600 + 1)
        let refreshed = try await service.fetchArtistDetail(channelID: "UC_artist1")
        #expect(refreshed == detail)
        #expect(await client.requestCount() == 8)
    }

    @Test func fetchPlaylistTracksPreservesOrderAndEnrichesMetadata() async throws {
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let clock = TestClock()
        let cache = APICache(directoryURL: cacheDir, maxMemoryEntries: 50, timeProvider: clock)
        let client = MockHTTPClient()

        let playlistItemsJSON = #"""
        {
          "items": [
            {
              "snippet": {
                "title": "First Track",
                "videoOwnerChannelTitle": "Artist One",
                "resourceId": { "kind": "youtube#video", "videoId": "p1" }
              },
              "contentDetails": { "videoId": "p1" }
            },
            {
              "snippet": {
                "title": "Fallback &amp; Track",
                "videoOwnerChannelTitle": "Artist Two",
                "resourceId": { "kind": "youtube#video", "videoId": "p2" }
              },
              "contentDetails": { "videoId": "p2" }
            },
            {
              "snippet": {
                "title": "Third Track",
                "videoOwnerChannelTitle": "Artist Three",
                "resourceId": { "kind": "youtube#video", "videoId": "p3" }
              },
              "contentDetails": { "videoId": "p3" }
            }
          ]
        }
        """#

        // Intentionally returned out of playlist order and omitting p2 to verify order preservation and fallback.
        let videosJSON = #"""
        {
          "items": [
            {
              "id": "p3",
              "snippet": { "title": "Third Track", "channelTitle": "Artist Three" },
              "contentDetails": { "duration": "PT1M00S" },
              "status": { "embeddable": true }
            },
            {
              "id": "p1",
              "snippet": { "title": "First Track Enriched", "channelTitle": "Artist One" },
              "contentDetails": { "duration": "PT4M15S" },
              "status": { "embeddable": false }
            }
          ]
        }
        """#

        await client.setHandler { (request, _) throws(NetworkError) -> HTTPResponse in
            switch request.url?.path(percentEncoded: false) {
            case "/youtube/v3/playlistItems":
                return Self.makeJSONResponse(playlistItemsJSON)
            case "/youtube/v3/videos":
                return Self.makeJSONResponse(videosJSON)
            default:
                throw NetworkError.invalidResponse
            }
        }

        let service = YouTubeAPIService(httpClient: client, cache: cache)
        let tracks = try await service.fetchPlaylistTracks(playlistID: " PL_main ")

        #expect(await client.requestCount() == 2)
        #expect(tracks.map(\.id) == ["p1", "p2", "p3"])

        #expect(tracks[0].title == "First Track Enriched")
        #expect(tracks[0].durationSeconds == 255)
        #expect(tracks[0].isEmbeddable == false)

        #expect(tracks[1].title == "Fallback & Track")
        #expect(tracks[1].durationSeconds == nil)
        #expect(tracks[1].isEmbeddable == true)

        #expect(tracks[2].durationSeconds == 60)
        #expect(tracks[2].isEmbeddable == true)

        clock.advance(by: 23 * 3600)
        let cached = try await service.fetchPlaylistTracks(playlistID: "PL_main")
        #expect(cached == tracks)
        #expect(await client.requestCount() == 2)

        clock.advance(by: 1 * 3600 + 1)
        let refreshed = try await service.fetchPlaylistTracks(playlistID: "PL_main")
        #expect(refreshed == tracks)
        #expect(await client.requestCount() == 4)
    }

    @Test func concurrentIdenticalRequestsCoalesceIntoSingleHTTPRequest() async throws {
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let clock = TestClock()
        let cache = APICache(directoryURL: cacheDir, maxMemoryEntries: 50, timeProvider: clock)
        let client = MockHTTPClient()
        let barrier = CoalesceBarrier()

        let trendingJSON = #"""
        {
          "items": [
            {
              "id": "c1",
              "snippet": { "title": "Coalesced Track", "channelTitle": "Band" },
              "contentDetails": { "duration": "PT3M00S" },
              "status": { "embeddable": true }
            }
          ]
        }
        """#

        await client.enableGate()
        await client.setHandler { _, _ in
            Self.makeJSONResponse(trendingJSON)
        }

        let service = YouTubeAPIService(
            httpClient: client,
            cache: cache,
            onCoalesced: { _ in
                await barrier.record()
            }
        )

        let first = Task {
            try await service.fetchTrendingTracks(regionCode: "FR")
        }
        await client.waitUntilGateEntered()

        let second = Task {
            try await service.fetchTrendingTracks(regionCode: "FR")
        }
        await barrier.waitUntilCount(1)
        #expect(await client.requestCount() == 1)
        #expect(await barrier.count() == 1)

        await client.releaseGate()

        let firstTracks = try await first.value
        let secondTracks = try await second.value

        #expect(firstTracks == secondTracks)
        #expect(firstTracks.map(\.id) == ["c1"])
        #expect(await client.requestCount() == 1)
    }

    @Test func concurrentIdenticalFailingRequestsCoalesceWithoutCachingAndRetrySucceeds() async throws {
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let clock = TestClock()
        let cache = APICache(directoryURL: cacheDir, maxMemoryEntries: 50, timeProvider: clock)
        let client = MockHTTPClient()
        let barrier = CoalesceBarrier()

        let recoveredJSON = #"""
        {
          "items": [
            {
              "id": "c_retry",
              "snippet": { "title": "Recovered Coalesced Track", "channelTitle": "Band" },
              "contentDetails": { "duration": "PT3M15S" },
              "status": { "embeddable": true }
            }
          ]
        }
        """#

        await client.enableGate()
        await client.enqueue(
            .failure(.quotaExceeded),
            .success(Self.makeJSONResponse(recoveredJSON))
        )

        let service = YouTubeAPIService(
            httpClient: client,
            cache: cache,
            onCoalesced: { _ in
                await barrier.record()
            }
        )

        let first = Task {
            try await service.fetchTrendingTracks(regionCode: "FR")
        }
        await client.waitUntilGateEntered()

        let second = Task {
            try await service.fetchTrendingTracks(regionCode: "FR")
        }
        await barrier.waitUntilCount(1)
        #expect(await client.requestCount() == 1)
        #expect(await barrier.count() == 1)

        await client.releaseGate()

        // Verify the coalesced waiter fails with .quotaExceeded and can immediately retry even before `first` settles.
        await #expect(throws: NetworkError.quotaExceeded) {
            _ = try await second.value
        }
        // Errors are never cached, so requestCount == 1 proves single-flight inFlight coalescing (not an APICache hit).
        #expect(await client.requestCount() == 1)

        let retried = try await service.fetchTrendingTracks(regionCode: "FR")
        #expect(retried.map(\.id) == ["c_retry"])
        #expect(await client.requestCount() == 2)

        await #expect(throws: NetworkError.quotaExceeded) {
            _ = try await first.value
        }

        let cached = try await service.fetchTrendingTracks(regionCode: "FR")
        #expect(cached == retried)
        #expect(await client.requestCount() == 2)
    }

    @Test func failedRequestIsNotCachedAndSubsequentRetrySucceeds() async throws {
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let clock = TestClock()
        let cache = APICache(directoryURL: cacheDir, maxMemoryEntries: 50, timeProvider: clock)
        let client = MockHTTPClient()

        let trendingJSON = #"""
        {
          "items": [
            {
              "id": "retry_1",
              "snippet": { "title": "Recovered Track", "channelTitle": "Artist" },
              "contentDetails": { "duration": "PT2M15S" },
              "status": { "embeddable": true }
            }
          ]
        }
        """#

        await client.enqueue(
            .failure(.quotaExceeded),
            .success(HTTPResponse(data: Data("not-valid-json".utf8), statusCode: 200)),
            .success(Self.makeJSONResponse(trendingJSON))
        )

        let service = YouTubeAPIService(httpClient: client, cache: cache)

        await #expect(throws: NetworkError.quotaExceeded) {
            _ = try await service.fetchTrendingTracks(regionCode: "FR")
        }
        #expect(await client.requestCount() == 1)

        await #expect(throws: NetworkError.decodingFailed) {
            _ = try await service.fetchTrendingTracks(regionCode: "FR")
        }
        #expect(await client.requestCount() == 2)

        let recovered = try await service.fetchTrendingTracks(regionCode: "FR")
        #expect(recovered.map(\.id) == ["retry_1"])
        #expect(await client.requestCount() == 3)

        let cached = try await service.fetchTrendingTracks(regionCode: "FR")
        #expect(cached == recovered)
        #expect(await client.requestCount() == 3)
    }

    @Test func fetchMoodTracksEnrichesAndCaches12Hours() async throws {
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let clock = TestClock()
        let cache = APICache(directoryURL: cacheDir, maxMemoryEntries: 50, timeProvider: clock)
        let client = MockHTTPClient()
        let mood = MoodCategory.defaults[0]

        let moodSearchJSON = #"""
        {
          "items": [
            {
              "id": { "kind": "youtube#video", "videoId": "m1" },
              "snippet": {
                "title": "Lofi &amp; Focus",
                "channelId": "UC_lofi",
                "channelTitle": "Chill &apos;Beats&apos;"
              }
            }
          ]
        }
        """#

        let moodVideosJSON = #"""
        {
          "items": [
            {
              "id": "m1",
              "snippet": {
                "title": "Lofi &amp; Focus",
                "channelId": "UC_lofi",
                "channelTitle": "Chill &apos;Beats&apos;",
                "thumbnails": {
                  "high": { "url": "https://i.ytimg.com/vi/m1/hqdefault.jpg" }
                }
              },
              "contentDetails": { "duration": "PT2M45S" },
              "status": { "embeddable": true }
            }
          ]
        }
        """#

        await client.setHandler { (request, _) throws(NetworkError) -> HTTPResponse in
            switch request.url?.path(percentEncoded: false) {
            case "/youtube/v3/search":
                return Self.makeJSONResponse(moodSearchJSON)
            case "/youtube/v3/videos":
                return Self.makeJSONResponse(moodVideosJSON)
            default:
                throw NetworkError.invalidResponse
            }
        }

        let service = YouTubeAPIService(httpClient: client, cache: cache)
        let tracks = try await service.fetchMoodTracks(mood: mood)

        #expect(await client.requestCount() == 2)
        let recorded = await client.requests()
        let searchParams = try Self.queryMap(for: recorded[0])
        #expect(recorded[0].url?.path(percentEncoded: false) == "/youtube/v3/search")
        #expect(searchParams["q"] == mood.searchQuery)
        #expect(searchParams["type"] == "video")
        #expect(searchParams["videoCategoryId"] == "10")
        #expect(searchParams["videoEmbeddable"] == "true")

        #expect(recorded[1].url?.path(percentEncoded: false) == "/youtube/v3/videos")
        #expect(tracks.count == 1)
        #expect(tracks[0].id == "m1")
        #expect(tracks[0].title == "Lofi & Focus")
        #expect(tracks[0].artistName == "Chill 'Beats'")
        #expect(tracks[0].durationSeconds == 165)
        #expect(tracks[0].isEmbeddable == true)

        clock.advance(by: 11 * 3600)
        let cached = try await service.fetchMoodTracks(mood: mood)
        #expect(cached == tracks)
        #expect(await client.requestCount() == 2)

        clock.advance(by: 1 * 3600 + 1)
        let refreshed = try await service.fetchMoodTracks(mood: mood)
        #expect(refreshed == tracks)
        #expect(await client.requestCount() == 4)
    }

    @Test func invalidInputsFailFastWithoutNetworkCallsAndMissingArtistThrows404() async throws {
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let clock = TestClock()
        let cache = APICache(directoryURL: cacheDir, maxMemoryEntries: 50, timeProvider: clock)
        let client = MockHTTPClient()
        await client.enqueue(
            .success(Self.makeJSONResponse(#"{"items":[]}"#)),
            .success(Self.makeJSONResponse(#"{"items":[]}"#))
        )

        let service = YouTubeAPIService(httpClient: client, cache: cache)

        await #expect(throws: NetworkError.security(.inputTooShort(minimum: 2))) {
            _ = try await service.search(query: "a", scope: .all)
        }
        await #expect(throws: NetworkError.security(.emptyInput)) {
            _ = try await service.fetchArtistDetail(channelID: "UC/bad")
        }
        await #expect(throws: NetworkError.security(.emptyInput)) {
            _ = try await service.fetchPlaylistTracks(playlistID: "   ")
        }
        #expect(await client.requestCount() == 0)

        await #expect(throws: NetworkError.httpStatus(code: 404, message: "Artist not found")) {
            _ = try await service.fetchArtistDetail(channelID: "UC_missing")
        }
        #expect(await client.requestCount() == 1)

        await #expect(throws: NetworkError.httpStatus(code: 404, message: "Artist not found")) {
            _ = try await service.fetchArtistDetail(channelID: "UC_missing")
        }
        #expect(await client.requestCount() == 2)
    }
}

private actor MockHTTPClient: HTTPClientProtocol {
    typealias Handler = @Sendable (URLRequest, Int) throws(NetworkError) -> HTTPResponse

    private var handler: Handler?
    private var queuedResults: [Result<HTTPResponse, NetworkError>] = []
    private var recordedRequests: [URLRequest] = []

    private var gateEnabled = false
    private var hasEnteredCurrentGate = false
    private var gateEnteredWaiters: [CheckedContinuation<Void, Never>] = []
    private var gateReleaseWaiters: [CheckedContinuation<Void, Never>] = []

    func setHandler(_ handler: @escaping Handler) {
        self.handler = handler
    }

    func enqueue(_ results: Result<HTTPResponse, NetworkError>...) {
        queuedResults.append(contentsOf: results)
    }

    func enableGate() {
        gateEnabled = true
        hasEnteredCurrentGate = false
    }

    func waitUntilGateEntered() async {
        if hasEnteredCurrentGate {
            return
        }
        await withCheckedContinuation { continuation in
            gateEnteredWaiters.append(continuation)
        }
    }

    func releaseGate() {
        gateEnabled = false
        hasEnteredCurrentGate = false
        let waiters = gateReleaseWaiters
        gateReleaseWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    func requestCount() -> Int {
        recordedRequests.count
    }

    func requests() -> [URLRequest] {
        recordedRequests
    }

    func send(_ request: URLRequest) async throws(NetworkError) -> HTTPResponse {
        let index = recordedRequests.count
        recordedRequests.append(request)

        if gateEnabled {
            hasEnteredCurrentGate = true
            let enteredWaiters = gateEnteredWaiters
            gateEnteredWaiters.removeAll()
            for waiter in enteredWaiters {
                waiter.resume()
            }
            await withCheckedContinuation { continuation in
                gateReleaseWaiters.append(continuation)
            }
        }

        if !queuedResults.isEmpty {
            let next = queuedResults.removeFirst()
            switch next {
            case .success(let response):
                return response
            case .failure(let error):
                throw error
            }
        }

        if let handler {
            return try handler(request, index)
        }

        throw .invalidResponse
    }
}

private actor CoalesceBarrier {
    private var recordedCount = 0
    private var waiters: [(target: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func record() {
        recordedCount += 1
        var remaining: [(target: Int, continuation: CheckedContinuation<Void, Never>)] = []
        for waiter in waiters {
            if recordedCount >= waiter.target {
                waiter.continuation.resume()
            } else {
                remaining.append(waiter)
            }
        }
        waiters = remaining
    }

    func waitUntilCount(_ target: Int) async {
        if recordedCount >= target {
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append((target: target, continuation: continuation))
        }
    }

    func count() -> Int {
        recordedCount
    }
}
