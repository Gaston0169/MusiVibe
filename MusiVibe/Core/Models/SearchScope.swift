import Foundation

/// Unified search filter scopes for the Music tab.
enum SearchScope: String, CaseIterable, Identifiable, Codable, Sendable {
    case all
    case tracks
    case artists
    case playlists

    var id: String { rawValue }

    /// Canonical localization key defined in `Localizable.xcstrings`.
    var localizedTitleKey: String {
        switch self {
        case .all:
            return "scope.all"
        case .tracks:
            return "scope.tracks"
        case .artists:
            return "scope.artists"
        case .playlists:
            return "scope.playlists"
        }
    }
}
