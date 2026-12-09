import Foundation

/// Value-type HTTP response payload returned by `HTTPClientProtocol`.
struct HTTPResponse: Equatable, Sendable {
    let data: Data
    let statusCode: Int
}

/// Abstraction over authenticated, rate-limited HTTP transport.
protocol HTTPClientProtocol: Sendable {
    func send(_ request: URLRequest) async throws(NetworkError) -> HTTPResponse
}

/// Actor-isolated `URLSession` client enforcing authorization before rate limiting and mapping Google API errors.
actor URLSessionHTTPClient: HTTPClientProtocol {
    static let defaultRequestTimeout: TimeInterval = 15
    static let defaultResourceTimeout: TimeInterval = 30

    private static let quotaExceededReasons: Set<String> = [
        "quotaexceeded",
        "dailylimitexceeded",
        "userratelimitexceeded"
    ]

    private let session: URLSession
    private let ownsSession: Bool
    private let authorizer: any APIRequestAuthorizer
    private let rateLimiter: RateLimiter

    init(
        session: URLSession? = nil,
        authorizer: any APIRequestAuthorizer,
        rateLimiter: RateLimiter = RateLimiter()
    ) {
        self.ownsSession = session == nil
        self.session = session ?? Self.makeDefaultSession()
        self.authorizer = authorizer
        self.rateLimiter = rateLimiter
    }

    deinit {
        if ownsSession {
            session.invalidateAndCancel()
        }
    }

    /// Authorizes, rate-limits, and executes `request`, converting all failures into typed `NetworkError` values.
    func send(_ request: URLRequest) async throws(NetworkError) -> HTTPResponse {
        guard !Task.isCancelled else {
            throw .cancelled
        }

        // Validate host allowlist and inject credentials before touching rate-limit budget or URLSession.
        var authorizedRequest = request
        do {
            try authorizer.authorize(&authorizedRequest)
        } catch {
            throw .security(error)
        }

        try await rateLimiter.acquire()

        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: authorizedRequest)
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
        case 403:
            let envelope = Self.decodeGoogleErrorEnvelope(from: data)
            if Self.isQuotaExceeded(envelope) {
                throw .quotaExceeded
            }
            throw .httpStatus(code: 403, message: Self.extractedMessage(from: envelope))
        case 429:
            let retryAfter = Self.parseRetryAfter(httpResponse.value(forHTTPHeaderField: "Retry-After"))
            throw .rateLimited(retryAfterSeconds: retryAfter)
        default:
            let envelope = Self.decodeGoogleErrorEnvelope(from: data)
            throw .httpStatus(
                code: httpResponse.statusCode,
                message: Self.extractedMessage(from: envelope)
            )
        }
    }

    private static func makeDefaultSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = defaultRequestTimeout
        configuration.timeoutIntervalForResource = defaultResourceTimeout
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = ["Accept": "application/json"]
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

    private static func decodeGoogleErrorEnvelope(from data: Data) -> GoogleAPIErrorEnvelope? {
        guard !data.isEmpty else {
            return nil
        }
        return try? JSONDecoder().decode(GoogleAPIErrorEnvelope.self, from: data)
    }

    private static func isQuotaExceeded(_ envelope: GoogleAPIErrorEnvelope?) -> Bool {
        guard let entries = envelope?.error?.errors else {
            return false
        }
        return entries.contains { entry in
            guard let reason = entry.reason else {
                return false
            }
            let normalized = reason.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return quotaExceededReasons.contains(normalized)
        }
    }

    private static func extractedMessage(from envelope: GoogleAPIErrorEnvelope?) -> String? {
        guard let message = envelope?.error?.message,
              !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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

private struct GoogleAPIErrorEnvelope: Decodable, Sendable {
    let error: Detail?

    struct Detail: Decodable, Sendable {
        let message: String?
        let errors: [Entry]?
    }

    struct Entry: Decodable, Sendable {
        let reason: String?
    }
}
