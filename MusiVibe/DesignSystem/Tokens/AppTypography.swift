import SwiftUI

/// Dynamic Type SF Pro typography tokens aligned with Apple HIG minimum weights.
enum AppTypography: Sendable {
    static let screenTitle: Font = .largeTitle.bold()
    static let sectionTitle: Font = .title2.bold()
    static let playerTitle: Font = .title3.weight(.semibold)
    static let rowTitle: Font = .headline
    static let rowBody: Font = .body
    static let rowSubtitle: Font = .subheadline
    static let metadataMonospaced: Font = .caption.weight(.medium).monospacedDigit()
}
