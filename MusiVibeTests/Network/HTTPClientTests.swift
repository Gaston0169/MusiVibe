import Foundation
import Synchronization
import Testing
@testable import MusiVibe

@Suite("HTTPClientTests")
struct HTTPClientTests {
    private static let testAPIKey = "TEST_YOUTUBE_API_KEY_VALUE"
    private static let testBundleID = "com.musivibe.ios"

    private static func makeValidAuthorizer() -> SecretsConfigAuthorizer {
        SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": testAPIKey],
            bundleIdentifier: testBundleID
        )
    }

    private static func makeMissingKeyAuthorizer() -> SecretsConfigAuthorizer {
        SecretsConfigAuthorizer(
            infoDictionary: [:],
            bundleIdentifier: testBundleID
        )
    }

    private static func makeTestURL(
        _ string: String = "https://www.googleapis.com/youtube/v3/videos?part=snippet"
    ) throws -> URL {
        try #require(URL(string: string))
    }

    private static func makeHTTPResponse(
        url: URL,
        statusCode: Int,
        headers: [String: String]? = nil
    ) throws -> HTTPURLResponse {
        try #require(
            HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: headers
            )
        )
    }

    private func makeTestSession(
        testID: String,
        handler: @escaping StubURLProtocol.Handler
    ) -> URLSession {
        StubURLProtocol.register(id: testID, handler: handler)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        configuration.httpAdditionalHeaders = [
            "Accept": "application/json",
            StubURLProtocol.testIDHeader: testID
        ]
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }

    @Test func successful200AuthorizesRequestAndReturnsResponse() async throws {
        #expect(URLSessionHTTPClient.defaultRequestTimeout == 15)
        #expect(URLSessionHTTPClient.defaultResourceTimeout == 30)

        let targetURL = try Self.makeTestURL()
        let expectedData = Data("{\"items\":[{\"id\":\"track-1\"}]}".utf8)
        let testID = UUID().uuidString
        let invocationCount = LockedBox(0)
        let capturedRequest = LockedBox<URLRequest?>(nil)
        let clock = TestClock()
        let rateLimiter = RateLimiter(capacity: 5, refillPerSecond: 2, timeProvider: clock)

        let session = makeTestSession(testID: testID) { request in
            invocationCount.withLock { $0 += 1 }
            capturedRequest.withLock { $0 = request }
            let url = request.url ?? targetURL
            guard let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: nil
            ) else {
                throw URLError(.badServerResponse)
            }
            return (response, expectedData)
        }
        defer {
            StubURLProtocol.unregister(id: testID)
            session.invalidateAndCancel()
        }

        let client: any HTTPClientProtocol = URLSessionHTTPClient(
            session: session,
            authorizer: Self.makeValidAuthorizer(),
            rateLimiter: rateLimiter
        )

        let httpResponse = try await client.send(URLRequest(url: targetURL))
        #expect(httpResponse == HTTPResponse(data: expectedData, statusCode: 200))
        #expect(invocationCount.withLock { $0 } == 1)
        #expect(await rateLimiter.availableTokens() == 4)

        let sentRequest = try #require(capturedRequest.withLock { $0 })
        let sentURL = try #require(sentRequest.url)
        let components = try #require(URLComponents(url: sentURL, resolvingAgainstBaseURL: false))
        #expect(components.queryItems?.first(where: { $0.name == "key" })?.value == Self.testAPIKey)
        #expect(sentRequest.value(forHTTPHeaderField: "X-Ios-Bundle-Identifier") == Self.testBundleID)
        #expect(sentRequest.value(forHTTPHeaderField: "Accept") == "application/json")
    }

    @Test func http403QuotaExceededAndDailyLimitMapToQuotaExceeded() async throws {
        let targetURL = try Self.makeTestURL()
        let reasons = ["quotaExceeded", "QUOTAEXCEEDED", "dailyLimitExceeded", "userRateLimitExceeded"]

        for reason in reasons {
            let testID = UUID().uuidString
            let body = Data(
                "{\"error\":{\"code\":403,\"message\":\"Quota exceeded\",\"errors\":[{\"reason\":\"\(reason)\"}]}}".utf8
            )
            let stubResponse = try Self.makeHTTPResponse(url: targetURL, statusCode: 403)
            let session = makeTestSession(testID: testID) { _ in
                (stubResponse, body)
            }
            defer {
                StubURLProtocol.unregister(id: testID)
                session.invalidateAndCancel()
            }

            let client = URLSessionHTTPClient(
                session: session,
                authorizer: Self.makeValidAuthorizer(),
                rateLimiter: RateLimiter(timeProvider: TestClock())
            )

            await #expect(throws: NetworkError.quotaExceeded) {
                _ = try await client.send(URLRequest(url: targetURL))
            }
        }
    }

    @Test func http403KeyInvalidMapsToHTTPStatusNotQuotaExceeded() async throws {
        let targetURL = try Self.makeTestURL()
        let keyInvalidBody = Data(
            "{\"error\":{\"code\":403,\"message\":\"API key not valid.\",\"errors\":[{\"reason\":\"keyInvalid\"}]}}".utf8
        )
        let keyInvalidResponse = try Self.makeHTTPResponse(url: targetURL, statusCode: 403)
        let keyInvalidTestID = UUID().uuidString
        let keyInvalidSession = makeTestSession(testID: keyInvalidTestID) { _ in
            (keyInvalidResponse, keyInvalidBody)
        }
        defer {
            StubURLProtocol.unregister(id: keyInvalidTestID)
            keyInvalidSession.invalidateAndCancel()
        }

        let client = URLSessionHTTPClient(
            session: keyInvalidSession,
            authorizer: Self.makeValidAuthorizer(),
            rateLimiter: RateLimiter(timeProvider: TestClock())
        )

        await #expect(throws: NetworkError.httpStatus(code: 403, message: "API key not valid.")) {
            _ = try await client.send(URLRequest(url: targetURL))
        }

        let unparseableTestID = UUID().uuidString
        let unparseableResponse = try Self.makeHTTPResponse(url: targetURL, statusCode: 403)
        let unparseableSession = makeTestSession(testID: unparseableTestID) { _ in
            (unparseableResponse, Data("Forbidden".utf8))
        }
        defer {
            StubURLProtocol.unregister(id: unparseableTestID)
            unparseableSession.invalidateAndCancel()
        }

        let fallbackClient = URLSessionHTTPClient(
            session: unparseableSession,
            authorizer: Self.makeValidAuthorizer(),
            rateLimiter: RateLimiter(timeProvider: TestClock())
        )

        await #expect(throws: NetworkError.httpStatus(code: 403, message: nil)) {
            _ = try await fallbackClient.send(URLRequest(url: targetURL))
        }
    }

    @Test func http429ParsesNumericRetryAfterHeader() async throws {
        let targetURL = try Self.makeTestURL()
        let cases: [(headers: [String: String]?, expected: TimeInterval?)] = [
            (["Retry-After": "45"], 45),
            (["Retry-After": " 12.5 "], 12.5),
            (["Retry-After": "0"], 0),
            (nil, nil),
            (["Retry-After": "Wed, 21 Oct 2015 07:28:00 GMT"], nil),
            (["Retry-After": "not-a-number"], nil),
            (["Retry-After": "-5"], nil),
            (["Retry-After": "NaN"], nil),
            (["Retry-After": "Infinity"], nil)
        ]

        for testCase in cases {
            let testID = UUID().uuidString
            let stubResponse = try Self.makeHTTPResponse(
                url: targetURL,
                statusCode: 429,
                headers: testCase.headers
            )
            let session = makeTestSession(testID: testID) { _ in
                (stubResponse, Data())
            }
            defer {
                StubURLProtocol.unregister(id: testID)
                session.invalidateAndCancel()
            }

            let client = URLSessionHTTPClient(
                session: session,
                authorizer: Self.makeValidAuthorizer(),
                rateLimiter: RateLimiter(timeProvider: TestClock())
            )

            await #expect(throws: NetworkError.rateLimited(retryAfterSeconds: testCase.expected)) {
                _ = try await client.send(URLRequest(url: targetURL))
            }
        }
    }

    @Test func http500MapsToHTTPStatusWithParsedMessage() async throws {
        let targetURL = try Self.makeTestURL()
        let testID = UUID().uuidString
        let errorBody = Data("{\"error\":{\"code\":500,\"message\":\"Backend Error\"}}".utf8)
        let stubResponse = try Self.makeHTTPResponse(url: targetURL, statusCode: 500)
        let session = makeTestSession(testID: testID) { _ in
            (stubResponse, errorBody)
        }
        defer {
            StubURLProtocol.unregister(id: testID)
            session.invalidateAndCancel()
        }

        let client = URLSessionHTTPClient(
            session: session,
            authorizer: Self.makeValidAuthorizer(),
            rateLimiter: RateLimiter(timeProvider: TestClock())
        )

        await #expect(throws: NetworkError.httpStatus(code: 500, message: "Backend Error")) {
            _ = try await client.send(URLRequest(url: targetURL))
        }

        let plainTestID = UUID().uuidString
        let plainResponse = try Self.makeHTTPResponse(url: targetURL, statusCode: 502)
        let plainSession = makeTestSession(testID: plainTestID) { _ in
            (plainResponse, Data("Bad Gateway".utf8))
        }
        defer {
            StubURLProtocol.unregister(id: plainTestID)
            plainSession.invalidateAndCancel()
        }

        let plainClient = URLSessionHTTPClient(
            session: plainSession,
            authorizer: Self.makeValidAuthorizer(),
            rateLimiter: RateLimiter(timeProvider: TestClock())
        )

        await #expect(throws: NetworkError.httpStatus(code: 502, message: nil)) {
            _ = try await plainClient.send(URLRequest(url: targetURL))
        }
    }

    @Test func transportErrorsMapToOfflineTimeoutAndCancelled() async throws {
        let targetURL = try Self.makeTestURL()
        let cases: [(code: URLError.Code, expected: NetworkError)] = [
            (.notConnectedToInternet, .offline),
            (.networkConnectionLost, .offline),
            (.dataNotAllowed, .offline),
            (.internationalRoamingOff, .offline),
            (.cannotFindHost, .offline),
            (.cannotConnectToHost, .offline),
            (.dnsLookupFailed, .offline),
            (.timedOut, .timeout),
            (.cancelled, .cancelled)
        ]

        for testCase in cases {
            let testID = UUID().uuidString
            let errorCode = testCase.code
            let session = makeTestSession(testID: testID) { _ in
                throw URLError(errorCode)
            }
            defer {
                StubURLProtocol.unregister(id: testID)
                session.invalidateAndCancel()
            }

            let client = URLSessionHTTPClient(
                session: session,
                authorizer: Self.makeValidAuthorizer(),
                rateLimiter: RateLimiter(timeProvider: TestClock())
            )

            await #expect(throws: testCase.expected) {
                _ = try await client.send(URLRequest(url: targetURL))
            }
        }
    }

    @Test func unauthorizedOrDisallowedHostFailsBeforeNetworkAndRateLimiter() async throws {
        let validURL = try Self.makeTestURL()
        let missingKeyTestID = UUID().uuidString
        let missingKeyStubCalls = LockedBox(0)
        let missingKeyRateLimiter = RateLimiter(capacity: 5, refillPerSecond: 2, timeProvider: TestClock())
        let missingKeySession = makeTestSession(testID: missingKeyTestID) { _ in
            missingKeyStubCalls.withLock { $0 += 1 }
            throw URLError(.badServerResponse)
        }
        defer {
            StubURLProtocol.unregister(id: missingKeyTestID)
            missingKeySession.invalidateAndCancel()
        }

        let missingKeyClient = URLSessionHTTPClient(
            session: missingKeySession,
            authorizer: Self.makeMissingKeyAuthorizer(),
            rateLimiter: missingKeyRateLimiter
        )

        await #expect(throws: NetworkError.security(.missingAPIKey)) {
            _ = try await missingKeyClient.send(URLRequest(url: validURL))
        }
        #expect(missingKeyStubCalls.withLock { $0 } == 0)
        #expect(await missingKeyRateLimiter.availableTokens() == 5)

        let evilURL = try Self.makeTestURL("https://evil.example.com/v3")
        let disallowedTestID = UUID().uuidString
        let disallowedStubCalls = LockedBox(0)
        let disallowedRateLimiter = RateLimiter(capacity: 5, refillPerSecond: 2, timeProvider: TestClock())
        let disallowedSession = makeTestSession(testID: disallowedTestID) { _ in
            disallowedStubCalls.withLock { $0 += 1 }
            throw URLError(.badServerResponse)
        }
        defer {
            StubURLProtocol.unregister(id: disallowedTestID)
            disallowedSession.invalidateAndCancel()
        }

        let disallowedHostClient = URLSessionHTTPClient(
            session: disallowedSession,
            authorizer: Self.makeValidAuthorizer(),
            rateLimiter: disallowedRateLimiter
        )

        await #expect(throws: NetworkError.security(.disallowedHost("evil.example.com"))) {
            _ = try await disallowedHostClient.send(URLRequest(url: evilURL))
        }
        #expect(disallowedStubCalls.withLock { $0 } == 0)
        #expect(await disallowedRateLimiter.availableTokens() == 5)

        let defaultSessionClient = URLSessionHTTPClient(authorizer: Self.makeMissingKeyAuthorizer())
        await #expect(throws: NetworkError.security(.missingAPIKey)) {
            _ = try await defaultSessionClient.send(URLRequest(url: validURL))
        }
    }

    @Test func preCancelledTaskFailsBeforeAuthorizingRateLimitingOrNetworking() async throws {
        let targetURL = try Self.makeTestURL()
        let testID = UUID().uuidString
        let stubCalls = LockedBox(0)
        let rateLimiter = RateLimiter(capacity: 5, refillPerSecond: 2, timeProvider: TestClock())
        let session = makeTestSession(testID: testID) { _ in
            stubCalls.withLock { $0 += 1 }
            throw URLError(.badServerResponse)
        }
        defer {
            StubURLProtocol.unregister(id: testID)
            session.invalidateAndCancel()
        }

        let client = URLSessionHTTPClient(
            session: session,
            authorizer: Self.makeValidAuthorizer(),
            rateLimiter: rateLimiter
        )
        let gate = CancellationGate()

        let task = Task {
            await gate.wait()
            return try await client.send(URLRequest(url: targetURL))
        }
        task.cancel()
        await gate.open()

        await #expect(throws: NetworkError.cancelled) {
            _ = try await task.value
        }
        #expect(stubCalls.withLock { $0 } == 0)
        #expect(await rateLimiter.availableTokens() == 5)
    }

    @Test func unmappedURLErrorAndGenericErrorMapToHTTPStatusAndInvalidResponse() async throws {
        let targetURL = try Self.makeTestURL()

        let urlErrorTestID = UUID().uuidString
        let urlErrorSession = makeTestSession(testID: urlErrorTestID) { _ in
            throw URLError(.badServerResponse)
        }
        defer {
            StubURLProtocol.unregister(id: urlErrorTestID)
            urlErrorSession.invalidateAndCancel()
        }

        let urlErrorClient = URLSessionHTTPClient(
            session: urlErrorSession,
            authorizer: Self.makeValidAuthorizer(),
            rateLimiter: RateLimiter(timeProvider: TestClock())
        )

        do {
            _ = try await urlErrorClient.send(URLRequest(url: targetURL))
            Issue.record("Expected NetworkError.httpStatus for URLError.badServerResponse")
        } catch {
            guard case .httpStatus(let code, let message) = error else {
                Issue.record("Expected .httpStatus, got \(error)")
                return
            }
            #expect(code == URLError.Code.badServerResponse.rawValue)
            #expect(message != nil)
        }

        enum NonURLError: Error, Sendable {
            case unexpected
        }
        let genericTestID = UUID().uuidString
        let genericSession = makeTestSession(testID: genericTestID) { _ in
            throw NonURLError.unexpected
        }
        defer {
            StubURLProtocol.unregister(id: genericTestID)
            genericSession.invalidateAndCancel()
        }

        let genericClient = URLSessionHTTPClient(
            session: genericSession,
            authorizer: Self.makeValidAuthorizer(),
            rateLimiter: RateLimiter(timeProvider: TestClock())
        )

        await #expect(throws: NetworkError.invalidResponse) {
            _ = try await genericClient.send(URLRequest(url: targetURL))
        }
    }
}

private final class StubURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    static let testIDHeader = "X-MusiVibe-Test-ID"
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

private final class LockedBox<Value: Sendable>: Sendable {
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

private actor CancellationGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen {
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume()
        }
    }
}
