import Foundation

/// Public API authorizer validating `.api` URL policy without injecting any API keys or bundle headers.
struct PassthroughPublicAPIAuthorizer: APIRequestAuthorizer {
    var isConfigured: Bool { true }

    func authorize(_ request: inout URLRequest) throws(SecurityError) {
        guard let url = request.url else {
            throw .invalidURL
        }
        _ = try URLValidator.validate(url, policy: .api)
    }
}

/// Abstraction for fetching and searching Audius Public API v1 tracks with typed `NetworkError` failures.
protocol AudiusCatalogService: Sendable {
    func fetchTrendingTracks(genre: String?) async throws(NetworkError) -> [Track]
    func searchTracks(query: String) async throws(NetworkError) -> [Track]
}

extension AudiusCatalogService {
    func fetchTrendingTracks() async throws(NetworkError) -> [Track] {
        try await fetchTrendingTracks(genre: nil)
    }
}

/// Actor client for Audius Public API v1 with TTL caching and single-flight request coalescing.
actor AudiusAPIService: AudiusCatalogService {
    static let trendingTTL: TimeInterval = 6 * 3600
    static let searchTTL: TimeInterval = 30 * 60

    private struct InFlightEntry: Sendable {
        let id: UUID
        let task: Task<Data, any Error>
    }

    private let httpClient: any HTTPClientProtocol
    private let cache: APICache
    private let onCoalesced: (@Sendable (String) async -> Void)?
    private var inFlight: [String: InFlightEntry] = [:]

    init(
        httpClient: any HTTPClientProtocol = URLSessionHTTPClient(
            authorizer: PassthroughPublicAPIAuthorizer()
        ),
        cache: APICache = APICache(),
        onCoalesced: (@Sendable (String) async -> Void)? = nil
    ) {
        self.httpClient = httpClient
        self.cache = cache
        self.onCoalesced = onCoalesced
    }

    /// Creates an `AudiusAPIService` backed by `URLSessionHTTPClient` and `PassthroughPublicAPIAuthorizer`.
    static func makeDefault(
        session: URLSession? = nil,
        rateLimiter: RateLimiter = RateLimiter(),
        cache: APICache = APICache()
    ) -> AudiusAPIService {
        let client = URLSessionHTTPClient(
            session: session,
            authorizer: PassthroughPublicAPIAuthorizer(),
            rateLimiter: rateLimiter
        )
        return AudiusAPIService(httpClient: client, cache: cache)
    }

    /// Fetches weekly trending Audius tracks (optionally filtered by genre) and caches results for 6 hours.
    func fetchTrendingTracks(genre: String?) async throws(NetworkError) -> [Track] {
        let sanitizedGenre = AudiusEndpoint.sanitizeGenre(genre)
        let request = try AudiusEndpoint.trendingTracks(genre: sanitizedGenre)
        let cacheKey = "audius:trending:\(sanitizedGenre?.lowercased() ?? "all")"

        return try await cachedOrCoalesced(cacheKey: cacheKey, ttl: Self.trendingTTL) { () async throws(NetworkError) -> [Track] in
            let response = try await self.performAndDecode(request, as: AudiusTrackListResponse.self)
            return (response.data ?? []).compactMap { $0.toTrack() }
        }
    }

    /// Searches Audius tracks with sanitized input and caches results for 30 minutes.
    func searchTracks(query: String) async throws(NetworkError) -> [Track] {
        let sanitizedQuery: String
        do {
            sanitizedQuery = try InputSanitizer.sanitizeSearchQuery(query)
        } catch {
            throw .security(error)
        }

        let request = try AudiusEndpoint.searchTracks(query: sanitizedQuery)
        let cacheKey = "audius:search:\(sanitizedQuery.lowercased())"

        return try await cachedOrCoalesced(cacheKey: cacheKey, ttl: Self.searchTTL) { () async throws(NetworkError) -> [Track] in
            let response = try await self.performAndDecode(request, as: AudiusTrackListResponse.self)
            return (response.data ?? []).compactMap { $0.toTrack() }
        }
    }

    private func cachedOrCoalesced<Value: Codable & Sendable>(
        cacheKey: String,
        ttl: TimeInterval,
        operation: @Sendable @escaping () async throws(NetworkError) -> Value
    ) async throws(NetworkError) -> Value {
        if Task.isCancelled {
            throw .cancelled
        }

        if let existing = inFlight[cacheKey] {
            if let onCoalesced {
                await onCoalesced(cacheKey)
            }
            return try await awaitAndDecode(existing.task, as: Value.self)
        }

        if let cached = await cache.value(forKey: cacheKey, as: Value.self) {
            return cached
        }

        if Task.isCancelled {
            throw .cancelled
        }

        if let existing = inFlight[cacheKey] {
            if let onCoalesced {
                await onCoalesced(cacheKey)
            }
            return try await awaitAndDecode(existing.task, as: Value.self)
        }

        let entryID = UUID()
        let task = Task<Data, any Error> {
            do {
                let value = try await operation()
                do {
                    return try JSONEncoder().encode(value)
                } catch {
                    throw NetworkError.decodingFailed
                }
            } catch {
                self.clearInFlight(forKey: cacheKey, id: entryID)
                throw error
            }
        }

        inFlight[cacheKey] = InFlightEntry(id: entryID, task: task)
        defer {
            clearInFlight(forKey: cacheKey, id: entryID)
        }

        let decoded = try await awaitAndDecode(task, as: Value.self)
        await cache.insert(decoded, forKey: cacheKey, ttl: ttl)
        return decoded
    }

    private func clearInFlight(forKey cacheKey: String, id: UUID) {
        if inFlight[cacheKey]?.id == id {
            inFlight[cacheKey] = nil
        }
    }

    private func awaitAndDecode<Value: Decodable & Sendable>(
        _ task: Task<Data, any Error>,
        as type: Value.Type
    ) async throws(NetworkError) -> Value {
        let data: Data
        do {
            data = try await task.value
        } catch let networkError as NetworkError {
            throw networkError
        } catch is CancellationError {
            throw .cancelled
        } catch {
            throw .decodingFailed
        }

        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw .decodingFailed
        }
    }

    private func performAndDecode<DTO: Decodable & Sendable>(
        _ request: URLRequest,
        as type: DTO.Type
    ) async throws(NetworkError) -> DTO {
        let response = try await httpClient.send(request)
        do {
            return try JSONDecoder().decode(type, from: response.data)
        } catch {
            throw .decodingFailed
        }
    }
}
