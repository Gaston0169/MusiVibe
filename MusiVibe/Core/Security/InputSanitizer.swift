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
        let rawScalars = Array(raw.unicodeScalars)
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(rawScalars.count)
        var lastWasSpace = true

        for index in rawScalars.indices {
            let scalar = rawScalars[index]
            // Map whitespace/newlines to ASCII space before stripping control characters so "\r\n" acts as a separator.
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !lastWasSpace {
                    scalars.append(asciiSpace)
                    lastWasSpace = true
                }
            } else if isAllowedScalar(scalar, at: index, in: rawScalars) {
                scalars.append(scalar)
                lastWasSpace = false
            }
        }

        let cleaned = String(scalars).trimmingCharacters(in: .whitespaces)
        return String(cleaned.prefix(maxLength)).trimmingCharacters(in: .whitespaces)
    }

    private static func isAllowedScalar(
        _ scalar: Unicode.Scalar,
        at index: Int,
        in rawScalars: [Unicode.Scalar]
    ) -> Bool {
        // Preserve ZWJ (U+200D) only when joining an emoji sequence; otherwise strip it with Cf control scalars.
        if scalar.value == 0x200D {
            return isJoiningEmojiZWJ(at: index, in: rawScalars)
        }
        return !isDisallowedScalar(scalar)
    }

    private static func isJoiningEmojiZWJ(at index: Int, in rawScalars: [Unicode.Scalar]) -> Bool {
        guard index > 0, index + 1 < rawScalars.count else {
            return false
        }
        let prev = rawScalars[index - 1]
        let next = rawScalars[index + 1]
        return (prev.properties.isEmoji || prev.value == 0xFE0F)
            && next.properties.isEmoji
            && next.value != 0x200D
    }

    private static func isDisallowedScalar(_ scalar: Unicode.Scalar) -> Bool {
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
