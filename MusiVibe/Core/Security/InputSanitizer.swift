import Foundation

/// Deterministic sanitizer for user-provided search queries, local filter text, and playlist titles.
enum InputSanitizer: Sendable {
    static let minSearchLength = 2
    static let maxSearchLength = 100
    static let maxPlaylistNameLength = 60

    private static let asciiSpace: Unicode.Scalar = " "

    /// Normalizes, strips unsafe scalars, collapses whitespace, and enforces length bounds for API search queries.
    static func sanitizeSearchQuery(_ raw: String) throws(SecurityError) -> String {
        let sanitized = sanitize(raw, maxLength: maxSearchLength)
        guard !sanitized.isEmpty else {
            throw .emptyInput
        }
        guard sanitized.count >= minSearchLength else {
            throw .inputTooShort(minimum: minSearchLength)
        }
        return sanitized
    }

    /// Normalizes and bounds a local filter string without throwing on empty input.
    static func sanitizeLocalFilter(_ raw: String) -> String {
        sanitize(raw, maxLength: maxSearchLength)
    }

    /// Normalizes and enforces non-empty length bounds for local playlist titles.
    static func sanitizePlaylistName(_ raw: String) throws(SecurityError) -> String {
        let sanitized = sanitize(raw, maxLength: maxPlaylistNameLength)
        guard !sanitized.isEmpty else {
            throw .emptyInput
        }
        return sanitized
    }

    private static func sanitize(_ raw: String, maxLength: Int) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(raw.unicodeScalars.count)
        var lastWasSpace = true

        for scalar in raw.unicodeScalars {
            // Map whitespace/newlines to ASCII space before stripping control characters so "\r\n" acts as a separator.
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !lastWasSpace {
                    scalars.append(asciiSpace)
                    lastWasSpace = true
                }
            } else if !isDisallowedScalar(scalar) {
                scalars.append(scalar)
                lastWasSpace = false
            }
        }

        let cleaned = String(scalars).trimmingCharacters(in: .whitespaces)
        return String(cleaned.prefix(maxLength)).trimmingCharacters(in: .whitespaces)
    }

    private static func isDisallowedScalar(_ scalar: Unicode.Scalar) -> Bool {
        // Preserve ZWJ (U+200D) before checking .controlCharacters because Foundation includes Unicode Cf format scalars.
        if scalar.value == 0x200D {
            return false
        }
        if CharacterSet.controlCharacters.contains(scalar) {
            return true
        }
        switch scalar.value {
        case 0x200B, 0x200C, 0x200E, 0x200F,
             0x202A...0x202E,
             0x2060...0x206F,
             0xFEFF:
            return true
        default:
            return false
        }
    }
}
