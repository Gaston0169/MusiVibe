import Foundation
import Testing
@testable import MusiVibe

@Suite("OnDeviceYouTubeStreamResolverTests")
struct OnDeviceYouTubeStreamResolverTests {
    // MARK: - Test Doubles

    private actor MockHTTPClient: HTTPClientProtocol {
        private var responses: [Result<HTTPResponse, NetworkError>] = []
        private(set) var recordedRequests: [URLRequest] = []

        func enqueue(_ items: Result<HTTPResponse, NetworkError>...) {
            responses.append(contentsOf: items)
        }

        func send(_ request: URLRequest) async throws(NetworkError) -> HTTPResponse {
            recordedRequests.append(request)
            guard !responses.isEmpty else {
                throw .invalidResponse
            }
            switch responses.removeFirst() {
            case .success(let response):
                return response
            case .failure(let error):
                throw error
            }
        }
    }

    private actor MockDetailedResolver: DetailedYouTubeAudioStreamResolving {
        private var outcome: YouTubeAudioStreamOutcome
        private(set) var resolveCallCount: Int = 0
        private(set) var invalidatedIDs: [String] = []

        init(outcome: YouTubeAudioStreamOutcome) {
            self.outcome = outcome
        }

        func resolveAudioStreamURL(for videoID: String) async -> URL? {
            switch await resolveStreamOutcome(for: videoID) {
            case .resolved(let url):
                return url
            case .liveStream, .unavailable:
                return nil
            }
        }

        func resolveStreamOutcome(for videoID: String) async -> YouTubeAudioStreamOutcome {
            resolveCallCount += 1
            return outcome
        }

        func invalidateCachedStream(for videoID: String) {
            invalidatedIDs.append(videoID)
        }
    }

    private actor MockFallbackResolver: YouTubeAudioStreamResolving {
        private let resultURL: URL?
        private(set) var resolveCallCount: Int = 0
        private(set) var invalidatedIDs: [String] = []

        init(resultURL: URL?) {
            self.resultURL = resultURL
        }

        func resolveAudioStreamURL(for videoID: String) async -> URL? {
            resolveCallCount += 1
            return resultURL
        }

        func invalidateCachedStream(for videoID: String) {
            invalidatedIDs.append(videoID)
        }
    }

    // MARK: - Client Profile & Request Building

    @Test func clientProfileBuildsValidatedPostRequestWithNoHardcodedAPIKey() throws {
        let request = try YouTubeInnertubeClientProfile.androidVR.makePlayerRequest(for: "  dQw4w9WgXcQ  ")
        let url = try #require(request.url)

        #expect(request.httpMethod == "POST")
        #expect(url.absoluteString == "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")
        #expect(url.query?.contains("key=") != true)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "X-YouTube-Client-Name") == "28")
        #expect(request.value(forHTTPHeaderField: "X-YouTube-Client-Version") == YouTubeInnertubeClientProfile.androidVR.clientVersion)
        #expect(request.value(forHTTPHeaderField: "X-Goog-Api-Key") == nil)

        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["videoId"] as? String == "dQw4w9WgXcQ")
        #expect(json["contentCheckOk"] as? Bool == true)
        #expect(json["racyCheckOk"] as? Bool == true)

        let context = try #require(json["context"] as? [String: Any])
        let client = try #require(context["client"] as? [String: Any])
        #expect(client["clientName"] as? String == "ANDROID_VR")
        #expect(client["androidSdkVersion"] as? Int == 32)
    }

    @Test func clientProfileRejectsInvalidVideoIDs() {
        #expect(throws: NetworkError.security(.emptyInput)) {
            _ = try YouTubeInnertubeClientProfile.androidVR.makePlayerRequest(for: "")
        }
        #expect(throws: NetworkError.security(.emptyInput)) {
            _ = try YouTubeInnertubeClientProfile.iOS.makePlayerRequest(for: "../etc/passwd")
        }
    }

    @Test func onDeviceHTTPClientRejectsNonYouTubeDestinationsBeforeNetworking() async throws {
        let client = OnDeviceStreamHTTPClient()
        let untrustedURL = try #require(URL(string: "https://evil.example.com/youtubei/v1/player"))
        let request = URLRequest(url: untrustedURL)

        await #expect(throws: NetworkError.security(.disallowedHost("evil.example.com"))) {
            _ = try await client.send(request)
        }
    }

    // MARK: - Parser Format Selection & Security Validation

    @Test func parserPrefersDefaultTrackAACAudioOverDubbedAndWebMOpus() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let futureExpire = 1_700_021_600
        let json = #"""
        {
          "playabilityStatus": { "status": "OK" },
          "videoDetails": { "isLive": false, "isLiveContent": true },
          "streamingData": {
            "expiresInSeconds": "21600",
            "adaptiveFormats": [
              {
                "itag": 251,
                "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=251&expire=\#(futureExpire)",
                "mimeType": "audio/webm; codecs=\"opus\"",
                "bitrate": 160000
              },
              {
                "itag": 141,
                "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=141&dub=fr&expire=\#(futureExpire)",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 256000,
                "audioTrack": { "audioIsDefault": false }
              },
              {
                "itag": 140,
                "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=140&orig=1&expire=\#(futureExpire)",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 128000,
                "audioTrack": { "audioIsDefault": true }
              },
              {
                "itag": 139,
                "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=139&expire=\#(futureExpire)",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.5\"",
                "bitrate": 48000,
                "audioTrack": { "audioIsDefault": true }
              }
            ]
          }
        }
        """#

        let result = YouTubePlayerResponseParser.parse(data: Data(json.utf8), now: now)
        guard case .resolved(let url, let expiresAt) = result else {
            Issue.record("Expected .resolved outcome, got \(result)")
            return
        }
        #expect(url.absoluteString == "https://rr1---sn.googlevideo.com/videoplayback?itag=140&orig=1&expire=\(futureExpire)")
        #expect(expiresAt == Date(timeIntervalSince1970: TimeInterval(futureExpire) - 60))
    }

    @Test func parserRejectsWebMOnlyCipherOnlyNonOKAndUntrustedHosts() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let webmOnly = #"""
        {
          "playabilityStatus": { "status": "OK" },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 251,
                "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=251",
                "mimeType": "audio/webm; codecs=\"opus\"",
                "bitrate": 160000
              }
            ]
          }
        }
        """#
        #expect(YouTubePlayerResponseParser.parse(data: Data(webmOnly.utf8), now: now) == .unplayable)

        let cipherOnly = #"""
        {
          "playabilityStatus": { "status": "OK" },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 140,
                "signatureCipher": "s=abc&sp=sig&url=https%3A%2F%2Frr1---sn.googlevideo.com%2Fvideoplayback",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 128000
              }
            ]
          }
        }
        """#
        #expect(YouTubePlayerResponseParser.parse(data: Data(cipherOnly.utf8), now: now) == .unplayable)

        let loginRequired = #"""
        {
          "playabilityStatus": { "status": "LOGIN_REQUIRED" },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 140,
                "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=140",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 128000
              }
            ]
          }
        }
        """#
        #expect(YouTubePlayerResponseParser.parse(data: Data(loginRequired.utf8), now: now) == .unplayable)

        let untrustedHost = #"""
        {
          "playabilityStatus": { "status": "OK" },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 140,
                "url": "https://evil.example.com/audio.m4a",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 128000
              },
              {
                "itag": 140,
                "url": "file:///tmp/local.m4a",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 128000
              },
              {
                "itag": 140,
                "url": "http://rr1---sn.googlevideo.com/videoplayback?itag=140",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 128000
              }
            ]
          }
        }
        """#
        #expect(YouTubePlayerResponseParser.parse(data: Data(untrustedHost.utf8), now: now) == .unplayable)
    }

    @Test func parserFallsBackToProgressiveMP4AndDetectsActiveLiveStreams() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let progressiveJSON = #"""
        {
          "playabilityStatus": { "status": "OK" },
          "videoDetails": { "isLive": false },
          "streamingData": {
            "formats": [
              {
                "itag": 18,
                "url": "https://rr2---sn.googlevideo.com/videoplayback?itag=18",
                "mimeType": "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"",
                "bitrate": 500000
              }
            ],
            "adaptiveFormats": [
              {
                "itag": 251,
                "url": "https://rr2---sn.googlevideo.com/videoplayback?itag=251",
                "mimeType": "audio/webm; codecs=\"opus\"",
                "bitrate": 160000
              }
            ]
          }
        }
        """#
        let progressiveResult = YouTubePlayerResponseParser.parse(data: Data(progressiveJSON.utf8), now: now)
        guard case .resolved(let url, _) = progressiveResult else {
            Issue.record("Expected progressive MP4 fallback, got \(progressiveResult)")
            return
        }
        #expect(url.absoluteString == "https://rr2---sn.googlevideo.com/videoplayback?itag=18")

        let liveJSON = #"""
        {
          "playabilityStatus": { "status": "OK" },
          "videoDetails": { "isLive": true },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 140,
                "url": "https://rr2---sn.googlevideo.com/videoplayback?itag=140",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 128000
              }
            ]
          }
        }
        """#
        #expect(YouTubePlayerResponseParser.parse(data: Data(liveJSON.utf8), now: now) == .liveStream)
    }

    @Test func parserRejectsAlreadyExpiredStreamURLs() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let expiredJSON = #"""
        {
          "playabilityStatus": { "status": "OK" },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 140,
                "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=140&expire=1699999900",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 128000
              }
            ]
          }
        }
        """#
        #expect(YouTubePlayerResponseParser.parse(data: Data(expiredJSON.utf8), now: now) == .unplayable)
    }

    // MARK: - Actor Caching, Failover & Composite Chain

    @Test func resolverCachesWithinExpireCappedTTLAndInvalidatesOnDemand() async throws {
        let clock = TestClock(initialDate: Date(timeIntervalSince1970: 1_700_000_000))
        let httpClient = MockHTTPClient()

        // Stream expires in 180s -> safe cache expiry is 120s (shorter than 300s default TTL).
        let shortExpire = 1_700_000_180
        let firstPayload = #"""
        {
          "playabilityStatus": { "status": "OK" },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 140,
                "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=140&v=1&expire=\#(shortExpire)",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 128000
              }
            ]
          }
        }
        """#
        let secondPayload = #"""
        {
          "playabilityStatus": { "status": "OK" },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 140,
                "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=140&v=2&expire=1700021600",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 128000
              }
            ]
          }
        }
        """#
        let thirdPayload = #"""
        {
          "playabilityStatus": { "status": "OK" },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 140,
                "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=140&v=3&expire=1700021600",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 128000
              }
            ]
          }
        }
        """#

        await httpClient.enqueue(
            .success(HTTPResponse(data: Data(firstPayload.utf8), statusCode: 200)),
            .success(HTTPResponse(data: Data(secondPayload.utf8), statusCode: 200)),
            .success(HTTPResponse(data: Data(thirdPayload.utf8), statusCode: 200))
        )

        let resolver = OnDeviceYouTubeStreamResolver(
            httpClient: httpClient,
            profiles: [.androidVR],
            timeProvider: clock
        )

        let first = await resolver.resolveAudioStreamURL(for: "cacheTrack1")
        #expect(first?.absoluteString == "https://rr1---sn.googlevideo.com/videoplayback?itag=140&v=1&expire=\(shortExpire)")
        #expect(await httpClient.recordedRequests.count == 1)

        // At +60s still cached (before safe expiry at +120s).
        clock.advance(by: 60)
        let cached = await resolver.resolveAudioStreamURL(for: "cacheTrack1")
        #expect(cached == first)
        #expect(await httpClient.recordedRequests.count == 1)

        // At +125s past safe expiry -> re-fetches automatically.
        clock.advance(by: 65)
        let refreshed = await resolver.resolveAudioStreamURL(for: "cacheTrack1")
        #expect(refreshed?.absoluteString == "https://rr1---sn.googlevideo.com/videoplayback?itag=140&v=2&expire=1700021600")
        #expect(await httpClient.recordedRequests.count == 2)

        // Explicit invalidation (e.g. HTTP 403 mid-playback) forces a fresh fetch immediately.
        await resolver.invalidateCachedStream(for: "cacheTrack1")
        let afterInvalidation = await resolver.resolveAudioStreamURL(for: "cacheTrack1")
        #expect(afterInvalidation?.absoluteString == "https://rr1---sn.googlevideo.com/videoplayback?itag=140&v=3&expire=1700021600")
        #expect(await httpClient.recordedRequests.count == 3)
    }

    @Test func resolverSkipsCachingStreamExpiringInsideSafetyMargin() async throws {
        let clock = TestClock(initialDate: Date(timeIntervalSince1970: 1_700_000_000))
        let httpClient = MockHTTPClient()

        // Expires in 30s (< 60s safety margin): playable once immediately, must NOT be cached.
        let nearExpire = 1_700_000_030
        let payload = #"""
        {
          "playabilityStatus": { "status": "OK" },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 140,
                "url": "https://rr1---sn.googlevideo.com/videoplayback?itag=140&expire=\#(nearExpire)",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 128000
              }
            ]
          }
        }
        """#

        await httpClient.enqueue(
            .success(HTTPResponse(data: Data(payload.utf8), statusCode: 200)),
            .success(HTTPResponse(data: Data(payload.utf8), statusCode: 200))
        )

        let resolver = OnDeviceYouTubeStreamResolver(
            httpClient: httpClient,
            profiles: [.androidVR],
            timeProvider: clock
        )

        let first = await resolver.resolveAudioStreamURL(for: "shortLived1")
        #expect(first != nil)
        #expect(await httpClient.recordedRequests.count == 1)

        // Second call immediately triggers a new network request because the short-lived URL was not cached.
        let second = await resolver.resolveAudioStreamURL(for: "shortLived1")
        #expect(second != nil)
        #expect(await httpClient.recordedRequests.count == 2)
    }

    @Test func resolverFailsOverAcrossClientProfilesAndStopsEarlyOnLiveStream() async throws {
        let clock = TestClock()
        let httpClient = MockHTTPClient()

        let unplayablePayload = #"{"playabilityStatus":{"status":"UNPLAYABLE"}}"#
        let successPayload = #"""
        {
          "playabilityStatus": { "status": "OK" },
          "streamingData": {
            "adaptiveFormats": [
              {
                "itag": 140,
                "url": "https://rr4---sn.googlevideo.com/videoplayback?itag=140",
                "mimeType": "audio/mp4; codecs=\"mp4a.40.2\"",
                "bitrate": 128000
              }
            ]
          }
        }
        """#
        let livePayload = #"{"playabilityStatus":{"status":"OK"},"videoDetails":{"isLive":true}}"#

        await httpClient.enqueue(
            .failure(.timeout),
            .success(HTTPResponse(data: Data(unplayablePayload.utf8), statusCode: 200)),
            .success(HTTPResponse(data: Data(successPayload.utf8), statusCode: 200)),
            .success(HTTPResponse(data: Data(livePayload.utf8), statusCode: 200))
        )

        let resolver = OnDeviceYouTubeStreamResolver(
            httpClient: httpClient,
            profiles: [.androidVR, .iOS, .tvEmbedded],
            timeProvider: clock
        )

        // Profile 1 times out, Profile 2 is UNPLAYABLE, Profile 3 succeeds.
        let resolved = await resolver.resolveAudioStreamURL(for: "failoverVid1")
        #expect(resolved?.absoluteString == "https://rr4---sn.googlevideo.com/videoplayback?itag=140")
        let requestsAfterFailover = await httpClient.recordedRequests
        #expect(requestsAfterFailover.count == 3)
        #expect(requestsAfterFailover[0].value(forHTTPHeaderField: "X-YouTube-Client-Name") == "28")
        #expect(requestsAfterFailover[1].value(forHTTPHeaderField: "X-YouTube-Client-Name") == "5")
        #expect(requestsAfterFailover[2].value(forHTTPHeaderField: "X-YouTube-Client-Name") == "85")

        // Live stream stops immediately on Profile 1 without invoking Profile 2 or 3.
        let liveOutcome = await resolver.resolveStreamOutcome(for: "liveStream1")
        #expect(liveOutcome == .liveStream)
        #expect(await httpClient.recordedRequests.count == 4)

        // Invalid video ID makes zero HTTP requests.
        let invalid = await resolver.resolveAudioStreamURL(for: "bad id!")
        #expect(invalid == nil)
        #expect(await httpClient.recordedRequests.count == 4)
    }

    @Test func compositeResolverUsesPrimaryFirstSkipsFallbackOnLiveAndInvalidatesBoth() async throws {
        let primaryURL = try #require(URL(string: "https://rr1---sn.googlevideo.com/videoplayback?itag=140&src=primary"))
        let fallbackURL = try #require(URL(string: "https://rr2---sn.googlevideo.com/videoplayback?itag=140&src=fallback"))

        // 1. Primary succeeds -> fallback is never called.
        let primarySuccess = MockDetailedResolver(outcome: .resolved(primaryURL))
        let fallbackUnused = MockFallbackResolver(resultURL: fallbackURL)
        let compositeSuccess = CompositeYouTubeAudioStreamResolver(
            primary: primarySuccess,
            fallback: fallbackUnused
        )
        #expect(await compositeSuccess.resolveAudioStreamURL(for: "vid001") == primaryURL)
        #expect(await primarySuccess.resolveCallCount == 1)
        #expect(await fallbackUnused.resolveCallCount == 0)

        await compositeSuccess.invalidateCachedStream(for: "vid001")
        #expect(await primarySuccess.invalidatedIDs == ["vid001"])
        #expect(await fallbackUnused.invalidatedIDs == ["vid001"])

        // 2. Primary returns liveStream -> fallback is skipped immediately.
        let primaryLive = MockDetailedResolver(outcome: .liveStream)
        let fallbackSkipped = MockFallbackResolver(resultURL: fallbackURL)
        let compositeLive = CompositeYouTubeAudioStreamResolver(
            primary: primaryLive,
            fallback: fallbackSkipped
        )
        #expect(await compositeLive.resolveAudioStreamURL(for: "live01") == nil)
        #expect(await primaryLive.resolveCallCount == 1)
        #expect(await fallbackSkipped.resolveCallCount == 0)

        // 3. Primary returns unavailable -> fallback is queried.
        let primaryUnavailable = MockDetailedResolver(outcome: .unavailable)
        let fallbackUsed = MockFallbackResolver(resultURL: fallbackURL)
        let compositeFallback = CompositeYouTubeAudioStreamResolver(
            primary: primaryUnavailable,
            fallback: fallbackUsed
        )
        #expect(await compositeFallback.resolveAudioStreamURL(for: "vid002") == fallbackURL)
        #expect(await primaryUnavailable.resolveCallCount == 1)
        #expect(await fallbackUsed.resolveCallCount == 1)
    }
}
