import Foundation

/// Typed errors thrown by MusiVibe's input, URL, and API-secret security guards.
enum SecurityError: Error, Equatable, Sendable {
    case emptyInput
    case inputTooShort(minimum: Int)
    case invalidURL
    case insecureScheme(String?)
    case credentialsNotAllowed
    case disallowedHost(String)
    case disallowedPort(Int)
    case missingAPIKey
    case missingBundleIdentifier
}
