import Foundation

/// Response envelope returned by Audius Public API v1 track list endpoints.
struct AudiusTrackListResponse: Decodable, Equatable, Sendable {
    let data: [AudiusTrackDTO]?

    init(data: [AudiusTrackDTO]? = nil) {
        self.data = data
    }
}

/// Artwork resolution map returned by Audius track resources.
struct AudiusArtworkDTO: Decodable, Equatable, Sendable {
    let size150: String?
    let size480: String?
    let size1000: String?

    enum CodingKeys: String, CodingKey {
        case size150 = "150x150"
        case size480 = "480x480"
        case size1000 = "1000x1000"
    }

    init(
        size150: String? = nil,
        size480: String? = nil,
        size1000: String? = nil
    ) {
        self.size150 = size150
        self.size480 = size480
        self.size1000 = size1000
    }

    /// Selects the first valid artwork URL in preferred order (`480x480`, `1000x1000`, `150x150`).
    var preferredURL: URL? {
        let candidates = [size480, size1000, size150]
        for candidate in candidates {
            if let rawURL = candidate,
               let validated = try? URLValidator.validate(rawURL, policy: .mediaImage) {
                return validated
            }
        }
        return nil
    }
}

/// Artist/user metadata embedded in an Audius track DTO.
struct AudiusUserDTO: Decodable, Equatable, Sendable {
    let id: String?
    let name: String?
    let handle: String?

    init(
        id: String? = nil,
        name: String? = nil,
        handle: String? = nil
    ) {
        self.id = id
        self.name = name
        self.handle = handle
    }
}

/// Track resource DTO returned by Audius Public API v1.
struct AudiusTrackDTO: Decodable, Equatable, Sendable {
    let id: String?
    let title: String?
    let duration: Double?
    let genre: String?
    let mood: String?
    let isStreamable: Bool?
    let artwork: AudiusArtworkDTO?
    let user: AudiusUserDTO?

    enum CodingKeys: String, CodingKey {
        case id
        case title
        case duration
        case genre
        case mood
        case isStreamable = "is_streamable"
        case artwork
        case user
    }

    init(
        id: String? = nil,
        title: String? = nil,
        duration: Double? = nil,
        genre: String? = nil,
        mood: String? = nil,
        isStreamable: Bool? = nil,
        artwork: AudiusArtworkDTO? = nil,
        user: AudiusUserDTO? = nil
    ) {
        self.id = id
        self.title = title
        self.duration = duration
        self.genre = genre
        self.mood = mood
        self.isStreamable = isStreamable
        self.artwork = artwork
        self.user = user
    }
}

extension AudiusTrackDTO {
    /// Maps an Audius track DTO into a playable `.directAudio` domain `Track`, returning `nil` if unstreamable or invalid.
    func toTrack() -> Track? {
        guard isStreamable != false else {
            return nil
        }

        guard let rawID = id,
              let sanitizedID = AudiusEndpoint.sanitizeTrackID(rawID),
              let trimmedTitle = Self.trimmedNonEmpty(title),
              let streamURL = AudiusEndpoint.streamURL(trackID: sanitizedID)
        else {
            return nil
        }

        let artistName = Self.trimmedNonEmpty(user?.name)
            ?? Self.trimmedNonEmpty(user?.handle)
            ?? "Audius"

        let validDuration: TimeInterval? = duration.flatMap { value in
            value.isFinite && value > 0 ? value : nil
        }

        return Track(
            id: "audius:\(sanitizedID)",
            title: trimmedTitle,
            artistName: artistName,
            artistChannelID: nil,
            artworkURL: artwork?.preferredURL,
            durationSeconds: validDuration,
            isEmbeddable: true,
            source: .directAudio(url: streamURL)
        )
    }

    private static func trimmedNonEmpty(_ raw: String?) -> String? {
        guard let raw else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
