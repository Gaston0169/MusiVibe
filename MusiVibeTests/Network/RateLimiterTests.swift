import Foundation
import Testing
@testable import MusiVibe

@Suite("RateLimiterTests")
struct RateLimiterTests {
    @Test func consumesUpToCapacityThenRejects() async {
        let clock = TestClock()
        let limiter = RateLimiter(capacity: 5, refillPerSecond: 2, timeProvider: clock)

        #expect(await limiter.availableTokens() == 5)

        for _ in 0..<5 {
            #expect(await limiter.tryAcquire() == true)
        }

        #expect(await limiter.tryAcquire() == false)
        #expect(await limiter.availableTokens() == 0)
        #expect(await limiter.tryAcquire(tokens: 0) == true)
        #expect(await limiter.tryAcquire(tokens: -1) == false)
        #expect(await limiter.tryAcquire(tokens: .nan) == false)
    }

    @Test func refillsProportionallyAndCapsAtCapacity() async {
        let clock = TestClock()
        let limiter = RateLimiter(capacity: 5, refillPerSecond: 2, timeProvider: clock)

        for _ in 0..<5 {
            #expect(await limiter.tryAcquire() == true)
        }
        #expect(await limiter.tryAcquire() == false)

        clock.advance(by: 0.5)
        #expect(await limiter.availableTokens() == 1)
        #expect(await limiter.tryAcquire() == true)
        #expect(await limiter.tryAcquire() == false)

        clock.advance(by: 60)
        #expect(await limiter.availableTokens() == 5)
    }

    @Test func backwardClockJumpDoesNotYieldNegativeOrNaNTokens() async {
        let clock = TestClock()
        let limiter = RateLimiter(capacity: 5, refillPerSecond: 2, timeProvider: clock)

        #expect(await limiter.tryAcquire(tokens: 5) == true)
        clock.advance(by: -10)

        let tokensAfterJump = await limiter.availableTokens()
        #expect(tokensAfterJump.isFinite)
        #expect(tokensAfterJump >= 0)
        #expect(tokensAfterJump == 0)

        clock.advance(by: 1)
        #expect(await limiter.availableTokens() == 2)
    }

    @Test func acquireConsumesTokensWhenAvailable() async throws {
        let clock = TestClock()
        let limiter = RateLimiter(capacity: 5, refillPerSecond: 2, timeProvider: clock)

        #expect(await limiter.availableTokens() == 5)
        try await limiter.acquire(tokens: 1)
        #expect(await limiter.availableTokens() == 4)
    }

    @Test func acquireThrowsRateLimitedWhenRequestExceedsCapacity() async throws {
        let clock = TestClock()
        let limiter = RateLimiter(capacity: 5, refillPerSecond: 2, timeProvider: clock)

        await #expect(throws: NetworkError.rateLimited(retryAfterSeconds: nil)) {
            try await limiter.acquire(tokens: 6)
        }
        await #expect(throws: NetworkError.rateLimited(retryAfterSeconds: nil)) {
            try await limiter.acquire(tokens: -1)
        }
        await #expect(throws: NetworkError.rateLimited(retryAfterSeconds: nil)) {
            try await limiter.acquire(tokens: .nan)
        }
        try await limiter.acquire(tokens: 0)
        #expect(await limiter.availableTokens() == 5)
    }

    @Test func acquireRespectsTaskCancellation() async {
        let clock = TestClock()
        let limiter = RateLimiter(capacity: 5, refillPerSecond: 2, timeProvider: clock)
        let gate = CancellationGate()

        let task = Task {
            await gate.wait()
            try await limiter.acquire(tokens: 1)
        }
        task.cancel()
        await gate.open()

        await #expect(throws: NetworkError.cancelled) {
            try await task.value
        }
        #expect(await limiter.availableTokens() == 5)
    }
}

private actor CancellationGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen {
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume()
        }
    }
}
