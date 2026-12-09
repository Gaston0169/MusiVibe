import Foundation

/// Safe, validated `URLRequest` builder for YouTube Data API v3 endpoints.
enum YouTubeEndpoint: Sendable {
    private static let apiScheme = "https"
    private static let apiHost = "www.googleapis.com"
    private static let basePath = "/youtube/v3"
    private static let defaultRegionCode = "FR"
    private static let maxResultsRange = 1...50
    private static let maxResourceIDLength = 100
    private static let maxBatchIDCount = 50
    private static let rfc3986Unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    /// Builds a `videos.list` request for trending music videos in the given region (1 quota unit).
    static func trendingMusicVideos(
        regionCode: String = "FR",
        maxResults: Int = 30
    ) throws(NetworkError) -> URLRequest {
        let queryItems = [
            URLQueryItem(name: "part", value: "snippet,contentDetails,status"),
            URLQueryItem(name: "chart", value: "mostPopular"),
            URLQueryItem(name: "videoCategoryId", value: "10"),
            URLQueryItem(name: "regionCode", value: normalizeRegionCode(regionCode)),
            URLQueryItem(name: "maxResults", value: String(clampMaxResults(maxResults)))
        ]
        return try makeRequest(endpoint: "videos", queryItems: queryItems)
    }

    /// Builds a sanitized `search.list` request, strictly scoping `videoCategoryId`/`videoEmbeddable` to `.tracks`.
    static func search(
        query: String,
        scope: SearchScope,
        maxResults: Int = 25,
        pageToken: String? = nil
    ) throws(NetworkError) -> URLRequest {
        let sanitizedQuery: String
        do {
            sanitizedQuery = try InputSanitizer.sanitizeSearchQuery(query)
        } catch {
            throw .security(error)
        }

        var queryItems = [
            URLQueryItem(name: "part", value: "snippet"),
            URLQueryItem(name: "q", value: sanitizedQuery)
        ]

        // YouTube Data API v3 returns HTTP 400 if videoCategoryId or videoEmbeddable is sent with multi-type/channel/playlist searches.
        switch scope {
        case .tracks:
            queryItems.append(URLQueryItem(name: "type", value: "video"))
            queryItems.append(URLQueryItem(name: "videoCategoryId", value: "10"))
            queryItems.append(URLQueryItem(name: "videoEmbeddable", value: "true"))
        case .all:
            queryItems.append(URLQueryItem(name: "type", value: "video,channel,playlist"))
        case .artists:
            queryItems.append(URLQueryItem(name: "type", value: "channel"))
        case .playlists:
            queryItems.append(URLQueryItem(name: "type", value: "playlist"))
        }

        queryItems.append(URLQueryItem(name: "maxResults", value: String(clampMaxResults(maxResults))))
        if let token = normalizedPageToken(pageToken) {
            queryItems.append(URLQueryItem(name: "pageToken", value: token))
        }

        return try makeRequest(
            endpoint: "search",
            queryItems: queryItems,
            strictlyEncodedNames: ["q", "pageToken"]
        )
    }

    /// Builds a batched `videos.list` request for up to 50 deduplicated, valid video IDs (1 quota unit).
    static func videosDetails(
        ids: [String]
    ) throws(NetworkError) -> URLRequest {
        var seen = Set<String>()
        var cleanedIDs: [String] = []
        cleanedIDs.reserveCapacity(min(ids.count, maxBatchIDCount))

        for rawID in ids {
            guard let id = sanitizeResourceID(rawID) else {
                continue
            }
            if seen.insert(id).inserted {
                cleanedIDs.append(id)
                if cleanedIDs.count == maxBatchIDCount {
                    break
                }
            }
        }

        guard !cleanedIDs.isEmpty else {
            throw .security(.emptyInput)
        }

        let queryItems = [
            URLQueryItem(name: "part", value: "snippet,contentDetails,status,statistics"),
            URLQueryItem(name: "id", value: cleanedIDs.joined(separator: ","))
        ]
        return try makeRequest(endpoint: "videos", queryItems: queryItems)
    }

    /// Builds a `channels.list` request for a validated channel ID (1 quota unit).
    static func channelDetails(
        channelID: String
    ) throws(NetworkError) -> URLRequest {
        guard let sanitizedID = sanitizeResourceID(channelID) else {
            throw .security(.emptyInput)
        }

        let queryItems = [
            URLQueryItem(name: "part", value: "snippet,brandingSettings,statistics,contentDetails"),
            URLQueryItem(name: "id", value: sanitizedID)
        ]
        return try makeRequest(endpoint: "channels", queryItems: queryItems)
    }

    /// Builds a `playlists.list` request for a channel's public playlists (1 quota unit).
    static func channelPlaylists(
        channelID: String,
        maxResults: Int = 15
    ) throws(NetworkError) -> URLRequest {
        guard let sanitizedID = sanitizeResourceID(channelID) else {
            throw .security(.emptyInput)
        }

        let queryItems = [
            URLQueryItem(name: "part", value: "snippet,contentDetails"),
            URLQueryItem(name: "channelId", value: sanitizedID),
            URLQueryItem(name: "maxResults", value: String(clampMaxResults(maxResults)))
        ]
        return try makeRequest(endpoint: "playlists", queryItems: queryItems)
    }

    /// Builds a `playlistItems.list` request for a validated playlist ID (1 quota unit).
    static func playlistItems(
        playlistID: String,
        maxResults: Int = 25,
        pageToken: String? = nil
    ) throws(NetworkError) -> URLRequest {
        guard let sanitizedID = sanitizeResourceID(playlistID) else {
            throw .security(.emptyInput)
        }

        var queryItems = [
            URLQueryItem(name: "part", value: "snippet,contentDetails"),
            URLQueryItem(name: "playlistId", value: sanitizedID),
            URLQueryItem(name: "maxResults", value: String(clampMaxResults(maxResults)))
        ]
        if let token = normalizedPageToken(pageToken) {
            queryItems.append(URLQueryItem(name: "pageToken", value: token))
        }

        return try makeRequest(
            endpoint: "playlistItems",
            queryItems: queryItems,
            strictlyEncodedNames: ["pageToken"]
        )
    }

    /// Normalizes a 2-letter ISO region code, falling back to `"FR"` for invalid inputs.
    static func normalizeRegionCode(_ raw: String) -> String {
        let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let scalars = Array(candidate.unicodeScalars)
        guard scalars.count == 2,
              scalars.allSatisfy({ $0.value >= 0x41 && $0.value <= 0x5A })
        else {
            return defaultRegionCode
        }
        return candidate
    }

    /// Trims a pagination token and returns `nil` when empty or whitespace-only.
    static func normalizedPageToken(_ raw: String?) -> String? {
        guard let raw else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func makeRequest(
        endpoint: String,
        queryItems: [URLQueryItem],
        strictlyEncodedNames: Set<String> = []
    ) throws(NetworkError) -> URLRequest {
        var components = URLComponents()
        components.scheme = apiScheme
        components.host = apiHost
        components.path = "\(basePath)/\(endpoint)"
        components.queryItems = queryItems

        if !strictlyEncodedNames.isEmpty,
           var encodedItems = components.percentEncodedQueryItems {
            let rawValues = Dictionary(
                queryItems.compactMap { item in
                    item.value.map { (item.name, $0) }
                },
                uniquingKeysWith: { first, _ in first }
            )
            for index in encodedItems.indices {
                let name = encodedItems[index].name
                if strictlyEncodedNames.contains(name), let rawValue = rawValues[name] {
                    guard let strictValue = rawValue.addingPercentEncoding(withAllowedCharacters: rfc3986Unreserved) else {
                        throw .security(.invalidURL)
                    }
                    encodedItems[index] = URLQueryItem(name: name, value: strictValue)
                }
            }
            components.percentEncodedQueryItems = encodedItems
        }

        guard let url = components.url else {
            throw .security(.invalidURL)
        }

        let validatedURL: URL
        do {
            validatedURL = try URLValidator.validate(url, policy: .api)
        } catch {
            throw .security(error)
        }

        var request = URLRequest(url: validatedURL)
        request.httpMethod = "GET"
        return request
    }

    private static func clampMaxResults(_ maxResults: Int) -> Int {
        min(max(maxResults, maxResultsRange.lowerBound), maxResultsRange.upperBound)
    }

    private static func sanitizeResourceID(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.unicodeScalars.count <= maxResourceIDLength else {
            return nil
        }
        let isValid = trimmed.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0x30...0x39,
                 0x41...0x5A,
                 0x61...0x7A,
                 0x5F,
                 0x2D:
                return true
            default:
                return false
            }
        }
        return isValid ? trimmed : nil
    }
}
