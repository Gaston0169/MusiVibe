import Foundation

/// Actor-isolated `URLSession` HTTP client for public HTTPS third-party APIs (such as Invidious instances).
///
/// Intentionally does NOT accept or invoke `APIRequestAuthorizer` so Google API keys and
/// iOS Bundle Identifiers can never leak to third-party hosts.
actor InvidiousHTTPClient: HTTPClientProtocol {
    static let defaultRequestTimeout: TimeInterval = 15
    static let defaultResourceTimeout: TimeInterval = 30

    private let session: URLSession
    private let ownsSession: Bool
    private let rateLimiter: RateLimiter

    init(
        session: URLSession? = nil,
        rateLimiter: RateLimiter = RateLimiter(capacity: 8, refillPerSecond: 4)
    ) {
        self.ownsSession = session == nil
        self.session = session ?? Self.makeDefaultSession()
        self.rateLimiter = rateLimiter
    }

    deinit {
        if ownsSession {
            session.invalidateAndCancel()
        }
    }

    /// Validates the URL against `.publicHTTPSAPI`, rate-limits, and executes `request` without attaching secrets.
    func send(_ request: URLRequest) async throws(NetworkError) -> HTTPResponse {
        guard !Task.isCancelled else {
            throw .cancelled
        }

        guard let url = request.url else {
            throw .security(.invalidURL)
        }

        do {
            _ = try URLValidator.validate(url, policy: .publicHTTPSAPI)
        } catch {
            throw .security(error)
        }

        try await rateLimiter.acquire()

        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch is CancellationError {
            throw .cancelled
        } catch let urlError as URLError {
            throw Self.mapURLError(urlError)
        } catch {
            throw .invalidResponse
        }

        guard !Task.isCancelled else {
            throw .cancelled
        }

        let (data, response) = result
        guard let httpResponse = response as? HTTPURLResponse else {
            throw .invalidResponse
        }

        switch httpResponse.statusCode {
        case 200...299:
            return HTTPResponse(data: data, statusCode: httpResponse.statusCode)
        case 429:
            let retryAfter = Self.parseRetryAfter(httpResponse.value(forHTTPHeaderField: "Retry-After"))
            throw .rateLimited(retryAfterSeconds: retryAfter)
        default:
            let message = Self.extractedErrorMessage(from: data)
            throw .httpStatus(code: httpResponse.statusCode, message: message)
        }
    }

    private static func makeDefaultSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = defaultRequestTimeout
        configuration.timeoutIntervalForResource = defaultResourceTimeout
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = [
            "Accept": "application/json",
            "User-Agent": "MusiVibe/1.0"
        ]
        return URLSession(configuration: configuration)
    }

    private static func mapURLError(_ error: URLError) -> NetworkError {
        switch error.code {
        case .cancelled:
            return .cancelled
        case .timedOut:
            return .timeout
        case .notConnectedToInternet,
             .networkConnectionLost,
             .dataNotAllowed,
             .internationalRoamingOff,
             .cannotFindHost,
             .cannotConnectToHost,
             .dnsLookupFailed:
            return .offline
        default:
            return .httpStatus(code: error.errorCode, message: error.localizedDescription)
        }
    }

    private static func extractedErrorMessage(from data: Data) -> String? {
        guard !data.isEmpty,
              let envelope = try? JSONDecoder().decode(InvidiousErrorEnvelope.self, from: data),
              let message = envelope.error?.trimmingCharacters(in: .whitespacesAndNewlines),
              !message.isEmpty
        else {
            return nil
        }
        return message
    }

    private static func parseRetryAfter(_ rawValue: String?) -> TimeInterval? {
        guard let rawValue else {
            return nil
        }
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let seconds = TimeInterval(trimmed),
              seconds.isFinite,
              seconds >= 0
        else {
            return nil
        }
        return seconds
    }
}

private struct InvidiousErrorEnvelope: Decodable, Sendable {
    let error: String?
}
