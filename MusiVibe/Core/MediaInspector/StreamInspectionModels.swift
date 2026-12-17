import Foundation

/// Immutable descriptor for a single playable media representation inside a generic stream manifest.
struct MediaFormatDescriptor: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let container: String
    let audioCodec: String?
    let videoCodec: String?
    let bitrateBps: Int
    let sampleRateHz: Int?
    let url: URL

    /// `true` when the representation carries an audio track with no video stream.
    var isAudioOnly: Bool {
        audioCodec != nil && videoCodec == nil
    }

    /// `true` when the representation includes a video stream.
    var isVideo: Bool {
        videoCodec != nil
    }

    /// Bitrate rounded down to kilobits per second for human-readable display and comparison.
    var bitrateKbps: Int {
        max(0, bitrateBps / 1_000)
    }
}

/// Immutable, validated metadata extracted from a generic media stream manifest.
struct StreamMetadata: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let durationSeconds: TimeInterval?
    let formats: [MediaFormatDescriptor]

    var audioOnlyFormats: [MediaFormatDescriptor] {
        formats.filter(\.isAudioOnly)
    }

    var videoFormats: [MediaFormatDescriptor] {
        formats.filter(\.isVideo)
    }
}

/// Selection criteria used by `MediaStreamParser` to filter and rank available formats deterministically.
struct StreamFormatFilter: Equatable, Sendable {
    let audioOnly: Bool
    let preferredAudioCodecs: [String]
    let maxBitrateBps: Int?

    init(
        audioOnly: Bool = false,
        preferredAudioCodecs: [String] = [],
        maxBitrateBps: Int? = nil
    ) {
        self.audioOnly = audioOnly
        self.preferredAudioCodecs = preferredAudioCodecs.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        self.maxBitrateBps = maxBitrateBps
    }
}

/// Typed, Sendable errors surfaced across validation, transport, and manifest parsing layers.
enum StreamInspectionError: Error, Equatable, Sendable, LocalizedError {
    case invalidURL(String)
    case unsupportedScheme(String?)
    case timeout
    case accessDenied
    case networkUnavailable
    case malformedResponse(String)
    case noValidFormats

    var errorDescription: String? {
        switch self {
        case .invalidURL(let reason):
            return "Invalid stream manifest URL: \(reason)."
        case .unsupportedScheme(let scheme):
            return "Unsupported URL scheme: \(scheme ?? "none"). Only HTTPS is allowed."
        case .timeout:
            return "The stream manifest request timed out."
        case .accessDenied:
            return "Access to the requested stream manifest was denied."
        case .networkUnavailable:
            return "Network is unavailable while fetching the stream manifest."
        case .malformedResponse(let reason):
            return "Malformed stream manifest payload: \(reason)."
        case .noValidFormats:
            return "The stream manifest contains no valid playable media formats."
        }
    }
}
