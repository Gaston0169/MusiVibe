import Foundation

/// Typed errors thrown by MusiVibe's networking, rate-limiting, and API client layers.
enum NetworkError: Error, Equatable, Sendable {
    case security(SecurityError)
    case offline
    case timeout
    case cancelled
    case quotaExceeded
    case rateLimited(retryAfterSeconds: TimeInterval?)
    case httpStatus(code: Int, message: String?)
    case invalidResponse
    case decodingFailed
}
