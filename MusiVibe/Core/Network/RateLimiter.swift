import Foundation

/// Abstraction over wall-clock time to keep rate-limiting and cache-TTL behavior deterministic in tests.
protocol TimeProviding: Sendable {
    func now() -> Date
}

/// Default wall-clock provider backed by `Date()`.
struct SystemTimeProvider: TimeProviding {
    init() {}

    func now() -> Date {
        Date()
    }
}

/// Actor-isolated token-bucket rate limiter protecting outbound API calls.
actor RateLimiter {
    let capacity: Double
    let refillPerSecond: Double

    private let timeProvider: any TimeProviding
    private var currentTokens: Double
    private var lastRefillDate: Date

    init(
        capacity: Double = 5,
        refillPerSecond: Double = 2,
        timeProvider: any TimeProviding = SystemTimeProvider()
    ) {
        let safeCapacity = max(1, capacity.isFinite ? capacity : 1)
        let safeRefillPerSecond = max(0.01, refillPerSecond.isFinite ? refillPerSecond : 1)
        self.capacity = safeCapacity
        self.refillPerSecond = safeRefillPerSecond
        self.timeProvider = timeProvider
        self.currentTokens = safeCapacity
        self.lastRefillDate = timeProvider.now()
    }

    /// Attempts to consume `tokens` immediately without suspending.
    func tryAcquire(tokens: Double = 1) -> Bool {
        guard tokens.isFinite, tokens >= 0 else {
            return false
        }
        if tokens == 0 {
            return true
        }
        refill()
        guard tokens <= currentTokens else {
            return false
        }
        currentTokens = max(0, currentTokens - tokens)
        return true
    }

    /// Consumes `tokens`, suspending cleanly until enough tokens refill or throwing `NetworkError`.
    func acquire(tokens: Double = 1) async throws(NetworkError) {
        if Task.isCancelled {
            throw .cancelled
        }
        guard tokens.isFinite, tokens >= 0, tokens <= capacity else {
            throw .rateLimited(retryAfterSeconds: nil)
        }
        if tokens == 0 {
            return
        }

        while true {
            if Task.isCancelled {
                throw .cancelled
            }
            refill()
            if currentTokens >= tokens {
                currentTokens = max(0, currentTokens - tokens)
                return
            }

            let waitSeconds = max(0.001, (tokens - currentTokens) / refillPerSecond)
            let sleepNanoseconds = Self.safeNanoseconds(from: waitSeconds)
            do {
                try await Task.sleep(nanoseconds: sleepNanoseconds)
            } catch {
                throw .cancelled
            }
        }
    }

    /// Returns the currently available token count after applying any elapsed refill.
    func availableTokens() -> Double {
        refill()
        return currentTokens
    }

    private func refill() {
        let now = timeProvider.now()
        let elapsed = now.timeIntervalSince(lastRefillDate)
        guard elapsed.isFinite else {
            if elapsed == .infinity {
                currentTokens = capacity
            }
            lastRefillDate = now
            return
        }

        if elapsed > 0 {
            let added = elapsed * refillPerSecond
            currentTokens = added.isFinite ? min(capacity, currentTokens + added) : capacity
            lastRefillDate = now
        } else if elapsed < 0 {
            lastRefillDate = now
        }
    }

    private static func safeNanoseconds(from seconds: TimeInterval) -> UInt64 {
        let minimumNanoseconds: UInt64 = 1_000_000
        let rawNanoseconds = seconds * 1_000_000_000
        guard rawNanoseconds.isFinite, rawNanoseconds > 0 else {
            return minimumNanoseconds
        }
        let maxRepresentableNanoseconds = Double(UInt64.max / 2)
        let bounded = min(rawNanoseconds, maxRepresentableNanoseconds)
        return max(minimumNanoseconds, UInt64(bounded))
    }
}
