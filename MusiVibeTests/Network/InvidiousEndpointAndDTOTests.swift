import Foundation
import Testing
@testable import MusiVibe

@Suite("InvidiousEndpointAndDTOTests")
struct InvidiousEndpointAndDTOTests {
    private static func queryMap(for request: URLRequest) throws -> [String: String] {
        let url = try #require(request.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        var map: [String: String] = [:]
        for item in components.queryItems ?? [] {
            map[item.name] = item.value ?? ""
        }
        return map
    }

    @Test func endpointsValidateBaseURLSanitizeQueriesAndBuildExpectedPaths() throws {
        let baseURL = try InvidiousEndpoint.normalizedBaseURL("https://INVIDIOUS.F5.SI/extra/path?ignored=1")
        #expect(baseURL.absoluteString == "https://invidious.f5.si")

        #expect(throws: NetworkError.security(.insecureScheme("http"))) {
            _ = try InvidiousEndpoint.normalizedBaseURL("http://invidious.f5.si")
        }
        #expect(throws: NetworkError.security(.disallowedHost("127.0.0.1"))) {
            _ = try InvidiousEndpoint.normalizedBaseURL("https://127.0.0.1")
        }

        let trending = try InvidiousEndpoint.trendingMusic(baseURL: baseURL, regionCode: "fr")
        #expect(trending.url?.path(percentEncoded: false) == "/api/v1/trending")
        let trendingParams = try Self.queryMap(for: trending)
        #expect(trendingParams["region"] == "FR")
        #expect(trendingParams["type"] == "Music")

        let searchTracks = try InvidiousEndpoint.search(
            baseURL: baseURL,
            query: "  Daft & Punk\n",
            scope: .tracks,
            page: 3
        )
        #expect(searchTracks.url?.path(percentEncoded: false) == "/api/v1/search")
        let rawQuery = try #require(searchTracks.url?.query(percentEncoded: true))
        #expect(rawQuery.contains("q=Daft%20%26%20Punk"))
        let searchParams = try Self.queryMap(for: searchTracks)
        #expect(searchParams["type"] == "video")
        #expect(searchParams["page"] == "3")

        let searchArtists = try InvidiousEndpoint.search(baseURL: baseURL, query: "Daft Punk", scope: .artists, page: 0)
        #expect(try Self.queryMap(for: searchArtists)["type"] == "channel")
        #expect(try Self.queryMap(for: searchArtists)["page"] == "1")

        let searchPlaylists = try InvidiousEndpoint.search(baseURL: baseURL, query: "Daft Punk", scope: .playlists, page: 99)
        #expect(try Self.queryMap(for: searchPlaylists)["type"] == "playlist")
        #expect(try Self.queryMap(for: searchPlaylists)["page"] == "50")

        #expect(throws: NetworkError.security(.inputTooShort(minimum: InputSanitizer.minSearchLength))) {
            _ = try InvidiousEndpoint.search(baseURL: baseURL, query: "a", scope: .all)
        }

        let videoReq = try InvidiousEndpoint.videoDetail(baseURL: baseURL, videoID: "dQw4w9WgXcQ")
        #expect(videoReq.url?.path(percentEncoded: false) == "/api/v1/videos/dQw4w9WgXcQ")

        #expect(throws: NetworkError.security(.emptyInput)) {
            _ = try InvidiousEndpoint.videoDetail(baseURL: baseURL, videoID: "../etc/passwd")
        }

        #expect(InvidiousEndpoint.parsePageNumber(from: nil) == 1)
        #expect(InvidiousEndpoint.parsePageNumber(from: "CAoQAA") == 1)
        #expect(InvidiousEndpoint.parsePageNumber(from: "4") == 4)
        #expect(InvidiousEndpoint.isNumericPageToken("2") == true)
        #expect(InvidiousEndpoint.isNumericPageToken("CAoQAA") == false)
    }

    @Test func thumbnailResolverRewritesInvidiousProxyPathsToDirectYouTubeCDN() throws {
        let relativeMaxres = InvidiousThumbnailResolver.resolve("/vi/abc12345678/maxresdefault.jpg")
        #expect(relativeMaxres?.absoluteString == "https://i.ytimg.com/vi/abc12345678/hqdefault.jpg")

        let fullProxy = InvidiousThumbnailResolver.resolve("https://invidious.f5.si/vi/abc12345678/sddefault.jpg")
        #expect(fullProxy?.absoluteString == "https://i.ytimg.com/vi/abc12345678/sddefault.jpg")

        let protocolRelativeAvatar = InvidiousThumbnailResolver.resolve("//yt3.ggpht.com/artist_avatar=s176")
        #expect(protocolRelativeAvatar?.absoluteString == "https://yt3.ggpht.com/artist_avatar=s176")

        let untrustedHost = InvidiousThumbnailResolver.resolve("https://evil.example.com/avatar.jpg")
        #expect(untrustedHost == nil)

        let fallbackFromVideoID = InvidiousThumbnailResolver.resolve("https://evil.example.com/avatar.jpg", fallbackVideoID: "abc12345678")
        #expect(fallbackFromVideoID?.absoluteString == "https://i.ytimg.com/vi/abc12345678/hqdefault.jpg")
    }

    @Test func watchDTOPrefersAVPlayerM4AOverHigherBitrateOpusAndRejectsWebMOnly() throws {
        let baseURL = try InvidiousEndpoint.normalizedBaseURL("https://invidious.f5.si")

        let mixedStreamsJSON = #"""
        {
          "videoId": "abc12345678",
          "title": "Midnight Pulse",
          "author": "Synth Lab",
          "lengthSeconds": 245,
          "liveNow": false,
          "adaptiveFormats": [
            {
              "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=251",
              "type": "audio/webm; codecs=\"opus\"",
              "container": "webm",
              "encoding": "opus",
              "bitrate": "165000",
              "itag": "251",
              "audioSampleRate": 48000
            },
            {
              "url": "/latest_version?id=abc12345678&itag=140",
              "type": "audio/mp4; codecs=\"mp4a.40.2\"",
              "container": "m4a",
              "encoding": "aac",
              "bitrate": 129800,
              "itag": 140,
              "audioSampleRate": "44100"
            },
            {
              "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=139",
              "type": "audio/mp4; codecs=\"mp4a.40.5\"",
              "container": "m4a",
              "encoding": "aac",
              "bitrate": "49000",
              "itag": "139"
            }
          ],
          "formatStreams": [
            {
              "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=18",
              "type": "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"",
              "container": "mp4",
              "itag": "18"
            }
          ]
        }
        """#

        let mixedDTO = try JSONDecoder().decode(InvidiousWatchDTO.self, from: Data(mixedStreamsJSON.utf8))
        let bestURL = mixedDTO.bestAVPlayerAudioURL(instanceBaseURL: baseURL)
        #expect(bestURL?.absoluteString == "https://invidious.f5.si/latest_version?id=abc12345678&itag=140")

        let webmOnlyJSON = #"""
        {
          "videoId": "webmOnly001",
          "liveNow": false,
          "adaptiveFormats": [
            {
              "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=251",
              "type": "audio/webm; codecs=\"opus\"",
              "container": "webm",
              "encoding": "opus",
              "bitrate": "160000",
              "itag": "251"
            }
          ],
          "formatStreams": []
        }
        """#
        let webmOnlyDTO = try JSONDecoder().decode(InvidiousWatchDTO.self, from: Data(webmOnlyJSON.utf8))
        #expect(webmOnlyDTO.bestAVPlayerAudioURL(instanceBaseURL: baseURL) == nil)

        let muxedFallbackJSON = #"""
        {
          "videoId": "muxedOnly01",
          "liveNow": false,
          "adaptiveFormats": [
            {
              "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=251",
              "type": "audio/webm; codecs=\"opus\"",
              "container": "webm",
              "itag": "251"
            }
          ],
          "formatStreams": [
            {
              "url": "https://rr2---sn.googlevideo.com/videoplayback?itag=18",
              "type": "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"",
              "container": "mp4",
              "itag": "18"
            }
          ]
        }
        """#
        let muxedDTO = try JSONDecoder().decode(InvidiousWatchDTO.self, from: Data(muxedFallbackJSON.utf8))
        #expect(muxedDTO.bestAVPlayerAudioURL(instanceBaseURL: baseURL)?.absoluteString == "https://rr2---sn.googlevideo.com/videoplayback?itag=18")

        let liveJSON = #"""
        {
          "videoId": "liveTrack01",
          "liveNow": true,
          "adaptiveFormats": [
            {
              "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=140",
              "type": "audio/mp4; codecs=\"mp4a.40.2\"",
              "itag": "140"
            }
          ]
        }
        """#
        let liveDTO = try JSONDecoder().decode(InvidiousWatchDTO.self, from: Data(liveJSON.utf8))
        #expect(liveDTO.bestAVPlayerAudioURL(instanceBaseURL: baseURL) == nil)
    }

    @Test func instanceDirectoryParserFiltersHTTPSAPIInstancesAndRejectsUnsafeURIs() {
        let directoryJSON = #"""
        [
          ["invidious.f5.si", { "type": "https", "uri": "https://invidious.f5.si", "api": true, "region": "JP" }],
          ["api-disabled.example.com", { "type": "https", "uri": "https://api-disabled.example.com", "api": false, "region": "DE" }],
          ["onion-host.onion", { "type": "onion", "uri": "http://example.onion", "api": true, "region": "US" }],
          ["private-ssrf.local", { "type": "https", "uri": "https://127.0.0.1", "api": true, "region": "US" }],
          ["inv.perditum.com", { "type": "https", "uri": "https://inv.perditum.com/", "api": true, "region": "AL" }],
          ["duplicate-host", { "type": "https", "uri": "https://INVIDIOUS.F5.SI", "api": true, "region": "JP" }]
        ]
        """#

        let parsed = InvidiousInstanceDirectoryParser.parse(Data(directoryJSON.utf8))
        #expect(parsed.count == 2)
        #expect(parsed[0].baseURL.absoluteString == "https://invidious.f5.si")
        #expect(parsed[0].region == "JP")
        #expect(parsed[1].baseURL.absoluteString == "https://inv.perditum.com")
        #expect(parsed[1].region == "AL")
    }

    @Test func invidiousHTTPClientRejectsUnsafeURLsBeforeNetworkAndNeverRequiresAPIKey() async throws {
        let client = InvidiousHTTPClient()
        let httpRequest = URLRequest(url: try #require(URL(string: "http://invidious.f5.si/api/v1/trending")))
        await #expect(throws: NetworkError.security(.insecureScheme("http"))) {
            _ = try await client.send(httpRequest)
        }

        let localRequest = URLRequest(url: try #require(URL(string: "https://localhost/api/v1/trending")))
        await #expect(throws: NetworkError.security(.disallowedHost("localhost"))) {
            _ = try await client.send(localRequest)
        }
    }
}
