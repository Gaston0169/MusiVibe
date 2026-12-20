import Foundation

/// Actor managing validated HTTPS Invidious instances with failure cooldowns, directory refresh, and failover rotation.
actor InvidiousInstanceRegistry {
    static let defaultCooldownInterval: TimeInterval = 5 * 60
    static let defaultDirectoryRefreshTTL: TimeInterval = 60 * 60

    static let defaultSeedURLStrings: [String] = [
        InvidiousEndpoint.defaultInstanceURLString,
        "https://inv.perditum.com",
        "https://yewtu.be"
    ]

    private let timeProvider: any TimeProviding
    private let cooldownInterval: TimeInterval
    private let directoryRefreshTTL: TimeInterval

    private var instances: [InvidiousInstance]
    private var activeHost: String?
    private var failedUntilByHost: [String: Date] = [:]
    private var lastDirectoryRefresh: Date?

    init(
        seedInstances: [InvidiousInstance]? = nil,
        timeProvider: any TimeProviding = SystemTimeProvider(),
        cooldownInterval: TimeInterval = InvidiousInstanceRegistry.defaultCooldownInterval,
        directoryRefreshTTL: TimeInterval = InvidiousInstanceRegistry.defaultDirectoryRefreshTTL
    ) {
        self.timeProvider = timeProvider
        self.cooldownInterval = max(1, cooldownInterval)
        self.directoryRefreshTTL = max(1, directoryRefreshTTL)

        let resolvedSeeds: [InvidiousInstance]
        if let seedInstances {
            resolvedSeeds = Self.deduplicatedValidInstances(seedInstances)
        } else {
            resolvedSeeds = Self.defaultSeeds()
        }
        self.instances = resolvedSeeds
        self.activeHost = resolvedSeeds.first?.baseURL.host(percentEncoded: false)?.lowercased()
    }

    /// Returns candidate instance base URLs ordered by active preference, deferring hosts currently in cooldown.
    func candidateBaseURLs() -> [URL] {
        let now = timeProvider.now()
        var healthy: [InvidiousInstance] = []
        var coolingDown: [InvidiousInstance] = []

        for instance in instances {
            guard let host = Self.hostKey(for: instance.baseURL) else {
                continue
            }
            if let expiry = failedUntilByHost[host], expiry > now {
                coolingDown.append(instance)
            } else {
                failedUntilByHost.removeValue(forKey: host)
                healthy.append(instance)
            }
        }

        let prioritizedHealthy = prioritizeActive(in: healthy)
        let prioritizedCooling = prioritizeActive(in: coolingDown)
        return (prioritizedHealthy + prioritizedCooling).map(\.baseURL)
    }

    /// Returns the currently registered validated instances.
    func registeredInstances() -> [InvidiousInstance] {
        instances
    }

    /// Marks `baseURL` as healthy and pins it as the preferred active instance.
    func markSucceeded(_ baseURL: URL) {
        guard let host = Self.hostKey(for: baseURL) else {
            return
        }
        failedUntilByHost.removeValue(forKey: host)
        activeHost = host
    }

    /// Marks `baseURL` as temporarily unhealthy and rotates `activeHost` to the next healthy instance.
    func markFailed(_ baseURL: URL) {
        guard let host = Self.hostKey(for: baseURL) else {
            return
        }
        let now = timeProvider.now()
        failedUntilByHost[host] = now.addingTimeInterval(cooldownInterval)

        if activeHost == host {
            let nextHealthy = instances.first { candidate in
                guard let candidateHost = Self.hostKey(for: candidate.baseURL),
                      candidateHost != host
                else {
                    return false
                }
                if let expiry = failedUntilByHost[candidateHost] {
                    return expiry <= now
                }
                return true
            }
            activeHost = nextHealthy.flatMap { Self.hostKey(for: $0.baseURL) }
        }
    }

    /// Refreshes the instance list from `api.invidious.io/instances.json` at most once per `directoryRefreshTTL`.
    @discardableResult
    func refreshDirectoryIfNeeded(using httpClient: any HTTPClientProtocol) async -> Int {
        let now = timeProvider.now()
        if let lastDirectoryRefresh, now.timeIntervalSince(lastDirectoryRefresh) < directoryRefreshTTL {
            return 0
        }

        guard let request = try? InvidiousEndpoint.instancesDirectory() else {
            return 0
        }

        do {
            let response = try await httpClient.send(request)
            lastDirectoryRefresh = timeProvider.now()
            let discovered = InvidiousInstanceDirectoryParser.parse(response.data)
            return mergeDiscoveredInstances(discovered)
        } catch {
            return 0
        }
    }

    /// Probes candidate instances sequentially using a 5s health check and selects the first working instance.
    func probeAndSelectWorkingInstance(using httpClient: any HTTPClientProtocol) async -> URL? {
        for baseURL in candidateBaseURLs() {
            guard !Task.isCancelled else {
                return nil
            }
            guard let request = try? InvidiousEndpoint.healthCheck(baseURL: baseURL) else {
                continue
            }
            do throws(NetworkError) {
                let response = try await httpClient.send(request)
                if let items = try? JSONDecoder().decode([InvidiousTrendingVideoDTO].self, from: response.data),
                   !items.isEmpty {
                    markSucceeded(baseURL)
                    return baseURL
                }
                markFailed(baseURL)
            } catch {
                if error == .cancelled {
                    return nil
                }
                markFailed(baseURL)
            }
        }
        return nil
    }

    private func mergeDiscoveredInstances(_ discovered: [InvidiousInstance]) -> Int {
        var existingHosts = Set(instances.compactMap { Self.hostKey(for: $0.baseURL) })
        var addedCount = 0

        for candidate in discovered {
            guard let host = Self.hostKey(for: candidate.baseURL),
                  existingHosts.insert(host).inserted
            else {
                continue
            }
            instances.append(candidate)
            addedCount += 1
        }

        if activeHost == nil {
            activeHost = instances.first.flatMap { Self.hostKey(for: $0.baseURL) }
        }
        return addedCount
    }

    private func prioritizeActive(in list: [InvidiousInstance]) -> [InvidiousInstance] {
        guard let activeHost else {
            return list
        }
        var preferred: [InvidiousInstance] = []
        var others: [InvidiousInstance] = []
        for item in list {
            if Self.hostKey(for: item.baseURL) == activeHost {
                preferred.append(item)
            } else {
                others.append(item)
            }
        }
        return preferred + others
    }

    private static func defaultSeeds() -> [InvidiousInstance] {
        defaultSeedURLStrings.compactMap { raw in
            guard let baseURL = try? InvidiousEndpoint.normalizedBaseURL(raw),
                  let host = hostKey(for: baseURL)
            else {
                return nil
            }
            return InvidiousInstance(name: host, baseURL: baseURL, region: nil)
        }
    }

    private static func deduplicatedValidInstances(_ rawInstances: [InvidiousInstance]) -> [InvidiousInstance] {
        var seenHosts = Set<String>()
        var result: [InvidiousInstance] = []
        for item in rawInstances {
            guard let normalized = try? InvidiousEndpoint.normalizedBaseURL(item.baseURL.absoluteString),
                  let host = hostKey(for: normalized),
                  seenHosts.insert(host).inserted
            else {
                continue
            }
            result.append(InvidiousInstance(name: item.name, baseURL: normalized, region: item.region))
        }
        return result
    }

    private static func hostKey(for url: URL) -> String? {
        guard let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else {
            return nil
        }
        return host
    }
}
