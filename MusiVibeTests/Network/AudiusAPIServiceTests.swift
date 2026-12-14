import Foundation
import Synchronization
import Testing
@testable import MusiVibe

@Suite("AudiusAPIServiceTests")
struct AudiusAPIServiceTests {
    private static func makeCacheDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusiVibe-AudiusAPIServiceTests-\(UUID().uuidString)", isDirectory: true)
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

    private func makeStubSession(
        testID: String,
        handler: @escaping AudiusStubURLProtocol.Handler
    ) -> URLSession {
        AudiusStubURLProtocol.register(id: testID, handler: handler)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AudiusStubURLProtocol.self]
        configuration.httpAdditionalHeaders = [
            "Accept": "application/json",
            AudiusStubURLProtocol.testIDHeader: testID
        ]
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }

    // MARK: - AudiusEndpoint

    @Test func endpointBuildsValidatedTrendingSearchAndStreamURLsWithStrictSanitization() throws {
        let defaultTrending = try AudiusEndpoint.trendingTracks()
        #expect(defaultTrending.httpMethod == "GET")
        #expect(defaultTrending.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(defaultTrending.url?.scheme == "https")
        #expect(defaultTrending.url?.host(percentEncoded: false) == "api.audius.co")
        #expect(defaultTrending.url?.path(percentEncoded: false) == "/v1/tracks/trending")
        let defaultParams = try Self.queryMap(for: defaultTrending)
        #expect(defaultParams["app_name"] == "MusiVibe")
        #expect(defaultParams["time"] == "week")
        #expect(defaultParams["limit"] == "25")
        #expect(defaultParams["genre"] == nil)

        let genreTrending = try AudiusEndpoint.trendingTracks(genre: "  R&B/Soul  ", limit: 99)
        let genreURL = try #require(genreTrending.url)
        #expect(genreURL.absoluteString.contains("genre=R%26B%2FSoul"))
        let genreParams = try Self.queryMap(for: genreTrending)
        #expect(genreParams["genre"] == "R&B/Soul")
        #expect(genreParams["limit"] == "50")

        let blankGenreLowLimit = try AudiusEndpoint.trendingTracks(genre: "   \n ", limit: 0)
        let blankGenreParams = try Self.queryMap(for: blankGenreLowLimit)
        #expect(blankGenreParams["genre"] == nil)
        #expect(blankGenreParams["limit"] == "1")

        let searchRequest = try AudiusEndpoint.searchTracks(query: "  AC+DC   & Friends\n", limit: 80)
        #expect(searchRequest.httpMethod == "GET")
        #expect(searchRequest.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(searchRequest.url?.path(percentEncoded: false) == "/v1/tracks/search")
        let searchURL = try #require(searchRequest.url)
        #expect(searchURL.absoluteString.contains("query=AC%2BDC%20%26%20Friends"))
        let searchParams = try Self.queryMap(for: searchRequest)
        #expect(searchParams["query"] == "AC+DC & Friends")
        #expect(searchParams["app_name"] == "MusiVibe")
        #expect(searchParams["limit"] == "50")

        #expect(throws: NetworkError.security(.inputTooShort(minimum: 2))) {
            _ = try AudiusEndpoint.searchTracks(query: "a")
        }
        #expect(throws: NetworkError.security(.emptyInput)) {
            _ = try AudiusEndpoint.searchTracks(query: "   \n\t ")
        }

        #expect(AudiusEndpoint.sanitizeTrackID("  D7KyD_1-9  ") == "D7KyD_1-9")
        #expect(AudiusEndpoint.sanitizeTrackID(String(repeating: "a", count: 64))?.count == 64)
        #expect(AudiusEndpoint.sanitizeTrackID(String(repeating: "a", count: 65)) == nil)
        #expect(AudiusEndpoint.sanitizeTrackID("") == nil)
        #expect(AudiusEndpoint.sanitizeTrackID("   ") == nil)
        #expect(AudiusEndpoint.sanitizeTrackID("../etc/passwd") == nil)
        #expect(AudiusEndpoint.sanitizeTrackID("abc/def") == nil)
        #expect(AudiusEndpoint.sanitizeTrackID("abc?app_name=evil") == nil)
        #expect(AudiusEndpoint.sanitizeTrackID("abc def") == nil)
        #expect(AudiusEndpoint.sanitizeTrackID("étoile") == nil)

        let streamURL = try #require(AudiusEndpoint.streamURL(trackID: " D7KyD "))
        #expect(streamURL.absoluteString == "https://api.audius.co/v1/tracks/D7KyD/stream?app_name=MusiVibe")
        #expect(AudiusEndpoint.streamURL(trackID: "../bad") == nil)
        #expect(AudiusEndpoint.streamURL(trackID: "") == nil)
    }

    // MARK: - AudiusDTOs

    @Test func dtoMapsValidStreamableTracksFiltersUnstreamableAndValidatesArtwork() throws {
        let json = #"""
        {
          "data": [
            {
              "id": "track_1",
              "title": "  Midnight Drive  ",
              "duration": 215.5,
              "genre": "Electronic",
              "mood": "Chill",
              "is_streamable": true,
              "artwork": {
                "150x150": "https://creatornode.audius.co/art/150.jpg",
                "480x480": "https://creatornode.audius.co/art/480.jpg",
                "1000x1000": "https://creatornode.audius.co/art/1000.jpg"
              },
              "user": {
                "id": "u1",
                "name": "  Synth Artist ",
                "handle": "synthhandle"
              }
            },
            {
              "id": "track_blocked",
              "title": "Not Streamable",
              "duration": 180,
              "is_streamable": false,
              "user": { "name": "Blocked Artist" }
            },
            {
              "id": "track_fallback",
              "title": "Handle Only",
              "duration": 0,
              "artwork": {
                "480x480": "https://evil.example.com/spoof.jpg",
                "1000x1000": "http://creatornode.audius.co/insecure.jpg",
                "150x150": "https://creatornode2.audius.co/art/150.jpg"
              },
              "user": {
                "name": "   ",
                "handle": "  indie_dev  "
              }
            },
            {
              "id": "track_no_user",
              "title": "Anonymous Beat",
              "duration": -12,
              "artwork": {
                "480x480": "https://evil-audius.co/spoof.jpg"
              }
            },
            {
              "id": "../injected",
              "title": "Malicious ID",
              "duration": 120,
              "is_streamable": true
            },
            {
              "id": "track_blank_title",
              "title": "   ",
              "duration": 120,
              "is_streamable": true
            }
          ]
        }
        """#

        let response = try JSONDecoder().decode(AudiusTrackListResponse.self, from: Data(json.utf8))
        let tracks = (response.data ?? []).compactMap { $0.toTrack() }

        #expect(tracks.count == 3)

        #expect(tracks[0].id == "audius:track_1")
        #expect(tracks[0].title == "Midnight Drive")
        #expect(tracks[0].artistName == "Synth Artist")
        #expect(tracks[0].artistChannelID == nil)
        #expect(tracks[0].durationSeconds == 215.5)
        #expect(tracks[0].isEmbeddable == true)
        #expect(tracks[0].artworkURL?.absoluteString == "https://creatornode.audius.co/art/480.jpg")
        #expect(
            tracks[0].source
                == .directAudio(url: try #require(URL(string: "https://api.audius.co/v1/tracks/track_1/stream?app_name=MusiVibe")))
        )

        #expect(tracks[1].id == "audius:track_fallback")
        #expect(tracks[1].artistName == "indie_dev")
        #expect(tracks[1].durationSeconds == nil)
        #expect(tracks[1].artworkURL?.absoluteString == "https://creatornode2.audius.co/art/150.jpg")

        #expect(tracks[2].id == "audius:track_no_user")
        #expect(tracks[2].artistName == "Audius")
        #expect(tracks[2].durationSeconds == nil)
        #expect(tracks[2].artworkURL == nil)
    }

    // MARK: - PassthroughPublicAPIAuthorizer & Zero Credential Leakage

    @Test func passthroughAuthorizerSendsZeroAPIKeyOrBundleHeaderAndSecretsAuthorizerRejectsAudius() async throws {
        let passthrough = PassthroughPublicAPIAuthorizer()
        #expect(passthrough.isConfigured == true)

        var audiusRequest = try AudiusEndpoint.trendingTracks()
        try passthrough.authorize(&audiusRequest)
        let audiusParams = try Self.queryMap(for: audiusRequest)
        #expect(audiusParams["key"] == nil)
        #expect(audiusRequest.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier") == nil)

        var evilRequest = URLRequest(url: try #require(URL(string: "https://evil.example.com/v1/tracks")))
        #expect(throws: SecurityError.disallowedHost("evil.example.com")) {
            try passthrough.authorize(&evilRequest)
        }

        var nilURLRequest = URLRequest(url: try #require(URL(string: "https://api.audius.co/v1/tracks")))
        nilURLRequest.url = nil
        #expect(throws: SecurityError.invalidURL) {
            try passthrough.authorize(&nilURLRequest)
        }

        // Defense in depth: YouTube SecretsConfigAuthorizer must NEVER leak YOUTUBE_API_KEY to api.audius.co.
        let secretsAuthorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "SUPER_SECRET_YT_KEY"],
            bundleIdentifier: "com.musivibe.ios"
        )
        var secretTestRequest = try AudiusEndpoint.trendingTracks()
        #expect(throws: SecurityError.disallowedHost("api.audius.co")) {
            try secretsAuthorizer.authorize(&secretTestRequest)
        }
        #expect(secretTestRequest.url?.absoluteString.contains("SUPER_SECRET_YT_KEY") == false)
        #expect(secretTestRequest.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier") == nil)

        // End-to-end URLSessionHTTPClient + PassthroughPublicAPIAuthorizer check via stubbed URLProtocol.
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let capturedRequest = AudiusLockedBox<URLRequest?>(nil)
        let testID = UUID().uuidString
        let fallbackURL = try #require(URL(string: "https://api.audius.co/v1/tracks/trending"))
        let payload = Data(#"{"data":[{"id":"pub1","title":"Open Wave","is_streamable":true,"user":{"name":"DJ"}}]}"#.utf8)
        let session = makeStubSession(testID: testID) { request in
            capturedRequest.withLock { $0 = request }
            let url = request.url ?? fallbackURL
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: nil
            ) else {
                throw URLError(.badServerResponse)
            }
            return (response, payload)
        }
        defer {
            AudiusStubURLProtocol.unregister(id: testID)
            session.invalidateAndCancel()
        }

        let service = AudiusAPIService.makeDefault(
            session: session,
            rateLimiter: RateLimiter(capacity: 5, refillPerSecond: 2, timeProvider: TestClock()),
            cache: APICache(directoryURL: cacheDir, maxMemoryEntries: 20, timeProvider: TestClock())
        )
        let tracks = try await service.fetchTrendingTracks()
        #expect(tracks.map(\.id) == ["audius:pub1"])

        let sent = try #require(capturedRequest.withLock { $0 })
        let sentParams = try Self.queryMap(for: sent)
        #expect(sent.url?.host(percentEncoded: false) == "api.audius.co")
        #expect(sentParams["key"] == nil)
        #expect(sent.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier") == nil)
        #expect(sent.value(forHTTPHeaderField: "Accept") == "application/json")
    }

    // MARK: - AudiusAPIService Caching, Coalescing & Typed Errors

    @Test func trendingAndSearchCacheForExpectedTTLsAndIsolateByGenreAndQuery() async throws {
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let clock = TestClock()
        let cache = APICache(directoryURL: cacheDir, maxMemoryEntries: 50, timeProvider: clock)
        let client = AudiusMockHTTPClient()

        let allTrendingJSON = #"""
        {
          "data": [
            {
              "id": "t1",
              "title": "Pulse",
              "duration": 200,
              "is_streamable": true,
              "user": { "name": "Wave" }
            }
          ]
        }
        """#

        let electronicJSON = #"""
        {
          "data": [
            {
              "id": "e1",
              "title": "Neon",
              "duration": 185,
              "is_streamable": true,
              "user": { "name": "Grid" }
            }
          ]
        }
        """#

        let searchJSON = #"""
        {
          "data": [
            {
              "id": "s1",
              "title": "Starlight",
              "duration": 240,
              "is_streamable": true,
              "user": { "name": "Nova" }
            }
          ]
        }
        """#

        await client.enqueue(
            .success(Self.makeJSONResponse(allTrendingJSON)),
            .success(Self.makeJSONResponse(electronicJSON)),
            .success(Self.makeJSONResponse(allTrendingJSON)),
            .success(Self.makeJSONResponse(searchJSON)),
            .success(Self.makeJSONResponse(searchJSON))
        )

        let service = AudiusAPIService(httpClient: client, cache: cache)

        let trending = try await service.fetchTrendingTracks()
        #expect(trending.map(\.id) == ["audius:t1"])
        #expect(await client.requestCount() == 1)

        let catalog: any AudiusCatalogService = service
        let cachedViaProtocol = try await catalog.fetchTrendingTracks()
        #expect(cachedViaProtocol == trending)
        #expect(await client.requestCount() == 1)

        // Different genre uses an isolated cache entry.
        let electronic = try await service.fetchTrendingTracks(genre: " Electronic ")
        #expect(electronic.map(\.id) == ["audius:e1"])
        #expect(await client.requestCount() == 2)

        // Still cached before 6-hour trending TTL expires.
        clock.advance(by: 5 * 3600 + 59 * 60)
        #expect(try await service.fetchTrendingTracks(genre: nil) == trending)
        #expect(try await service.fetchTrendingTracks(genre: "electronic") == electronic)
        #expect(await client.requestCount() == 2)

        // Expires after 6 hours.
        clock.advance(by: 61)
        let refreshedTrending = try await service.fetchTrendingTracks()
        #expect(refreshedTrending == trending)
        #expect(await client.requestCount() == 3)

        // Search caches for 30 minutes case-insensitively.
        let searchFirst = try await service.searchTracks(query: "  Synth   Wave ")
        #expect(searchFirst.map(\.id) == ["audius:s1"])
        #expect(await client.requestCount() == 4)

        clock.advance(by: 29 * 60)
        let searchCached = try await service.searchTracks(query: "synth wave")
        #expect(searchCached == searchFirst)
        #expect(await client.requestCount() == 4)

        clock.advance(by: 61)
        let searchRefreshed = try await service.searchTracks(query: "synth wave")
        #expect(searchRefreshed == searchFirst)
        #expect(await client.requestCount() == 5)
    }

    @Test func concurrentIdenticalTrendingRequestsCoalesceIntoSingleHTTPCall() async throws {
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let clock = TestClock()
        let cache = APICache(directoryURL: cacheDir, maxMemoryEntries: 50, timeProvider: clock)
        let client = AudiusMockHTTPClient()
        let barrier = AudiusCoalesceBarrier()

        let trendingJSON = #"""
        {
          "data": [
            {
              "id": "coal_1",
              "title": "Coalesced Stream",
              "duration": 180,
              "is_streamable": true,
              "user": { "name": "Studio" }
            }
          ]
        }
        """#

        await client.enableGate()
        await client.setHandler { _, _ in
            Self.makeJSONResponse(trendingJSON)
        }

        let service = AudiusAPIService(
            httpClient: client,
            cache: cache,
            onCoalesced: { _ in
                await barrier.record()
            }
        )

        let first = Task {
            try await service.fetchTrendingTracks()
        }
        await client.waitUntilGateEntered()

        let second = Task {
            try await service.fetchTrendingTracks()
        }
        await barrier.waitUntilCount(1)
        #expect(await client.requestCount() == 1)
        #expect(await barrier.count() == 1)

        await client.releaseGate()

        let firstTracks = try await first.value
        let secondTracks = try await second.value
        #expect(firstTracks == secondTracks)
        #expect(firstTracks.map(\.id) == ["audius:coal_1"])
        #expect(await client.requestCount() == 1)
    }

    @Test func typedNetworkErrorsAndInvalidInputsAreNotCachedAndRetrySucceeds() async throws {
        let cacheDir = try Self.makeCacheDirectory()
        defer { try? FileManager.default.removeItem(at: cacheDir) }

        let clock = TestClock()
        let cache = APICache(directoryURL: cacheDir, maxMemoryEntries: 50, timeProvider: clock)
        let client = AudiusMockHTTPClient()

        let recoveredJSON = #"""
        {
          "data": [
            {
              "id": "ok_1",
              "title": "Recovered Track",
              "duration": 150,
              "is_streamable": true,
              "user": { "name": "Artist" }
            }
          ]
        }
        """#

        await client.enqueue(
            .failure(.offline),
            .failure(.httpStatus(code: 500, message: "Internal Server Error")),
            .failure(.rateLimited(retryAfterSeconds: 30)),
            .success(HTTPResponse(data: Data("invalid-json".utf8), statusCode: 200)),
            .success(Self.makeJSONResponse(recoveredJSON))
        )

        let service = AudiusAPIService(httpClient: client, cache: cache)

        // Invalid search inputs fail fast before touching HTTPClient.
        await #expect(throws: NetworkError.security(.inputTooShort(minimum: 2))) {
            _ = try await service.searchTracks(query: "x")
        }
        await #expect(throws: NetworkError.security(.emptyInput)) {
            _ = try await service.searchTracks(query: "   ")
        }
        #expect(await client.requestCount() == 0)

        await #expect(throws: NetworkError.offline) {
            _ = try await service.fetchTrendingTracks()
        }
        await #expect(throws: NetworkError.httpStatus(code: 500, message: "Internal Server Error")) {
            _ = try await service.fetchTrendingTracks()
        }
        await #expect(throws: NetworkError.rateLimited(retryAfterSeconds: 30)) {
            _ = try await service.fetchTrendingTracks()
        }
        await #expect(throws: NetworkError.decodingFailed) {
            _ = try await service.fetchTrendingTracks()
        }
        #expect(await client.requestCount() == 4)

        let recovered = try await service.fetchTrendingTracks()
        #expect(recovered.map(\.id) == ["audius:ok_1"])
        #expect(await client.requestCount() == 5)

        let cached = try await service.fetchTrendingTracks()
        #expect(cached == recovered)
        #expect(await client.requestCount() == 5)
    }
}

private actor AudiusMockHTTPClient: HTTPClientProtocol {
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

private actor AudiusCoalesceBarrier {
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

private final class AudiusStubURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    static let testIDHeader = "X-MusiVibe-Audius-Test-ID"
    private static let handlers = Mutex<[String: Handler]>([:])

    static func register(id: String, handler: @escaping Handler) {
        handlers.withLock { $0[id] = handler }
    }

    static func unregister(id: String) {
        handlers.withLock {
            _ = $0.removeValue(forKey: id)
        }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let testID = request.value(forHTTPHeaderField: Self.testIDHeader),
              let handler = Self.handlers.withLock({ $0[testID] })
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private final class AudiusLockedBox<Value: Sendable>: Sendable {
    private let storage: Mutex<Value>

    init(_ initialValue: Value) {
        self.storage = Mutex(initialValue)
    }

    func withLock<Result: Sendable, E: Error>(
        _ body: (inout sending Value) throws(E) -> sending Result
    ) throws(E) -> sending Result {
        try storage.withLock(body)
    }
}
