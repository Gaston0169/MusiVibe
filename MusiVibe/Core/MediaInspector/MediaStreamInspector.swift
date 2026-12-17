import Foundation
import OSLog

/// Injectable transport/fixture boundary supplying raw JSON manifest bytes for a validated HTTPS URL.
///
/// Educational note: Abstracting data retrieval behind a protocol decouples inspection logic from
/// networking, allowing callers to plug in local JSON fixtures, authorized demo catalogs, or an
/// audited HTTP client without modifying parsing or ranking code.
protocol StreamManifestProviding: Sendable {
    func fetchManifest(for url: URL) async throws(StreamInspectionError) -> Data
}

/// Deterministic in-memory manifest provider backed by preloaded JSON fixtures (useful for demos and tests).
struct InMemoryStreamManifestProvider: StreamManifestProviding {
    private let responses: [URL: Result<Data, StreamInspectionError>]

    init(responses: [URL: Result<Data, StreamInspectionError>]) {
        self.responses = responses
    }

    func fetchManifest(for url: URL) async throws(StreamInspectionError) -> Data {
        guard let result = responses[url] else {
            throw .malformedResponse("no fixture registered for URL")
        }
        return try result.get()
    }
}

/// Layered educational service that validates a manifest URL, fetches raw manifest bytes from an
/// injected `StreamManifestProviding` source, and delegates decoding to `MediaStreamParser`.
///
/// - Important: **Compliance note.** This module is designed exclusively for inspecting generic,
///   authorized media manifests and local test fixtures. Extracting or downloading raw media streams
///   from YouTube (or other platforms) outside official APIs/players violates their Terms of Service
///   and introduces fragile runtime dependencies. Production apps must use official APIs/SDKs
///   (e.g., YouTube Data API v3 + IFrame Player, MusicKit) or user-owned/authorized media files.
struct MediaStreamInspector: Sendable {
    private let provider: any StreamManifestProviding
    private let logger: Logger

    init(
        provider: any StreamManifestProviding,
        subsystem: String = "com.musivibe.ios",
        category: String = "MediaStreamInspector"
    ) {
        self.provider = provider
        self.logger = Logger(subsystem: subsystem, category: category)
    }

    /// Validates `urlString`, fetches the raw manifest, and parses it into `StreamMetadata`.
    func inspect(urlString: String) async throws(StreamInspectionError) -> StreamMetadata {
        let validatedURL = try Self.validateManifestURL(urlString)
        let hostLabel = validatedURL.host(percentEncoded: false) ?? "unknown"
        logger.debug("Inspecting manifest from host: \(hostLabel, privacy: .public)")

        let data: Data
        do throws(StreamInspectionError) {
            data = try await provider.fetchManifest(for: validatedURL)
        } catch {
            logger.error("Manifest fetch failed with error: \(String(describing: error), privacy: .public)")
            throw error
        }

        do throws(StreamInspectionError) {
            let metadata = try MediaStreamParser.parse(data: data)
            logger.info(
                "Parsed manifest \(metadata.id, privacy: .public) with \(metadata.formats.count, privacy: .public) valid format(s)."
            )
            return metadata
        } catch {
            logger.error("Manifest parsing failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    /// Validates that `urlString` is a well-formed, public HTTPS URL (port 443, no credentials, no SSRF targets).
    static func validateManifestURL(_ urlString: String) throws(StreamInspectionError) -> URL {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw .invalidURL("URL is empty")
        }

        let validated: URL
        do throws(SecurityError) {
            validated = try URLValidator.validate(trimmed, policy: .directAudioPublicHTTPS)
        } catch {
            throw mapSecurityError(error)
        }

        guard !validated.isFileURL else {
            throw .unsupportedScheme(validated.scheme)
        }
        return validated
    }

    private static func mapSecurityError(_ error: SecurityError) -> StreamInspectionError {
        switch error {
        case .insecureScheme(let scheme):
            return .unsupportedScheme(scheme)
        case .credentialsNotAllowed:
            return .invalidURL("credentials in URL are not allowed")
        case .disallowedPort(let port):
            return .invalidURL("port \(port) is not allowed")
        case .disallowedHost(let host):
            return .invalidURL("host '\(host)' is not permitted")
        case .invalidURL:
            return .invalidURL("malformed URL syntax")
        case .emptyInput, .inputTooShort, .missingAPIKey, .missingBundleIdentifier:
            return .invalidURL("validation rejected")
        }
    }
}
