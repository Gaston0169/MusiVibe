import Foundation

/// Immutable domain model representing a music artist or YouTube channel.
struct Artist: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let name: String
    let description: String
    let avatarURL: URL?
    let bannerURL: URL?
    let subscriberCount: Int?
    let uploadsPlaylistID: String?

    init(
        id: String,
        name: String,
        description: String = "",
        avatarURL: URL? = nil,
        bannerURL: URL? = nil,
        subscriberCount: Int? = nil,
        uploadsPlaylistID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.avatarURL = avatarURL
        self.bannerURL = bannerURL
        self.subscriberCount = subscriberCount
        self.uploadsPlaylistID = uploadsPlaylistID
    }
}
