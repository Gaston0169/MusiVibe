import Foundation

/// Detailed outcome returned by an audio stream resolver so composite chains can skip fallback
/// calls immediately for active live broadcasts instead of incurring unnecessary timeout latency.
enum YouTubeAudioStreamOutcome: Equatable, Sendable {
    case resolved(URL)
    case liveStream
    case unavailable
}

/// Client descriptor used by `OnDeviceYouTubeStreamResolver` when requesting `/youtubei/v1/player`.
///
/// Maintenance note (personal sideloaded `.ipa` scope): if YouTube rotates client version requirements,
/// update `clientVersion`, `userAgent`, or the profile ordering in `defaultProfiles` without touching
/// playback engines or coordinator logic.
struct YouTubeInnertubeClientProfile: Equatable, Sendable {
    static let playerEndpointURLString = "https://www.youtube.com/youtubei/v1/player?prettyPrint=false"
    static let requestTimeout: TimeInterval = 8

    let clientName: String
    let clientVersion: String
    let clientNameHeaderValue: String
    let userAgent: String
    let deviceMake: String?
    let deviceModel: String?
    let osName: String?
    let osVersion: String?
    let androidSdkVersion: Int?
    let embedURL: String?

    static let androidVR = YouTubeInnertubeClientProfile(
        clientName: "ANDROID_VR",
        clientVersion: "1.65.10",
        clientNameHeaderValue: "28",
        userAgent: "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
        deviceMake: "Oculus",
        deviceModel: "Quest 3",
        osName: "Android",
        osVersion: "12L",
        androidSdkVersion: 32,
        embedURL: nil
    )

    static let iOS = YouTubeInnertubeClientProfile(
        clientName: "IOS",
        clientVersion: "20.10.4",
        clientNameHeaderValue: "5",
        userAgent: "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
        deviceMake: "Apple",
        deviceModel: "iPhone16,2",
        osName: "iPhone",
        osVersion: "18.3.2.22D82",
        androidSdkVersion: nil,
        embedURL: nil
    )

    static let tvEmbedded = YouTubeInnertubeClientProfile(
        clientName: "TVHTML5_SIMPLY_EMBEDDED_PLAYER",
        clientVersion: "2.0",
        clientNameHeaderValue: "85",
        userAgent: "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version",
        deviceMake: nil,
        deviceModel: nil,
        osName: nil,
        osVersion: nil,
        androidSdkVersion: nil,
        embedURL: "https://www.youtube.com"
    )

    static let defaultProfiles: [YouTubeInnertubeClientProfile] = [
        .androidVR,
        .iOS,
        .tvEmbedded
    ]

    /// Builds a validated HTTPS POST `URLRequest` for `/youtubei/v1/player` with zero hardcoded secrets.
    func makePlayerRequest(for videoID: String) throws(NetworkError) -> URLRequest {
        guard let sanitizedID = YouTubeVideoIDValidator.sanitize(videoID) else {
            throw .security(.emptyInput)
        }

        let validatedURL: URL
        do throws(SecurityError) {
            validatedURL = try URLValidator.validate(Self.playerEndpointURLString, policy: .webTopLevel)
        } catch {
            throw .security(error)
        }

        let payload = InnertubePlayerRequestPayload(
            videoId: sanitizedID,
            contentCheckOk: true,
            racyCheckOk: true,
            context: InnertubeContextPayload(
                client: InnertubeClientPayload(
                    clientName: clientName,
                    clientVersion: clientVersion,
                    deviceMake: deviceMake,
                    deviceModel: deviceModel,
                    osName: osName,
                    osVersion: osVersion,
                    androidSdkVersion: androidSdkVersion,
                    hl: "en",
                    gl: "US"
                ),
                thirdParty: embedURL.map { InnertubeThirdPartyPayload(embedUrl: $0) }
            )
        )

        let bodyData: Data
        do {
            bodyData = try JSONEncoder().encode(payload)
        } catch {
            throw .decodingFailed
        }

        var request = URLRequest(url: validatedURL)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.requestTimeout
        request.httpBody = bodyData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue(clientNameHeaderValue, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        return request
    }
}

private struct InnertubePlayerRequestPayload: Encodable, Sendable {
    let videoId: String
    let contentCheckOk: Bool
    let racyCheckOk: Bool
    let context: InnertubeContextPayload
}

private struct InnertubeContextPayload: Encodable, Sendable {
    let client: InnertubeClientPayload
    let thirdParty: InnertubeThirdPartyPayload?
}

private struct InnertubeClientPayload: Encodable, Sendable {
    let clientName: String
    let clientVersion: String
    let deviceMake: String?
    let deviceModel: String?
    let osName: String?
    let osVersion: String?
    let androidSdkVersion: Int?
    let hl: String
    let gl: String
}

private struct InnertubeThirdPartyPayload: Encodable, Sendable {
    let embedUrl: String
}

/// Actor-isolated ephemeral HTTP client strictly pinned to YouTube top-level HTTPS origins.
///
/// Does not accept or transmit Google API keys, Bundle Identifiers, or persistent cookies.
actor OnDeviceStreamHTTPClient: HTTPClientProtocol {
    static let defaultRequestTimeout: TimeInterval = 8
    static let defaultResourceTimeout: TimeInterval = 15

    private let session: URLSession
    private let ownsSession: Bool
    private let rateLimiter: RateLimiter

    init(
        session: URLSession? = nil,
        rateLimiter: RateLimiter = RateLimiter(capacity: 6, refillPerSecond: 3)
    ) {
        self.ownsSession = session == nil
        self.session = session ?? Self.makeDefaultSession()
        self.rateLimiter = rateLimiter
    }

    deinit {
        if ownsSession {
            session.invalidateAndCancel()
        }
    }

    func send(_ request: URLRequest) async throws(NetworkError) -> HTTPResponse {
        guard !Task.isCancelled else {
            throw .cancelled
        }

        guard let url = request.url else {
            throw .security(.invalidURL)
        }

        do throws(SecurityError) {
            _ = try URLValidator.validate(url, policy: .webTopLevel)
        } catch {
            throw .security(error)
        }

        try await rateLimiter.acquire()

        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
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
        case 429:
            let retryAfter = Self.parseRetryAfter(httpResponse.value(forHTTPHeaderField: "Retry-After"))
            throw .rateLimited(retryAfterSeconds: retryAfter)
        default:
            throw .httpStatus(code: httpResponse.statusCode, message: nil)
        }
    }

    private static func makeDefaultSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = defaultRequestTimeout
        configuration.timeoutIntervalForResource = defaultResourceTimeout
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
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

/// Pure, deterministic parser selecting the highest-priority `AVPlayer`-compatible direct M4A/AAC
/// audio URL from an Innertube `/youtubei/v1/player` JSON payload.
enum YouTubePlayerResponseParser: Sendable {
    static let expirationSafetyMargin: TimeInterval = 60

    enum ParseResult: Equatable, Sendable {
        case resolved(url: URL, expiresAt: Date?)
        case liveStream
        case unplayable
    }

    /// Parses `data` and validates every candidate stream URL against `URLValidator(.resolvedYouTubeAudioStream)`.
    static func parse(data: Data, now: Date) -> ParseResult {
        guard !data.isEmpty,
              let dto = try? JSONDecoder().decode(PlayerResponseDTO.self, from: data)
        else {
            return .unplayable
        }

        if dto.videoDetails?.isLive == true {
            return .liveStream
        }

        let status = dto.playabilityStatus?.status?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard status == "OK", let streamingData = dto.streamingData else {
            return .unplayable
        }

        let responseExpiresAt: Date?
        if let expiresIn = streamingData.expiresInSeconds?.value, expiresIn > 0 {
            responseExpiresAt = now.addingTimeInterval(TimeInterval(expiresIn))
        } else {
            responseExpiresAt = nil
        }

        // Priority 1: Adaptive audio-only `audio/mp4` (M4A/AAC) streams playable natively by AVPlayer.
        let adaptiveCandidates: [(score: Int, bitrate: Int, url: URL, expiresAt: Date?)] = (streamingData.adaptiveFormats ?? []).compactMap { format in
            guard isAVPlayerCompatibleAudioFormat(format),
                  let validatedURL = validatedStreamURL(from: format.url),
                  let effectiveExpiry = validExpiration(
                      for: validatedURL,
                      fallbackExpiresAt: responseExpiresAt,
                      now: now
                  )
            else {
                return nil
            }

            let bitrate = max(0, format.averageBitrate?.value ?? format.bitrate?.value ?? 0)
            let itag = format.itag?.value
            let lowerMime = format.mimeType?.lowercased() ?? ""

            var score = 0
            // Prefer original/default audio track when multi-language dubbed tracks are present.
            if format.audioTrack == nil || format.audioTrack?.audioIsDefault == true {
                score += 2_000
            }
            if lowerMime.contains("mp4a") || lowerMime.contains("aac") {
                score += 1_000
            }
            if itag == 141 {
                score += 550
            } else if itag == 140 {
                score += 500
            } else if itag == 139 {
                score += 200
            }
            return (score: score, bitrate: bitrate, url: validatedURL, expiresAt: effectiveExpiry)
        }

        if let bestAdaptive = adaptiveCandidates.max(by: { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score < rhs.score
            }
            return lhs.bitrate < rhs.bitrate
        }) {
            return .resolved(url: bestAdaptive.url, expiresAt: bestAdaptive.expiresAt)
        }

        // Priority 2: Progressive muxed `video/mp4` with AAC audio (e.g. itag 18) when no M4A adaptive track exists.
        let progressiveCandidates: [(score: Int, bitrate: Int, url: URL, expiresAt: Date?)] = (streamingData.formats ?? []).compactMap { format in
            guard isAVPlayerCompatibleMuxedMP4(format),
                  let validatedURL = validatedStreamURL(from: format.url),
                  let effectiveExpiry = validExpiration(
                      for: validatedURL,
                      fallbackExpiresAt: responseExpiresAt,
                      now: now
                  )
            else {
                return nil
            }

            let bitrate = max(0, format.averageBitrate?.value ?? format.bitrate?.value ?? 0)
            let score = (format.itag?.value == 18) ? 500 : 100
            return (score: score, bitrate: bitrate, url: validatedURL, expiresAt: effectiveExpiry)
        }

        if let bestProgressive = progressiveCandidates.max(by: { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score < rhs.score
            }
            return lhs.bitrate < rhs.bitrate
        }) {
            return .resolved(url: bestProgressive.url, expiresAt: bestProgressive.expiresAt)
        }

        return .unplayable
    }

    // MARK: - Private Helpers

    private static func isAVPlayerCompatibleAudioFormat(_ format: StreamFormatDTO) -> Bool {
        // Formats without a direct `url` (e.g. `signatureCipher`-only entries) cannot be played directly.
        guard let rawURL = format.url?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawURL.isEmpty,
              let rawMime = format.mimeType?.lowercased()
        else {
            return false
        }

        let baseMime = rawMime.split(separator: ";", maxSplits: 1).first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""

        // Reject codecs/containers not natively supported by iOS AVPlayer.
        if rawMime.contains("webm")
            || rawMime.contains("opus")
            || rawMime.contains("vorbis")
            || rawMime.contains("vp9")
            || rawMime.contains("av01")
            || rawMime.contains("ec-3")
            || rawMime.contains("ac-3") {
            return false
        }

        return baseMime == "audio/mp4" || baseMime == "audio/m4a" || baseMime == "audio/aac"
    }

    private static func isAVPlayerCompatibleMuxedMP4(_ format: StreamFormatDTO) -> Bool {
        guard let rawURL = format.url?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawURL.isEmpty,
              let rawMime = format.mimeType?.lowercased()
        else {
            return false
        }

        let baseMime = rawMime.split(separator: ";", maxSplits: 1).first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""

        if rawMime.contains("webm") || rawMime.contains("opus") || rawMime.contains("vorbis") {
            return false
        }
        return baseMime == "video/mp4"
    }

    private static func validatedStreamURL(from rawURL: String?) -> URL? {
        guard let rawURL else {
            return nil
        }
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        return try? URLValidator.validate(trimmed, policy: .resolvedYouTubeAudioStream)
    }

    /// Computes the conservative stream expiry timestamp from the URL's `expire=` parameter
    /// and/or `streamingData.expiresInSeconds`. Returns `nil` (rejecting the candidate) only when
    /// an explicit expiration timestamp is already in the past.
    private static func validExpiration(
        for url: URL,
        fallbackExpiresAt: Date?,
        now: Date
    ) -> Date?? {
        let queryExpireDate: Date?
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let rawExpire = components.queryItems?.first(where: { $0.name.lowercased() == "expire" })?.value,
           let epochSeconds = TimeInterval(rawExpire),
           epochSeconds.isFinite,
           epochSeconds > 0 {
            queryExpireDate = Date(timeIntervalSince1970: epochSeconds)
        } else {
            queryExpireDate = nil
        }

        let earliest: Date?
        switch (queryExpireDate, fallbackExpiresAt) {
        case (let lhs?, let rhs?):
            earliest = min(lhs, rhs)
        case (let lhs?, nil):
            earliest = lhs
        case (nil, let rhs?):
            earliest = rhs
        case (nil, nil):
            earliest = nil
        }

        if let earliest {
            guard earliest > now else {
                return nil
            }
            let safeDate = earliest.addingTimeInterval(-expirationSafetyMargin)
            return .some(safeDate)
        }
        return .some(nil)
    }

    // MARK: - Decodable DTOs

    private struct PlayerResponseDTO: Decodable, Sendable {
        let playabilityStatus: PlayabilityStatusDTO?
        let videoDetails: VideoDetailsDTO?
        let streamingData: StreamingDataDTO?
    }

    private struct PlayabilityStatusDTO: Decodable, Sendable {
        let status: String?
    }

    private struct VideoDetailsDTO: Decodable, Sendable {
        let isLive: Bool?
    }

    private struct StreamingDataDTO: Decodable, Sendable {
        let expiresInSeconds: FlexibleIntValue?
        let formats: [StreamFormatDTO]?
        let adaptiveFormats: [StreamFormatDTO]?
    }

    private struct StreamFormatDTO: Decodable, Sendable {
        let itag: FlexibleIntValue?
        let url: String?
        let mimeType: String?
        let bitrate: FlexibleIntValue?
        let averageBitrate: FlexibleIntValue?
        let audioTrack: AudioTrackDTO?
    }

    private struct AudioTrackDTO: Decodable, Sendable {
        let audioIsDefault: Bool?
    }

    private struct FlexibleIntValue: Decodable, Sendable {
        let value: Int

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let intValue = try? container.decode(Int.self) {
                self.value = intValue
                return
            }
            if let stringValue = try? container.decode(String.self),
               let parsed = Int(stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) {
                self.value = parsed
                return
            }
            throw DecodingError.typeMismatch(
                Int.self,
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Expected Int or numeric String"
                )
            )
        }
    }
}

/// On-device Swift 6 `actor` resolving direct `AVPlayer`-compatible M4A/AAC (`audio/mp4`) URLs
/// directly from YouTube's `/youtubei/v1/player` endpoint with bounded LRU TTL caching and
/// ordered client profile fallback.
actor OnDeviceYouTubeStreamResolver: DetailedYouTubeAudioStreamResolving {
    static let defaultCacheTTL: TimeInterval = 5 * 60

    private struct CacheEntry: Sendable {
        let url: URL
        let expiresAt: Date
        var lastAccessedTick: UInt64
    }

    private let httpClient: any HTTPClientProtocol
    private let profiles: [YouTubeInnertubeClientProfile]
    private let timeProvider: any TimeProviding
    private let cacheTTL: TimeInterval
    private let maxCacheEntries: Int

    private var cache: [String: CacheEntry] = [:]
    private var accessCounter: UInt64 = 0

    init(
        httpClient: any HTTPClientProtocol = OnDeviceStreamHTTPClient(),
        profiles: [YouTubeInnertubeClientProfile] = YouTubeInnertubeClientProfile.defaultProfiles,
        timeProvider: any TimeProviding = SystemTimeProvider(),
        cacheTTL: TimeInterval = OnDeviceYouTubeStreamResolver.defaultCacheTTL,
        maxCacheEntries: Int = 64
    ) {
        self.httpClient = httpClient
        self.profiles = profiles
        self.timeProvider = timeProvider
        self.cacheTTL = max(1, cacheTTL)
        self.maxCacheEntries = max(1, maxCacheEntries)
    }

    func resolveAudioStreamURL(for videoID: String) async -> URL? {
        switch await resolveStreamOutcome(for: videoID) {
        case .resolved(let url):
            return url
        case .liveStream, .unavailable:
            return nil
        }
    }

    /// Resolves `videoID` with typed distinction between a valid M4A URL, an active live broadcast,
    /// and an unavailable/unsupported format so composite fallback chains avoid wasted retries on live streams.
    func resolveStreamOutcome(for videoID: String) async -> YouTubeAudioStreamOutcome {
        guard let sanitizedID = YouTubeVideoIDValidator.sanitize(videoID) else {
            return .unavailable
        }

        let now = timeProvider.now()
        if let entry = cache[sanitizedID] {
            if entry.expiresAt > now {
                cache[sanitizedID] = CacheEntry(
                    url: entry.url,
                    expiresAt: entry.expiresAt,
                    lastAccessedTick: nextTick()
                )
                return .resolved(entry.url)
            }
            cache.removeValue(forKey: sanitizedID)
        }

        for profile in profiles {
            guard !Task.isCancelled else {
                return .unavailable
            }
            guard let request = try? profile.makePlayerRequest(for: sanitizedID) else {
                continue
            }

            do throws(NetworkError) {
                let response = try await httpClient.send(request)
                let parseNow = timeProvider.now()
                switch YouTubePlayerResponseParser.parse(data: response.data, now: parseNow) {
                case .resolved(let streamURL, let streamExpiresAt):
                    storeInCache(streamURL, forVideoID: sanitizedID, streamExpiresAt: streamExpiresAt, now: parseNow)
                    return .resolved(streamURL)
                case .liveStream:
                    return .liveStream
                case .unplayable:
                    continue
                }
            } catch {
                if error == .cancelled {
                    return .unavailable
                }
                continue
            }
        }

        return .unavailable
    }

    /// Evicts any cached stream URL for `videoID` (e.g., after a mid-playback HTTP 403 or expiration failure).
    func invalidateCachedStream(for videoID: String) {
        guard let sanitizedID = YouTubeVideoIDValidator.sanitize(videoID) else {
            return
        }
        cache.removeValue(forKey: sanitizedID)
    }

    private func storeInCache(
        _ url: URL,
        forVideoID videoID: String,
        streamExpiresAt: Date?,
        now: Date
    ) {
        let defaultExpiry = now.addingTimeInterval(cacheTTL)
        let effectiveExpiry: Date
        if let streamExpiresAt {
            effectiveExpiry = min(defaultExpiry, streamExpiresAt)
        } else {
            effectiveExpiry = defaultExpiry
        }

        guard effectiveExpiry > now else {
            return
        }

        cache[videoID] = CacheEntry(
            url: url,
            expiresAt: effectiveExpiry,
            lastAccessedTick: nextTick()
        )
        while cache.count > maxCacheEntries {
            guard let lruKey = cache.min(by: { $0.value.lastAccessedTick < $1.value.lastAccessedTick })?.key else {
                break
            }
            cache.removeValue(forKey: lruKey)
        }
    }

    private func nextTick() -> UInt64 {
        accessCounter += 1
        return accessCounter
    }
}
