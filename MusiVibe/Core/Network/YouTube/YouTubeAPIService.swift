import Foundation

/// Abstraction for fetching and searching music catalog data with typed `NetworkError` failures.
protocol MusicCatalogService: Sendable {
    func fetchTrendingTracks(regionCode: String) async throws(NetworkError) -> [Track]
    func fetchMoodTracks(mood: MoodCategory) async throws(NetworkError) -> [Track]
    func search(query: String, scope: SearchScope, pageToken: String?) async throws(NetworkError) -> YouTubeSearchPage
    func fetchArtistDetail(channelID: String) async throws(NetworkError) -> ArtistDetail
    func fetchPlaylistTracks(playlistID: String) async throws(NetworkError) -> [Track]
}

extension MusicCatalogService {
    func fetchTrendingTracks() async throws(NetworkError) -> [Track] {
        try await fetchTrendingTracks(regionCode: "FR")
    }

    func search(query: String, scope: SearchScope) async throws(NetworkError) -> YouTubeSearchPage {
        try await search(query: query, scope: scope, pageToken: nil)
    }
}

/// Quota-optimized actor client for YouTube Data API v3 with TTL caching and single-flight request coalescing.
actor YouTubeAPIService: MusicCatalogService {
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
    private let cache: APICache
    private let onCoalesced: (@Sendable (String) async -> Void)?
    private var inFlight: [String: InFlightEntry] = [:]

    init(
        httpClient: any HTTPClientProtocol,
        cache: APICache = APICache(),
        onCoalesced: (@Sendable (String) async -> Void)? = nil
    ) {
        self.httpClient = httpClient
        self.cache = cache
        self.onCoalesced = onCoalesced
    }

    /// Fetches trending music videos (1 quota unit), prioritizing embeddable tracks and caching for 6 hours.
    func fetchTrendingTracks(regionCode: String) async throws(NetworkError) -> [Track] {
        let normalizedRegion = YouTubeEndpoint.normalizeRegionCode(regionCode)
        let request = try YouTubeEndpoint.trendingMusicVideos(regionCode: normalizedRegion)
        let cacheKey = "trending:\(normalizedRegion)"

        return try await cachedOrCoalesced(cacheKey: cacheKey, ttl: Self.trendingTTL) { () async throws(NetworkError) -> [Track] in
            let response = try await self.performAndDecode(request, as: YouTubeVideoListResponse.self)
            let tracks = (response.items ?? []).compactMap { $0.toTrack() }
            let embeddableTracks = tracks.filter(\.isEmbeddable)
            return embeddableTracks.isEmpty ? tracks : embeddableTracks
        }
    }

    /// Fetches tracks matching a curated `MoodCategory` via `.tracks` search + batch `videos.list`, cached for 12 hours.
    func fetchMoodTracks(mood: MoodCategory) async throws(NetworkError) -> [Track] {
        let sanitizedQuery: String
        do {
            sanitizedQuery = try InputSanitizer.sanitizeSearchQuery(mood.searchQuery)
        } catch {
            throw .security(error)
        }

        let searchRequest = try YouTubeEndpoint.search(
            query: sanitizedQuery,
            scope: .tracks,
            maxResults: 25
        )
        let normalizedID = mood.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cacheKey = "mood:\(normalizedID):\(sanitizedQuery.lowercased())"

        return try await cachedOrCoalesced(cacheKey: cacheKey, ttl: Self.moodTTL) { () async throws(NetworkError) -> [Track] in
            let searchResponse = try await self.performAndDecode(searchRequest, as: YouTubeSearchListResponse.self)
            let initialTracks = (searchResponse.items ?? []).compactMap { $0.toTrack() }
            return try await self.enrichTracks(initialTracks)
        }
    }

    /// Searches YouTube across `scope`, enriching any returned video tracks in a single batch and caching for 30 minutes.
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

        let normalizedToken = YouTubeEndpoint.normalizedPageToken(pageToken)
        let searchRequest = try YouTubeEndpoint.search(
            query: sanitizedQuery,
            scope: scope,
            maxResults: 25,
            pageToken: normalizedToken
        )
        let cacheKey = "search:\(scope.rawValue):\(sanitizedQuery.lowercased()):\(normalizedToken ?? "")"

        return try await cachedOrCoalesced(cacheKey: cacheKey, ttl: Self.searchTTL) { () async throws(NetworkError) -> YouTubeSearchPage in
            let searchResponse = try await self.performAndDecode(searchRequest, as: YouTubeSearchListResponse.self)
            let items = searchResponse.items ?? []
            let initialTracks = items.compactMap { $0.toTrack() }
            let artists = items.compactMap { $0.toArtist() }
            let playlists = items.compactMap { $0.toMusicPlaylist() }
            let enrichedTracks = try await self.enrichTracks(initialTracks)

            return YouTubeSearchPage(
                tracks: enrichedTracks,
                artists: artists,
                playlists: playlists,
                nextPageToken: YouTubeEndpoint.normalizedPageToken(searchResponse.nextPageToken)
            )
        }
    }

    /// Fetches channel metadata, top uploads sorted by `viewCount`, and playlists using 3–4 units (never `search.list`).
    func fetchArtistDetail(channelID: String) async throws(NetworkError) -> ArtistDetail {
        let channelRequest = try YouTubeEndpoint.channelDetails(channelID: channelID)
        let trimmedID = channelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let playlistsRequest = try YouTubeEndpoint.channelPlaylists(channelID: trimmedID, maxResults: 15)
        let cacheKey = "artist:\(trimmedID)"

        return try await cachedOrCoalesced(cacheKey: cacheKey, ttl: Self.artistDetailTTL) { () async throws(NetworkError) -> ArtistDetail in
            let channelResponse = try await self.performAndDecode(channelRequest, as: YouTubeChannelListResponse.self)
            guard let artist = channelResponse.items?.first?.toArtist() else {
                throw NetworkError.httpStatus(code: 404, message: "Artist not found")
            }

            let topTracks: [Track]
            if let uploadsID = artist.uploadsPlaylistID {
                let uploadsRequest = try YouTubeEndpoint.playlistItems(playlistID: uploadsID, maxResults: 25)
                let uploadsResponse = try await self.performAndDecode(
                    uploadsRequest,
                    as: YouTubePlaylistItemListResponse.self
                )

                var seenVideoIDs = Set<String>()
                var orderedVideoIDs: [String] = []
                for item in uploadsResponse.items ?? [] {
                    guard let videoID = item.videoID, seenVideoIDs.insert(videoID).inserted else {
                        continue
                    }
                    orderedVideoIDs.append(videoID)
                }

                if orderedVideoIDs.isEmpty {
                    topTracks = []
                } else {
                    let detailsRequest = try YouTubeEndpoint.videosDetails(ids: orderedVideoIDs)
                    let detailsResponse = try await self.performAndDecode(
                        detailsRequest,
                        as: YouTubeVideoListResponse.self
                    )

                    var detailsByID: [String: (track: Track, viewCount: Int?)] = [:]
                    for dto in detailsResponse.items ?? [] {
                        guard let track = dto.toTrack(), detailsByID[track.id] == nil else {
                            continue
                        }
                        detailsByID[track.id] = (track: track, viewCount: dto.parsedViewCount)
                    }

                    var ranked: [(index: Int, track: Track, viewCount: Int?)] = []
                    ranked.reserveCapacity(orderedVideoIDs.count)
                    for (index, videoID) in orderedVideoIDs.enumerated() {
                        guard let entry = detailsByID[videoID] else {
                            continue
                        }
                        ranked.append((index: index, track: entry.track, viewCount: entry.viewCount))
                    }

                    ranked.sort { lhs, rhs in
                        let lhsViews = lhs.viewCount ?? -1
                        let rhsViews = rhs.viewCount ?? -1
                        if lhsViews != rhsViews {
                            return lhsViews > rhsViews
                        }
                        return lhs.index < rhs.index
                    }
                    topTracks = ranked.map(\.track)
                }
            } else {
                topTracks = []
            }

            let playlistsResponse = try await self.performAndDecode(
                playlistsRequest,
                as: YouTubePlaylistListResponse.self
            )
            let playlists = (playlistsResponse.items ?? []).compactMap { $0.toMusicPlaylist() }

            return ArtistDetail(
                artist: artist,
                topTracks: topTracks,
                playlists: playlists
            )
        }
    }

    /// Fetches playlist tracks preserving original playlist order and enriching metadata via a single batch `videos.list`.
    func fetchPlaylistTracks(playlistID: String) async throws(NetworkError) -> [Track] {
        let itemsRequest = try YouTubeEndpoint.playlistItems(playlistID: playlistID, maxResults: 25)
        let trimmedID = playlistID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cacheKey = "playlist:\(trimmedID)"

        return try await cachedOrCoalesced(cacheKey: cacheKey, ttl: Self.playlistTTL) { () async throws(NetworkError) -> [Track] in
            let itemsResponse = try await self.performAndDecode(
                itemsRequest,
                as: YouTubePlaylistItemListResponse.self
            )

            let validItems = (itemsResponse.items ?? []).compactMap { item -> (videoID: String, item: YouTubePlaylistItemDTO)? in
                guard let videoID = item.videoID else {
                    return nil
                }
                return (videoID: videoID, item: item)
            }

            guard !validItems.isEmpty else {
                return []
            }

            let detailsRequest = try YouTubeEndpoint.videosDetails(ids: validItems.map(\.videoID))
            let detailsResponse = try await self.performAndDecode(
                detailsRequest,
                as: YouTubeVideoListResponse.self
            )

            let enrichedByID = Dictionary(
                (detailsResponse.items ?? []).compactMap { dto -> (String, Track)? in
                    guard let track = dto.toTrack() else {
                        return nil
                    }
                    return (track.id, track)
                },
                uniquingKeysWith: { first, _ in first }
            )

            return validItems.compactMap { entry in
                enrichedByID[entry.videoID] ?? entry.item.toTrack()
            }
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

    private func enrichTracks(_ initialTracks: [Track]) async throws(NetworkError) -> [Track] {
        guard !initialTracks.isEmpty else {
            return []
        }

        let detailsRequest = try YouTubeEndpoint.videosDetails(ids: initialTracks.map(\.id))
        let detailsResponse = try await performAndDecode(detailsRequest, as: YouTubeVideoListResponse.self)
        let enrichedByID = Dictionary(
            (detailsResponse.items ?? []).compactMap { dto -> (String, Track)? in
                guard let track = dto.toTrack() else {
                    return nil
                }
                return (track.id, track)
            },
            uniquingKeysWith: { first, _ in first }
        )

        return initialTracks.map { enrichedByID[$0.id] ?? $0 }
    }
}
