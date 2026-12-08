import Foundation

/// Curated musical mood category displayed on the Discover tab.
struct MoodCategory: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let titleKey: String
    let symbolName: String
    let searchQuery: String

    static let defaults: [MoodCategory] = [
        MoodCategory(
            id: "focus",
            titleKey: "mood.focus",
            symbolName: "brain.head.profile",
            searchQuery: "lofi focus instrumental music"
        ),
        MoodCategory(
            id: "chill",
            titleKey: "mood.chill",
            symbolName: "cloud.moon.fill",
            searchQuery: "chill ambient music"
        ),
        MoodCategory(
            id: "energy",
            titleKey: "mood.energy",
            symbolName: "bolt.fill",
            searchQuery: "workout energy hits music"
        ),
        MoodCategory(
            id: "electro",
            titleKey: "mood.electro",
            symbolName: "waveform",
            searchQuery: "electronic house music mix"
        ),
        MoodCategory(
            id: "hiphop",
            titleKey: "mood.hiphop",
            symbolName: "music.mic",
            searchQuery: "hip hop rap music"
        ),
        MoodCategory(
            id: "acoustic",
            titleKey: "mood.acoustic",
            symbolName: "guitars.fill",
            searchQuery: "acoustic guitar sessions music"
        )
    ]
}
