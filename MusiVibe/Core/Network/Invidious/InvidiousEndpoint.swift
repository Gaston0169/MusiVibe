import Foundation

/// Safe, validated `URLRequest` builder for public Invidious REST API v1 endpoints.
enum InvidiousEndpoint: Sendable {
    static let defaultInstanceURLString = "https://invidious.f5.si"
    static let instancesDirectoryURLString = "https://api.invidious.io/instances.json"
    static let healthCheckTimeout: TimeInterval = 5

    private static let apiPrefix = "/api/v1"
    private static let maxResourceIDLength = 100
    private static let pageRange = 1...50
    private static let rfc3986Unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    /// Validates and canonicalizes an Invidious instance base URL (`https://<host>`).
    static func normalizedBaseURL(_ raw: String) throws(NetworkError) -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let validated: URL
        do {
            validated = try URLValidator.validate(trimmed, policy: .publicHTTPSAPI)
        } catch {
            throw .security(error)
        }

        guard let components = URLComponents(url: validated, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased(),
              !host.isEmpty
        else {
            throw .security(.invalidURL)
        }

        var normalized = URLComponents()
        normalized.scheme = "https"
        normalized.host = host
        guard let originURL = normalized.url else {
            throw .security(.invalidURL)
        }
        return originURL
    }

    /// Builds a request for the public Invidious instances directory (`api.invidious.io/instances.json`).
    static func instancesDirectory() throws(NetworkError) -> URLRequest {
        let validated: URL
        do {
            validated = try URLValidator.validate(instancesDirectoryURLString, policy: .publicHTTPSAPI)
        } catch {
            throw .security(error)
        }
        var request = URLRequest(url: validated)
        request.httpMethod = "GET"
        return request
    }

    /// Builds a lightweight health-check request against an Invidious instance (5s timeout).
    static func healthCheck(baseURL: URL) throws(NetworkError) -> URLRequest {
        var request = try makeRequest(
            baseURL: baseURL,
            path: "\(apiPrefix)/trending",
            queryItems: [URLQueryItem(name: "region", value: "US")]
        )
        request.timeoutInterval = healthCheckTimeout
        return request
    }

    /// Builds a trending music request (`/api/v1/trending?region=<RR>&type=Music`).
    static func trendingMusic(
        baseURL: URL,
        regionCode: String = "FR"
    ) throws(NetworkError) -> URLRequest {
        let normalizedRegion = YouTubeEndpoint.normalizeRegionCode(regionCode)
        return try makeRequest(
            baseURL: baseURL,
            path: "\(apiPrefix)/trending",
            queryItems: [
                URLQueryItem(name: "region", value: normalizedRegion),
                URLQueryItem(name: "type", value: "Music")
            ]
        )
    }

    /// Builds a sanitized search request (`/api/v1/search?q=<q>&type=<type>&page=<page>`).
    static func search(
        baseURL: URL,
        query: String,
        scope: SearchScope,
        page: Int = 1
    ) throws(NetworkError) -> URLRequest {
        let sanitizedQuery: String
        do {
            sanitizedQuery = try InputSanitizer.sanitizeSearchQuery(query)
        } catch {
            throw .security(error)
        }

        let clampedPage = clampPage(page)
        let queryItems = [
            URLQueryItem(name: "q", value: sanitizedQuery),
            URLQueryItem(name: "type", value: searchType(for: scope)),
            URLQueryItem(name: "page", value: String(clampedPage))
        ]
        return try makeRequest(
            baseURL: baseURL,
            path: "\(apiPrefix)/search",
            queryItems: queryItems,
            strictlyEncodedNames: ["q"]
        )
    }

    /// Builds a video metadata & adaptive stream request (`/api/v1/videos/<videoID>`).
    static func videoDetail(
        baseURL: URL,
        videoID: String
    ) throws(NetworkError) -> URLRequest {
        guard let sanitizedID = YouTubeVideoIDValidator.sanitize(videoID) else {
            throw .security(.emptyInput)
        }
        return try makeRequest(
            baseURL: baseURL,
            path: "\(apiPrefix)/videos/\(sanitizedID)",
            queryItems: []
        )
    }

    /// Builds a channel detail request (`/api/v1/channels/<channelID>`).
    static func channelDetail(
        baseURL: URL,
        channelID: String
    ) throws(NetworkError) -> URLRequest {
        guard let sanitizedID = sanitizeResourceID(channelID) else {
            throw .security(.emptyInput)
        }
        return try makeRequest(
            baseURL: baseURL,
            path: "\(apiPrefix)/channels/\(sanitizedID)",
            queryItems: []
        )
    }

    /// Builds a channel playlists request (`/api/v1/channels/<channelID>/playlists`).
    static func channelPlaylists(
        baseURL: URL,
        channelID: String
    ) throws(NetworkError) -> URLRequest {
        guard let sanitizedID = sanitizeResourceID(channelID) else {
            throw .security(.emptyInput)
        }
        return try makeRequest(
            baseURL: baseURL,
            path: "\(apiPrefix)/channels/\(sanitizedID)/playlists",
            queryItems: []
        )
    }

    /// Builds a playlist detail request (`/api/v1/playlists/<playlistID>`).
    static func playlistDetail(
        baseURL: URL,
        playlistID: String
    ) throws(NetworkError) -> URLRequest {
        guard let sanitizedID = sanitizeResourceID(playlistID) else {
            throw .security(.emptyInput)
        }
        return try makeRequest(
            baseURL: baseURL,
            path: "\(apiPrefix)/playlists/\(sanitizedID)",
            queryItems: []
        )
    }

    /// Parses a numeric Invidious pagination token, defaulting cleanly to page `1` when missing or non-numeric.
    static func parsePageNumber(from pageToken: String?) -> Int {
        guard let raw = pageToken?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let parsed = Int(raw),
              parsed >= pageRange.lowerBound
        else {
            return pageRange.lowerBound
        }
        return clampPage(parsed)
    }

    /// Returns `true` when `pageToken` is a valid positive numeric Invidious page token.
    static func isNumericPageToken(_ pageToken: String?) -> Bool {
        guard let raw = pageToken?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let parsed = Int(raw)
        else {
            return false
        }
        return parsed >= pageRange.lowerBound
    }

    private static func searchType(for scope: SearchScope) -> String {
        switch scope {
        case .all:
            return "all"
        case .tracks:
            return "video"
        case .artists:
            return "channel"
        case .playlists:
            return "playlist"
        }
    }

    private static func clampPage(_ page: Int) -> Int {
        min(max(page, pageRange.lowerBound), pageRange.upperBound)
    }

    private static func makeRequest(
        baseURL: URL,
        path: String,
        queryItems: [URLQueryItem],
        strictlyEncodedNames: Set<String> = []
    ) throws(NetworkError) -> URLRequest {
        let validatedOrigin: URL
        do {
            validatedOrigin = try URLValidator.validate(baseURL, policy: .publicHTTPSAPI)
        } catch {
            throw .security(error)
        }

        guard var components = URLComponents(url: validatedOrigin, resolvingAgainstBaseURL: false) else {
            throw .security(.invalidURL)
        }
        components.path = path
        components.queryItems = queryItems.isEmpty ? nil : queryItems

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
            validatedURL = try URLValidator.validate(url, policy: .publicHTTPSAPI)
        } catch {
            throw .security(error)
        }

        var request = URLRequest(url: validatedURL)
        request.httpMethod = "GET"
        return request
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
