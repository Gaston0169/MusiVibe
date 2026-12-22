import Foundation

/// Validation policy defining allowed URL schemes, local file access, and exact host allowlists.
enum URLValidationPolicy: Equatable, Sendable {
    case api
    case publicHTTPSAPI
    case mediaImage
    case webTopLevel
    case directAudio(allowedRemoteHosts: Set<String> = [])
    case directAudioPublicHTTPS
    case resolvedYouTubeAudioStream
    case localArtworkFile
}

/// Strict URL validator enforcing HTTPS, zero userinfo credentials, port 443, and exact host allowlists.
enum URLValidator: Sendable {
    private static let apiAllowedHosts: Set<String> = [
        "www.googleapis.com"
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
        if case .directAudioPublicHTTPS = policy, scheme == "file" {
            return try validateLocalAudioFileURL(url, components: components)
        }
        if case .localArtworkFile = policy {
            guard scheme == "file" else {
                throw .insecureScheme(components.scheme)
            }
            return try validateLocalArtworkFileURL(url, components: components)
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

        if case .directAudioPublicHTTPS = policy {
            guard isPublicHTTPSHost(host) else {
                throw .disallowedHost(host)
            }
            return url
        }

        if case .publicHTTPSAPI = policy {
            guard isPublicHTTPSHost(host) else {
                throw .disallowedHost(host)
            }
            return url
        }

        if case .resolvedYouTubeAudioStream = policy {
            guard isPublicHTTPSHost(host), isYouTubeMediaStreamHost(host) else {
                throw .disallowedHost(host)
            }
            return url
        }

        let allowedHosts = allowedHosts(for: policy)
        guard allowedHosts.contains(host) else {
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

    private static let allowedLocalArtworkExtensions: Set<String> = [
        "jpg", "jpeg", "png", "webp"
    ]

    private static func validateLocalArtworkFileURL(
        _ url: URL,
        components: URLComponents
    ) throws(SecurityError) -> URL {
        let validated = try validateLocalAudioFileURL(url, components: components)
        let parentName = validated.deletingLastPathComponent().lastPathComponent
        let fileExtension = validated.pathExtension.lowercased()
        guard parentName == LocalAudioStore.artworkDirectoryName,
              allowedLocalArtworkExtensions.contains(fileExtension)
        else {
            throw .invalidURL
        }
        return validated
    }

    /// Rejects loopback, link-local, RFC1918 private, CGNAT, mDNS `.local`, `.internal`,
    /// single-label hosts, trailing dots, and private IPv6 literals to prevent SSRF on user stream URLs.
    private static func isPublicHTTPSHost(_ host: String) -> Bool {
        guard !host.isEmpty,
              !host.hasPrefix("."),
              !host.hasSuffix("."),
              !host.contains("..")
        else {
            return false
        }

        if host == "localhost"
            || host.hasSuffix(".localhost")
            || host.hasSuffix(".local")
            || host.hasSuffix(".internal")
            || host.hasSuffix(".home.arpa") {
            return false
        }

        // Reject IPv6 literals outright for user-entered public stream URLs (eliminates ::1, fe80::, fc00::, mapped IPv4).
        if host.contains(":") || host.hasPrefix("[") || host.hasSuffix("]") {
            return false
        }

        // Check canonical decimal dotted-quad IPv4 literals (rejecting leading zeros to block octal SSRF)
        // and block private/loopback/link-local/CGNAT/reserved ranges.
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else {
            return false
        }

        if labels.count == 4, labels.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) {
            // Reject octal-like leading zeros (e.g. `0177.0.0.1`, `012.0.0.1`).
            guard labels.allSatisfy({ !($0.count > 1 && $0.hasPrefix("0")) }) else {
                return false
            }
            let octets = labels.compactMap { Int($0) }
            guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else {
                return false
            }
            let a = octets[0]
            let b = octets[1]
            if a == 0 || a == 10 || a == 127 || a >= 224 {
                return false
            }
            if a == 100 && (64...127).contains(b) {
                return false
            }
            if a == 169 && b == 254 {
                return false
            }
            if a == 172 && (16...31).contains(b) {
                return false
            }
            if a == 192 && b == 168 {
                return false
            }
            if a == 198 && (18...19).contains(b) {
                return false
            }
            return true
        }

        // For DNS hostnames, enforce strict ASCII LDH labels (`1...63` chars) and an alphabetic or punycode TLD.
        // This eliminates hex/octal/mixed-radix IPv4 forms (`0x7f.0x0.0x0.0x1`, `127.0x1`, `0xa9.0xfe.0xa9.0xfe`).
        let allValidDNSLabels = labels.allSatisfy { label in
            guard !label.isEmpty,
                  label.count <= 63,
                  !label.hasPrefix("-"),
                  !label.hasSuffix("-")
            else {
                return false
            }
            return label.unicodeScalars.allSatisfy { scalar in
                let v = scalar.value
                let isLower = v >= 0x61 && v <= 0x7A
                let isDigit = v >= 0x30 && v <= 0x39
                let isHyphen = v == 0x2D
                return isLower || isDigit || isHyphen
            }
        }
        guard allValidDNSLabels, let tld = labels.last else {
            return false
        }

        let isAlphabeticTLD = tld.count >= 2 && tld.unicodeScalars.allSatisfy { scalar in
            scalar.value >= 0x61 && scalar.value <= 0x7A
        }
        let isPunycodeTLD = tld.hasPrefix("xn--") && tld.count > 4
        return isAlphabeticTLD || isPunycodeTLD
    }

    private static func isYouTubeMediaStreamHost(_ host: String) -> Bool {
        guard host.hasSuffix(".googlevideo.com") else {
            return false
        }
        let prefixLength = host.count - ".googlevideo.com".count
        return prefixLength > 0
    }

    private static func allowedHosts(for policy: URLValidationPolicy) -> Set<String> {
        switch policy {
        case .api:
            return apiAllowedHosts
        case .mediaImage:
            return mediaImageAllowedHosts
        case .webTopLevel:
            return webTopLevelAllowedHosts
        case .directAudio(let allowedRemoteHosts):
            return Set(allowedRemoteHosts.map { $0.lowercased() })
        case .directAudioPublicHTTPS, .publicHTTPSAPI, .resolvedYouTubeAudioStream, .localArtworkFile:
            return []
        }
    }
}
