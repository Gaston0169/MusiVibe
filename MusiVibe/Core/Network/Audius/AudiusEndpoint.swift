import Foundation

/// Safe, validated `URLRequest` and stream URL builder for the Audius Public API v1.
enum AudiusEndpoint: Sendable {
    static let appName = "MusiVibe"
    static let baseHost = "api.audius.co"

    private static let apiScheme = "https"
    private static let basePath = "/v1"
    private static let limitRange = 1...50
    private static let trackIDLengthRange = 1...64
    private static let rfc3986Unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    /// Validates an Audius track identifier: trimmed, length `1...64`, ASCII `[A-Za-z0-9_-]` only.
    static func sanitizeTrackID(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trackIDLengthRange.contains(trimmed.unicodeScalars.count) else {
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

    /// Normalizes an optional genre filter string, returning `nil` when absent or blank after sanitization.
    static func sanitizeGenre(_ raw: String?) -> String? {
        guard let raw else {
            return nil
        }
        let sanitized = InputSanitizer.sanitizeLocalFilter(raw)
        return sanitized.isEmpty ? nil : sanitized
    }

    /// Builds a `GET /v1/tracks/trending` request with optional sanitized genre and clamped limit (`1...50`).
    static func trendingTracks(
        genre: String? = nil,
        limit: Int = 25
    ) throws(NetworkError) -> URLRequest {
        var queryItems = [
            URLQueryItem(name: "app_name", value: appName),
            URLQueryItem(name: "time", value: "week")
        ]
        if let sanitizedGenre = sanitizeGenre(genre) {
            queryItems.append(URLQueryItem(name: "genre", value: sanitizedGenre))
        }
        queryItems.append(URLQueryItem(name: "limit", value: String(clampLimit(limit))))

        return try makeRequest(
            path: "\(basePath)/tracks/trending",
            queryItems: queryItems,
            strictlyEncodedNames: ["genre"]
        )
    }

    /// Builds a sanitized `GET /v1/tracks/search` request with clamped limit (`1...50`).
    static func searchTracks(
        query: String,
        limit: Int = 25
    ) throws(NetworkError) -> URLRequest {
        let sanitizedQuery: String
        do {
            sanitizedQuery = try InputSanitizer.sanitizeSearchQuery(query)
        } catch {
            throw .security(error)
        }

        let queryItems = [
            URLQueryItem(name: "query", value: sanitizedQuery),
            URLQueryItem(name: "app_name", value: appName),
            URLQueryItem(name: "limit", value: String(clampLimit(limit)))
        ]

        return try makeRequest(
            path: "\(basePath)/tracks/search",
            queryItems: queryItems,
            strictlyEncodedNames: ["query"]
        )
    }

    /// Builds and validates the official Audius HTTPS audio stream URL for `trackID`.
    static func streamURL(trackID: String) -> URL? {
        guard let sanitizedID = sanitizeTrackID(trackID) else {
            return nil
        }

        var components = URLComponents()
        components.scheme = apiScheme
        components.host = baseHost
        components.path = "\(basePath)/tracks/\(sanitizedID)/stream"
        components.queryItems = [
            URLQueryItem(name: "app_name", value: appName)
        ]

        guard let url = components.url else {
            return nil
        }
        return try? URLValidator.validate(url, policy: URLValidator.trustedDirectAudioPolicy)
    }

    private static func makeRequest(
        path: String,
        queryItems: [URLQueryItem],
        strictlyEncodedNames: Set<String> = []
    ) throws(NetworkError) -> URLRequest {
        var components = URLComponents()
        components.scheme = apiScheme
        components.host = baseHost
        components.path = path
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
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private static func clampLimit(_ limit: Int) -> Int {
        min(max(limit, limitRange.lowerBound), limitRange.upperBound)
    }
}
