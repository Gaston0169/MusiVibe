import Foundation

/// Abstraction for authorizing outbound YouTube Data API requests without leaking keys to untrusted hosts.
protocol APIRequestAuthorizer: Sendable {
    var isConfigured: Bool { get }
    func authorize(_ request: inout URLRequest) throws(SecurityError)
}

/// Reads the YouTube Data API key and iOS Bundle Identifier and injects them only into validated Google API requests.
struct SecretsConfigAuthorizer: APIRequestAuthorizer, CustomDebugStringConvertible {
    private static let rfc3986Unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private let apiKey: String?
    private let bundleIdentifier: String?

    /// Extracts and validates the API key from `infoDictionary` without retaining untyped dictionary storage.
    init(infoDictionary: [String: Any], bundleIdentifier: String?) {
        self.apiKey = Self.normalizedAPIKey(from: infoDictionary["YOUTUBE_API_KEY"])
        self.bundleIdentifier = Self.normalizedBundleIdentifier(bundleIdentifier)
    }

    /// Creates an authorizer backed by `Bundle.main`.
    static func mainBundle() -> SecretsConfigAuthorizer {
        let bundle = Bundle.main
        return SecretsConfigAuthorizer(
            infoDictionary: bundle.infoDictionary ?? [:],
            bundleIdentifier: bundle.bundleIdentifier
        )
    }

    var isConfigured: Bool {
        apiKey != nil && bundleIdentifier != nil
    }

    var debugDescription: String {
        "SecretsConfigAuthorizer(isConfigured: \(isConfigured))"
    }

    /// Authorizes `request` by validating the `.api` policy first, then attaching `key` and `X-Ios-Bundle-Identifier`.
    func authorize(_ request: inout URLRequest) throws(SecurityError) {
        guard let apiKey else {
            throw .missingAPIKey
        }
        guard let bundleIdentifier else {
            throw .missingBundleIdentifier
        }
        guard let url = request.url else {
            throw .invalidURL
        }

        let validatedURL = try URLValidator.validate(url, policy: .api)
        let validatedHost = validatedURL.host(percentEncoded: false)?.lowercased() ?? ""
        guard validatedHost == "www.googleapis.com" else {
            throw .disallowedHost(validatedHost)
        }

        guard var components = URLComponents(url: validatedURL, resolvingAgainstBaseURL: false) else {
            throw .invalidURL
        }
        var queryItems = components.percentEncodedQueryItems ?? []
        queryItems.removeAll { $0.name == "key" || $0.name.removingPercentEncoding == "key" }
        guard let encodedAPIKey = apiKey.addingPercentEncoding(withAllowedCharacters: Self.rfc3986Unreserved) else {
            throw .invalidURL
        }
        queryItems.append(URLQueryItem(name: "key", value: encodedAPIKey))
        components.percentEncodedQueryItems = queryItems

        guard let authorizedURL = components.url else {
            throw .invalidURL
        }

        request.url = authorizedURL
        request.setValue(bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
    }

    private static func normalizedAPIKey(from rawValue: Any?) -> String? {
        guard let rawString = rawValue as? String else {
            return nil
        }
        let trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.caseInsensitiveCompare("YOUR_API_KEY_HERE") != .orderedSame,
              !trimmed.contains("$("),
              !trimmed.contains("${")
        else {
            return nil
        }
        return trimmed
    }

    private static func normalizedBundleIdentifier(_ rawValue: String?) -> String? {
        guard let rawValue else {
            return nil
        }
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
