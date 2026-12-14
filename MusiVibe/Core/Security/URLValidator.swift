import Foundation

/// Validation policy defining allowed URL schemes, local file access, and exact host allowlists.
enum URLValidationPolicy: Equatable, Sendable {
    case api
    case mediaImage
    case webTopLevel
    case directAudio(allowedRemoteHosts: Set<String> = [])
}

/// Strict URL validator enforcing HTTPS, zero userinfo credentials, port 443, and exact host allowlists.
enum URLValidator: Sendable {
    static let defaultDirectAudioHosts: Set<String> = [
        "api.audius.co"
    ]

    static let trustedDirectAudioPolicy: URLValidationPolicy = .directAudio(
        allowedRemoteHosts: defaultDirectAudioHosts
    )

    private static let apiAllowedHosts: Set<String> = [
        "www.googleapis.com",
        "api.audius.co"
    ]

    private static let mediaImageAllowedHosts: Set<String> = [
        "i.ytimg.com",
        "i1.ytimg.com",
        "i2.ytimg.com",
        "i3.ytimg.com",
        "i4.ytimg.com",
        "i5.ytimg.com",
        "i6.ytimg.com",
        "i7.ytimg.com",
        "i8.ytimg.com",
        "i9.ytimg.com",
        "img.youtube.com",
        "yt3.ggpht.com",
        "yt3.googleusercontent.com",
        "lh3.googleusercontent.com"
    ]

    private static let webTopLevelAllowedHosts: Set<String> = [
        "www.youtube.com",
        "www.youtube-nocookie.com"
    ]

    /// Validates an already-constructed `URL` against the requested `policy`.
    static func validate(_ url: URL, policy: URLValidationPolicy) throws(SecurityError) -> URL {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw .invalidURL
        }

        let scheme = components.scheme?.lowercased()

        if case .directAudio = policy, scheme == "file" {
            return try validateLocalAudioFileURL(url, components: components)
        }

        guard scheme == "https" else {
            throw .insecureScheme(components.scheme)
        }
        guard components.user == nil && components.password == nil else {
            throw .credentialsNotAllowed
        }
        if let port = components.port, port != 443 {
            throw .disallowedPort(port)
        }
        guard let rawHost = components.host, !rawHost.isEmpty else {
            throw .invalidURL
        }

        let host = rawHost.lowercased()
        guard let percentHost = components.percentEncodedHost else {
            throw .disallowedHost(rawHost)
        }
        guard percentHost.lowercased() == host else {
            throw .disallowedHost(percentHost)
        }

        guard isAllowedHost(host, for: policy) else {
            throw .disallowedHost(host)
        }

        return url
    }

    /// Rejects blank or control/whitespace-containing strings, parses `URL`, and validates against `policy`.
    static func validate(_ urlString: String, policy: URLValidationPolicy) throws(SecurityError) -> URL {
        guard !urlString.isEmpty else {
            throw .invalidURL
        }
        let hasUnsafeScalar = urlString.unicodeScalars.contains { scalar in
            CharacterSet.whitespacesAndNewlines.contains(scalar)
                || CharacterSet.controlCharacters.contains(scalar)
        }
        guard !hasUnsafeScalar, let url = URL(string: urlString) else {
            throw .invalidURL
        }
        return try validate(url, policy: policy)
    }

    private static func validateLocalAudioFileURL(
        _ url: URL,
        components: URLComponents
    ) throws(SecurityError) -> URL {
        guard components.user == nil && components.password == nil else {
            throw .credentialsNotAllowed
        }
        if let port = components.port {
            throw .disallowedPort(port)
        }
        if let host = components.host, !host.isEmpty, host.lowercased() != "localhost" {
            throw .disallowedHost(host)
        }
        let decodedPath = url.path(percentEncoded: false)
        let hasControlCharacters = decodedPath.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0)
        }
        guard decodedPath.hasPrefix("/"),
              decodedPath != "/",
              !hasControlCharacters,
              !decodedPath.split(separator: "/").contains(".."),
              !url.pathComponents.contains("..")
        else {
            throw .invalidURL
        }
        return url
    }

    private static func isAllowedHost(_ host: String, for policy: URLValidationPolicy) -> Bool {
        switch policy {
        case .api:
            return apiAllowedHosts.contains(host)
        case .mediaImage:
            return mediaImageAllowedHosts.contains(host) || isAudiusMediaHost(host)
        case .webTopLevel:
            return webTopLevelAllowedHosts.contains(host)
        case .directAudio(let allowedRemoteHosts):
            return allowedRemoteHosts.contains { $0.lowercased() == host }
        }
    }

    private static func isAudiusMediaHost(_ host: String) -> Bool {
        if host == "api.audius.co" {
            return true
        }
        guard host.hasSuffix(".audius.co"), !host.hasPrefix("."), !host.contains("..") else {
            return false
        }
        return true
    }
}
