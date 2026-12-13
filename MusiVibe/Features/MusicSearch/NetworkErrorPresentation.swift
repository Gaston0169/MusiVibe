import Foundation

/// Localized presentation metadata for displaying a `NetworkError` in the UI.
struct ErrorPresentation: Equatable, Sendable {
    let titleKey: String
    let messageKey: String
    let isRetryable: Bool
}

/// Pure mapper translating typed `NetworkError` cases into localized presentation keys.
enum NetworkErrorMessageResolver: Sendable {
    static func resolve(_ error: NetworkError) -> ErrorPresentation {
        switch error {
        case .offline:
            ErrorPresentation(
                titleKey: "error.offline.title",
                messageKey: "error.offline.message",
                isRetryable: true
            )
        case .timeout:
            ErrorPresentation(
                titleKey: "error.timeout.title",
                messageKey: "error.timeout.message",
                isRetryable: true
            )
        case .quotaExceeded:
            ErrorPresentation(
                titleKey: "error.quota.title",
                messageKey: "error.quota.message",
                isRetryable: false
            )
        case .rateLimited:
            ErrorPresentation(
                titleKey: "error.rate_limited.title",
                messageKey: "error.rate_limited.message",
                isRetryable: true
            )
        case .security(.missingAPIKey), .security(.missingBundleIdentifier):
            ErrorPresentation(
                titleKey: "state.api_key_missing.title",
                messageKey: "state.api_key_missing.message",
                isRetryable: false
            )
        case .security(.emptyInput), .security(.inputTooShort):
            ErrorPresentation(
                titleKey: "search.error.too_short.title",
                messageKey: "search.error.too_short.message",
                isRetryable: false
            )
        case .cancelled:
            ErrorPresentation(
                titleKey: "error.generic.title",
                messageKey: "error.generic.message",
                isRetryable: true
            )
        case .security, .httpStatus, .invalidResponse, .decodingFailed:
            ErrorPresentation(
                titleKey: "error.generic.title",
                messageKey: "error.generic.message",
                isRetryable: true
            )
        }
    }
}
