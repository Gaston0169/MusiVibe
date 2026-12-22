import Foundation

/// Resolves direct `AVPlayer`-compatible HTTPS audio stream URLs for YouTube video IDs.
protocol YouTubeAudioStreamResolving: Sendable {
    func resolveAudioStreamURL(for videoID: String) async -> URL?
    func invalidateCachedStream(for videoID: String) async
}

/// Extended resolver contract surfacing live-stream outcomes so composite chains skip redundant fallback lookups.
protocol DetailedYouTubeAudioStreamResolving: YouTubeAudioStreamResolving {
    func resolveStreamOutcome(for videoID: String) async -> YouTubeAudioStreamOutcome
}

/// Chains a primary on-device stream resolver with an optional secondary fallback resolver.
actor CompositeYouTubeAudioStreamResolver: YouTubeAudioStreamResolving {
    private let primary: any DetailedYouTubeAudioStreamResolving
    private let fallback: (any YouTubeAudioStreamResolving)?

    init(
        primary: any DetailedYouTubeAudioStreamResolving,
        fallback: (any YouTubeAudioStreamResolving)? = nil
    ) {
        self.primary = primary
        self.fallback = fallback
    }

    func resolveAudioStreamURL(for videoID: String) async -> URL? {
        guard !Task.isCancelled else {
            return nil
        }

        switch await primary.resolveStreamOutcome(for: videoID) {
        case .resolved(let url):
            return url
        case .liveStream:
            return nil
        case .unavailable:
            guard !Task.isCancelled, let fallback else {
                return nil
            }
            return await fallback.resolveAudioStreamURL(for: videoID)
        }
    }

    func invalidateCachedStream(for videoID: String) async {
        await primary.invalidateCachedStream(for: videoID)
        if let fallback {
            await fallback.invalidateCachedStream(for: videoID)
        }
    }
}

/// Actor resolving M4A/AAC (`audio/mp4`) direct streams from Invidious instances with a 5-minute TTL cache.
actor InvidiousAudioStreamResolver: YouTubeAudioStreamResolving {
    static let defaultCacheTTL: TimeInterval = 5 * 60

    private struct CacheEntry: Sendable {
        let url: URL
        let expiresAt: Date
        var lastAccessedTick: UInt64
    }

    private let httpClient: any HTTPClientProtocol
    private let instanceRegistry: InvidiousInstanceRegistry
    private let timeProvider: any TimeProviding
    private let cacheTTL: TimeInterval
    private let maxCacheEntries: Int
    private let maxInstanceAttempts: Int
    private let requestTimeout: TimeInterval?

    private var cache: [String: CacheEntry] = [:]
    private var accessCounter: UInt64 = 0

    init(
        httpClient: any HTTPClientProtocol = InvidiousHTTPClient(),
        instanceRegistry: InvidiousInstanceRegistry = InvidiousInstanceRegistry(),
        timeProvider: any TimeProviding = SystemTimeProvider(),
        cacheTTL: TimeInterval = InvidiousAudioStreamResolver.defaultCacheTTL,
        maxCacheEntries: Int = 64,
        maxInstanceAttempts: Int = 3,
        requestTimeout: TimeInterval? = nil
    ) {
        self.httpClient = httpClient
        self.instanceRegistry = instanceRegistry
        self.timeProvider = timeProvider
        self.cacheTTL = max(1, cacheTTL)
        self.maxCacheEntries = max(1, maxCacheEntries)
        self.maxInstanceAttempts = max(1, maxInstanceAttempts)
        self.requestTimeout = requestTimeout.map { max(1, $0) }
    }

    /// Resolves and caches an `AVPlayer`-compatible direct HTTPS audio URL, returning `nil` on any failure
    /// or unsupported stream format so `PlayerCoordinator` can fall back cleanly to `YouTubePlayerEngine`.
    func resolveAudioStreamURL(for videoID: String) async -> URL? {
        guard let sanitizedID = YouTubeVideoIDValidator.sanitize(videoID) else {
            return nil
        }

        let now = timeProvider.now()
        if let entry = cache[sanitizedID] {
            if entry.expiresAt > now {
                cache[sanitizedID] = CacheEntry(
                    url: entry.url,
                    expiresAt: entry.expiresAt,
                    lastAccessedTick: nextTick()
                )
                return entry.url
            }
            cache.removeValue(forKey: sanitizedID)
        }

        var candidates = await instanceRegistry.candidateBaseURLs()
        if candidates.isEmpty {
            _ = await instanceRegistry.refreshDirectoryIfNeeded(using: httpClient)
            candidates = await instanceRegistry.candidateBaseURLs()
        }
        guard !candidates.isEmpty else {
            return nil
        }

        let attemptsLimit = min(maxInstanceAttempts, candidates.count)
        for index in 0..<attemptsLimit {
            guard !Task.isCancelled else {
                return nil
            }
            let baseURL = candidates[index]
            guard var request = try? InvidiousEndpoint.videoDetail(baseURL: baseURL, videoID: sanitizedID) else {
                continue
            }
            if let requestTimeout {
                request.timeoutInterval = requestTimeout
            }

            do {
                let response = try await httpClient.send(request)
                let watchDTO = try JSONDecoder().decode(InvidiousWatchDTO.self, from: response.data)
                if watchDTO.liveNow == true {
                    await instanceRegistry.markSucceeded(baseURL)
                    return nil
                }
                if let streamURL = watchDTO.bestAVPlayerAudioURL(instanceBaseURL: baseURL) {
                    await instanceRegistry.markSucceeded(baseURL)
                    storeInCache(streamURL, forVideoID: sanitizedID)
                    return streamURL
                }
            } catch let error as NetworkError {
                if error == .cancelled {
                    return nil
                }
                await instanceRegistry.markFailed(baseURL)
            } catch {
                await instanceRegistry.markFailed(baseURL)
            }
        }

        return nil
    }

    /// Evicts any cached stream URL for `videoID` (e.g. after a mid-playback HTTP 403 or expiration failure).
    func invalidateCachedStream(for videoID: String) {
        guard let sanitizedID = YouTubeVideoIDValidator.sanitize(videoID) else {
            return
        }
        cache.removeValue(forKey: sanitizedID)
    }

    private func storeInCache(_ url: URL, forVideoID videoID: String) {
        let now = timeProvider.now()
        cache[videoID] = CacheEntry(
            url: url,
            expiresAt: now.addingTimeInterval(cacheTTL),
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
