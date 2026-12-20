import Foundation

/// Actor-isolated `MusicCatalogService` backed by public Invidious REST API v1 instances
/// with TTL caching, single-flight coalescing, and automatic instance failover.
actor InvidiousCatalogService: MusicCatalogService {
    static let trendingTTL: TimeInterval = 6 * 3600
    static let moodTTL: TimeInterval = 12 * 3600
    static let searchTTL: TimeInterval = 30 * 60
    static let artistDetailTTL: TimeInterval = 24 * 3600
    static let playlistTTL: TimeInterval = 24 * 3600

    private struct InFlightEntry: Sendable {
        let id: UUID
        let task: Task<Data, any Error>
    }

    private let httpClient: any HTTPClientProtocol
    private let instanceRegistry: InvidiousInstanceRegistry
    private let cache: APICache
    private let maxInstanceAttempts: Int
    private let onCoalesced: (@Sendable (String) async -> Void)?
    private var inFlight: [String: InFlightEntry] = [:]

    init(
        httpClient: any HTTPClientProtocol = InvidiousHTTPClient(),
        instanceRegistry: InvidiousInstanceRegistry = InvidiousInstanceRegistry(),
        cache: APICache = APICache(),
        maxInstanceAttempts: Int = 3,
        onCoalesced: (@Sendable (String) async -> Void)? = nil
    ) {
        self.httpClient = httpClient
        self.instanceRegistry = instanceRegistry
        self.cache = cache
        self.maxInstanceAttempts = max(1, maxInstanceAttempts)
        self.onCoalesced = onCoalesced
    }

    /// Fetches trending music videos from Invidious (`/api/v1/trending?region=<RR>&type=Music`), cached for 6 hours.
    func fetchTrendingTracks(regionCode: String) async throws(NetworkError) -> [Track] {
        let normalizedRegion = YouTubeEndpoint.normalizeRegionCode(regionCode)
        let cacheKey = "invidious:trending:\(normalizedRegion)"

        return try await cachedOrCoalesced(cacheKey: cacheKey, ttl: Self.trendingTTL) { () async throws(NetworkError) -> [Track] in
            let dtos = try await self.performWithFailover(as: [InvidiousTrendingVideoDTO].self) { (baseURL: URL) throws(NetworkError) -> URLRequest in
                try InvidiousEndpoint.trendingMusic(baseURL: baseURL, regionCode: normalizedRegion)
            }
            return dtos.compactMap { $0.toTrack() }
        }
    }

    /// Fetches tracks matching a curated `MoodCategory` via video search, cached for 12 hours.
    func fetchMoodTracks(mood: MoodCategory) async throws(NetworkError) -> [Track] {
        let sanitizedQuery: String
        do {
            sanitizedQuery = try InputSanitizer.sanitizeSearchQuery(mood.searchQuery)
        } catch {
            throw .security(error)
        }

        let normalizedID = mood.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cacheKey = "invidious:mood:\(normalizedID):\(sanitizedQuery.lowercased())"

        return try await cachedOrCoalesced(cacheKey: cacheKey, ttl: Self.moodTTL) { () async throws(NetworkError) -> [Track] in
            let items = try await self.performWithFailover(as: [InvidiousSearchItemDTO].self) { (baseURL: URL) throws(NetworkError) -> URLRequest in
                try InvidiousEndpoint.search(
                    baseURL: baseURL,
                    query: sanitizedQuery,
                    scope: .tracks,
                    page: 1
                )
            }
            return items.compactMap { $0.toTrack() }
        }
    }

    /// Searches Invidious across `scope` with numeric page pagination, cached for 30 minutes.
    func search(
        query: String,
        scope: SearchScope,
        pageToken: String?
    ) async throws(NetworkError) -> YouTubeSearchPage {
        let sanitizedQuery: String
        do {
            sanitizedQuery = try InputSanitizer.sanitizeSearchQuery(query)
        } catch {
            throw .security(error)
        }

        let page = InvidiousEndpoint.parsePageNumber(from: pageToken)
        let cacheKey = "invidious:search:\(scope.rawValue):\(sanitizedQuery.lowercased()):\(page)"

        return try await cachedOrCoalesced(cacheKey: cacheKey, ttl: Self.searchTTL) { () async throws(NetworkError) -> YouTubeSearchPage in
            let items = try await self.performWithFailover(as: [InvidiousSearchItemDTO].self) { (baseURL: URL) throws(NetworkError) -> URLRequest in
                try InvidiousEndpoint.search(
                    baseURL: baseURL,
                    query: sanitizedQuery,
                    scope: scope,
                    page: page
                )
            }

            let tracks = items.compactMap { $0.toTrack() }
            let artists = items.compactMap { $0.toArtist() }
            let playlists = items.compactMap { $0.toMusicPlaylist() }
            let hasAnyResult = !tracks.isEmpty || !artists.isEmpty || !playlists.isEmpty
            let nextToken = hasAnyResult ? String(page + 1) : nil

            return YouTubeSearchPage(
                tracks: tracks,
                artists: artists,
                playlists: playlists,
                nextPageToken: nextToken
            )
        }
    }

    /// Fetches channel metadata, view-ranked uploads, and best-effort playlists, cached for 24 hours.
    func fetchArtistDetail(channelID: String) async throws(NetworkError) -> ArtistDetail {
        let trimmedID = channelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else {
            throw .security(.emptyInput)
        }
        let cacheKey = "invidious:artist:\(trimmedID)"

        return try await cachedOrCoalesced(cacheKey: cacheKey, ttl: Self.artistDetailTTL) { () async throws(NetworkError) -> ArtistDetail in
            let (channelDTO, succeededBaseURL) = try await self.performWithFailoverReturningOrigin(
                as: InvidiousChannelDTO.self
            ) { (baseURL: URL) throws(NetworkError) -> URLRequest in
                try InvidiousEndpoint.channelDetail(baseURL: baseURL, channelID: trimmedID)
            }

            guard let artist = channelDTO.toArtist(fallbackChannelID: trimmedID) else {
                throw NetworkError.httpStatus(code: 404, message: "Artist not found")
            }

            let topTracks = channelDTO.rankedTopTracks()
            let playlists = await self.fetchBestEffortChannelPlaylists(
                channelID: trimmedID,
                baseURL: succeededBaseURL
            )

            return ArtistDetail(
                artist: artist,
                topTracks: topTracks,
                playlists: playlists
            )
        }
    }

    /// Fetches ordered playlist tracks from `/api/v1/playlists/<id>`, cached for 24 hours.
    func fetchPlaylistTracks(playlistID: String) async throws(NetworkError) -> [Track] {
        let trimmedID = playlistID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else {
            throw .security(.emptyInput)
        }
        let cacheKey = "invidious:playlist:\(trimmedID)"

        return try await cachedOrCoalesced(cacheKey: cacheKey, ttl: Self.playlistTTL) { () async throws(NetworkError) -> [Track] in
            let playlistDTO = try await self.performWithFailover(as: InvidiousPlaylistDTO.self) { (baseURL: URL) throws(NetworkError) -> URLRequest in
                try InvidiousEndpoint.playlistDetail(baseURL: baseURL, playlistID: trimmedID)
            }
            return playlistDTO.toTracks()
        }
    }

    // MARK: - Private Failover & Caching

    private func fetchBestEffortChannelPlaylists(
        channelID: String,
        baseURL: URL
    ) async -> [MusicPlaylist] {
        guard let request = try? InvidiousEndpoint.channelPlaylists(baseURL: baseURL, channelID: channelID) else {
            return []
        }
        do {
            let response = try await httpClient.send(request)
            let decoded = try JSONDecoder().decode(InvidiousChannelPlaylistsResponseDTO.self, from: response.data)
            return (decoded.playlists ?? []).compactMap { $0.toMusicPlaylist() }
        } catch {
            return []
        }
    }

    private func performWithFailover<DTO: Decodable & Sendable>(
        as type: DTO.Type,
        requestBuilder: @Sendable (URL) throws(NetworkError) -> URLRequest
    ) async throws(NetworkError) -> DTO {
        let (decoded, _) = try await performWithFailoverReturningOrigin(as: type, requestBuilder: requestBuilder)
        return decoded
    }

    private func performWithFailoverReturningOrigin<DTO: Decodable & Sendable>(
        as type: DTO.Type,
        requestBuilder: @Sendable (URL) throws(NetworkError) -> URLRequest
    ) async throws(NetworkError) -> (DTO, URL) {
        var candidates = await instanceRegistry.candidateBaseURLs()
        if candidates.isEmpty {
            _ = await instanceRegistry.refreshDirectoryIfNeeded(using: httpClient)
            candidates = await instanceRegistry.candidateBaseURLs()
        }

        guard !candidates.isEmpty else {
            throw .offline
        }

        var lastError: NetworkError = .offline
        let attemptsLimit = min(maxInstanceAttempts, candidates.count)

        for index in 0..<attemptsLimit {
            if Task.isCancelled {
                throw .cancelled
            }
            let baseURL = candidates[index]
            let request = try requestBuilder(baseURL)

            do throws(NetworkError) {
                let response = try await httpClient.send(request)
                let decoded: DTO
                do {
                    decoded = try JSONDecoder().decode(type, from: response.data)
                } catch {
                    throw NetworkError.decodingFailed
                }
                await instanceRegistry.markSucceeded(baseURL)
                return (decoded, baseURL)
            } catch {
                lastError = error
                guard Self.shouldFailover(on: error) else {
                    throw error
                }
                await instanceRegistry.markFailed(baseURL)
            }
        }

        throw lastError
    }

    private static func shouldFailover(on error: NetworkError) -> Bool {
        switch error {
        case .cancelled:
            return false
        case .security(.emptyInput), .security(.inputTooShort):
            return false
        case .httpStatus(let code, _):
            return code == 403 || code == 429 || code >= 500 || code < 0
        case .offline, .timeout, .rateLimited, .invalidResponse, .decodingFailed, .quotaExceeded, .security:
            return true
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
}
