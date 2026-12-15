import SwiftUI

/// Top-level navigation destinations for the 4-tab floating iOS 26 tab bar.
enum AppTab: String, Hashable, CaseIterable, Identifiable, Sendable {
    case home
    case discover
    case music
    case library

    var id: String { rawValue }

    /// Canonical localization key defined in `Localizable.xcstrings`.
    var titleKey: String {
        switch self {
        case .home: "tab.home"
        case .discover: "tab.discover"
        case .music: "tab.music"
        case .library: "tab.library"
        }
    }

    var localizedTitleKey: LocalizedStringKey {
        LocalizedStringKey(titleKey)
    }

    /// Filled SF Symbol aligned with Apple HIG 2026 tab-bar guidelines.
    var symbolName: String {
        switch self {
        case .home: "house.fill"
        case .discover: "sparkles"
        case .music: "music.note.list"
        case .library: "square.stack.fill"
        }
    }
}
