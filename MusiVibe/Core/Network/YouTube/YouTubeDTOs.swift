import Foundation

/// Single-pass HTML/XML entity decoder that never double-decodes escaped sequences such as `"&amp;quot;"`.
enum HTMLEntityDecoder: Sendable {
    private static let maxEntityBodyLength = 16

    /// Decodes `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&apos;`, `&nbsp;`, decimal `&#NNN;`, and hex `&#xHHH;` / `&#XHHH;`.
    static func decode(_ raw: String) -> String {
        guard raw.contains("&") else {
            return raw
        }

        var result = String()
        result.reserveCapacity(raw.count)

        var index = raw.startIndex
        while index < raw.endIndex {
            guard let ampIndex = raw[index...].firstIndex(of: "&") else {
                result.append(contentsOf: raw[index...])
                break
            }

            result.append(contentsOf: raw[index..<ampIndex])

            if let (decoded, nextIndex) = decodeEntity(in: raw, startingAt: ampIndex) {
                result.append(decoded)
                index = nextIndex
            } else {
                result.append("&")
                index = raw.index(after: ampIndex)
            }
        }

        return result
    }

    private static func decodeEntity(
        in raw: String,
        startingAt ampIndex: String.Index
    ) -> (String, String.Index)? {
        let bodyStart = raw.index(after: ampIndex)
        var cursor = bodyStart
        var length = 0

        while cursor < raw.endIndex, length < maxEntityBodyLength {
            let ch = raw[cursor]
            if ch == ";" {
                let body = raw[bodyStart..<cursor]
                guard let decoded = resolveEntityBody(body) else {
                    return nil
                }
                return (decoded, raw.index(after: cursor))
            }
            if ch == "&" || ch.isWhitespace || ch.isNewline {
                return nil
            }
            cursor = raw.index(after: cursor)
            length += 1
        }

        return nil
    }

    private static func resolveEntityBody(_ body: Substring) -> String? {
        switch body {
        case "amp":
            return "&"
        case "lt":
            return "<"
        case "gt":
            return ">"
        case "quot":
            return "\""
        case "apos":
            return "'"
        case "nbsp":
            return " "
        default:
            guard body.hasPrefix("#") else {
                return nil
            }
            let numeric = body.dropFirst()
            let codePoint: UInt32?
            if numeric.hasPrefix("x") || numeric.hasPrefix("X") {
                codePoint = parseHexCodePoint(numeric.dropFirst())
            } else {
                codePoint = parseDecimalCodePoint(numeric)
            }
            guard let codePoint,
                  codePoint > 0,
                  let scalar = Unicode.Scalar(codePoint)
            else {
                return nil
            }
            return String(scalar)
        }
    }

    private static func parseDecimalCodePoint(_ digits: Substring) -> UInt32? {
        guard !digits.isEmpty,
              digits.unicodeScalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 })
        else {
            return nil
        }
        return UInt32(digits, radix: 10)
    }

    private static func parseHexCodePoint(_ digits: Substring) -> UInt32? {
        guard !digits.isEmpty,
              digits.unicodeScalars.allSatisfy({ scalar in
                  switch scalar.value {
                  case 0x30...0x39, 0x41...0x46, 0x61...0x66:
                      return true
                  default:
                      return false
                  }
              })
        else {
            return nil
        }
        return UInt32(digits, radix: 16)
    }
}

private enum YouTubeDTOMapper {
    static func trimmedNonEmpty(_ raw: String?) -> String? {
        guard let raw else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func decodedNonEmpty(_ raw: String?) -> String? {
        guard let raw else {
            return nil
        }
        let decoded = HTMLEntityDecoder.decode(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    static func parseNonNegativeInt(_ raw: String?) -> Int? {
        guard let cleaned = trimmedNonEmpty(raw),
              let value = Int(cleaned),
              value >= 0
        else {
            return nil
        }
        return value
    }
}

/// DTO representing a single YouTube thumbnail entry.
struct YouTubeThumbnailDTO: Codable, Equatable, Sendable {
    let url: String?

    init(url: String? = nil) {
        self.url = url
    }
}

/// DTO representing YouTube thumbnail resolutions in descending preference order.
struct YouTubeThumbnailSetDTO: Codable, Equatable, Sendable {
    let maxres: YouTubeThumbnailDTO?
    let standard: YouTubeThumbnailDTO?
    let high: YouTubeThumbnailDTO?
    let medium: YouTubeThumbnailDTO?
    let defaultThumbnail: YouTubeThumbnailDTO?

    enum CodingKeys: String, CodingKey {
        case maxres
        case standard
        case high
        case medium
        case defaultThumbnail = "default"
    }

    init(
        maxres: YouTubeThumbnailDTO? = nil,
        standard: YouTubeThumbnailDTO? = nil,
        high: YouTubeThumbnailDTO? = nil,
        medium: YouTubeThumbnailDTO? = nil,
        defaultThumbnail: YouTubeThumbnailDTO? = nil
    ) {
        self.maxres = maxres
        self.standard = standard
        self.high = high
        self.medium = medium
        self.defaultThumbnail = defaultThumbnail
    }

    /// Selects the highest-resolution thumbnail URL accepted by `URLValidator(..., policy: .mediaImage)`.
    var bestValidatedURL: URL? {
        let candidates = [maxres, standard, high, medium, defaultThumbnail]
        for candidate in candidates {
            if let rawURL = candidate?.url,
               let validated = try? URLValidator.validate(rawURL, policy: .mediaImage) {
                return validated
            }
        }
        return nil
    }
}

/// Response envelope for `videos.list`.
struct YouTubeVideoListResponse: Codable, Equatable, Sendable {
    let items: [YouTubeVideoDTO]?
    let nextPageToken: String?

    init(items: [YouTubeVideoDTO]? = nil, nextPageToken: String? = nil) {
        self.items = items
        self.nextPageToken = nextPageToken
    }
}

/// Video resource DTO from `videos.list`.
struct YouTubeVideoDTO: Codable, Equatable, Sendable {
    struct Snippet: Codable, Equatable, Sendable {
        let title: String?
        let channelTitle: String?
        let channelId: String?
        let thumbnails: YouTubeThumbnailSetDTO?

        init(
            title: String? = nil,
            channelTitle: String? = nil,
            channelId: String? = nil,
            thumbnails: YouTubeThumbnailSetDTO? = nil
        ) {
            self.title = title
            self.channelTitle = channelTitle
            self.channelId = channelId
            self.thumbnails = thumbnails
        }
    }

    struct ContentDetails: Codable, Equatable, Sendable {
        let duration: String?

        init(duration: String? = nil) {
            self.duration = duration
        }
    }

    struct Status: Codable, Equatable, Sendable {
        let embeddable: Bool?

        init(embeddable: Bool? = nil) {
            self.embeddable = embeddable
        }
    }

    struct Statistics: Codable, Equatable, Sendable {
        let viewCount: String?

        init(viewCount: String? = nil) {
            self.viewCount = viewCount
        }
    }

    let id: String
    let snippet: Snippet?
    let contentDetails: ContentDetails?
    let status: Status?
    let statistics: Statistics?

    init(
        id: String,
        snippet: Snippet? = nil,
        contentDetails: ContentDetails? = nil,
        status: Status? = nil,
        statistics: Statistics? = nil
    ) {
        self.id = id
        self.snippet = snippet
        self.contentDetails = contentDetails
        self.status = status
        self.statistics = statistics
    }

    /// Parses `statistics?.viewCount` as a non-negative integer when present and valid.
    var parsedViewCount: Int? {
        YouTubeDTOMapper.parseNonNegativeInt(statistics?.viewCount)
    }

    /// Converts the DTO into a domain `Track`, returning `nil` if `id` or decoded `title` is empty.
    func toTrack() -> Track? {
        guard let videoID = YouTubeDTOMapper.trimmedNonEmpty(id),
              let title = YouTubeDTOMapper.decodedNonEmpty(snippet?.title)
        else {
            return nil
        }

        let artistName = YouTubeDTOMapper.decodedNonEmpty(snippet?.channelTitle) ?? ""
        let artistChannelID = YouTubeDTOMapper.trimmedNonEmpty(snippet?.channelId)
        let artworkURL = snippet?.thumbnails?.bestValidatedURL
        let durationSeconds = contentDetails?.duration.flatMap { ISO8601DurationParser.parse($0) }
        let isEmbeddable = status?.embeddable ?? true

        return Track(
            id: videoID,
            title: title,
            artistName: artistName,
            artistChannelID: artistChannelID,
            artworkURL: artworkURL,
            durationSeconds: durationSeconds,
            isEmbeddable: isEmbeddable,
            source: .youTube(videoID: videoID)
        )
    }
}

/// Response envelope for `search.list`.
struct YouTubeSearchListResponse: Codable, Equatable, Sendable {
    let items: [YouTubeSearchItemDTO]?
    let nextPageToken: String?

    init(items: [YouTubeSearchItemDTO]? = nil, nextPageToken: String? = nil) {
        self.items = items
        self.nextPageToken = nextPageToken
    }
}

/// Polymorphic search result DTO from `search.list`.
struct YouTubeSearchItemDTO: Codable, Equatable, Sendable {
    struct ResourceID: Codable, Equatable, Sendable {
        let kind: String?
        let videoId: String?
        let channelId: String?
        let playlistId: String?

        init(
            kind: String? = nil,
            videoId: String? = nil,
            channelId: String? = nil,
            playlistId: String? = nil
        ) {
            self.kind = kind
            self.videoId = videoId
            self.channelId = channelId
            self.playlistId = playlistId
        }
    }

    struct Snippet: Codable, Equatable, Sendable {
        let title: String?
        let description: String?
        let channelId: String?
        let channelTitle: String?
        let thumbnails: YouTubeThumbnailSetDTO?

        init(
            title: String? = nil,
            description: String? = nil,
            channelId: String? = nil,
            channelTitle: String? = nil,
            thumbnails: YouTubeThumbnailSetDTO? = nil
        ) {
            self.title = title
            self.description = description
            self.channelId = channelId
            self.channelTitle = channelTitle
            self.thumbnails = thumbnails
        }
    }

    let id: ResourceID
    let snippet: Snippet?

    init(id: ResourceID, snippet: Snippet? = nil) {
        self.id = id
        self.snippet = snippet
    }

    /// Maps the search item to a `Track` when `id.videoId` and decoded `title` are non-empty.
    func toTrack() -> Track? {
        guard let videoID = YouTubeDTOMapper.trimmedNonEmpty(id.videoId),
              let title = YouTubeDTOMapper.decodedNonEmpty(snippet?.title)
        else {
            return nil
        }

        let artistName = YouTubeDTOMapper.decodedNonEmpty(snippet?.channelTitle) ?? ""
        let artistChannelID = YouTubeDTOMapper.trimmedNonEmpty(snippet?.channelId)
        let artworkURL = snippet?.thumbnails?.bestValidatedURL

        return Track(
            id: videoID,
            title: title,
            artistName: artistName,
            artistChannelID: artistChannelID,
            artworkURL: artworkURL,
            durationSeconds: nil,
            isEmbeddable: true,
            source: .youTube(videoID: videoID)
        )
    }

    /// Maps the search item to an `Artist` when `id.channelId` and decoded name are non-empty.
    func toArtist() -> Artist? {
        guard let channelID = YouTubeDTOMapper.trimmedNonEmpty(id.channelId),
              let name = YouTubeDTOMapper.decodedNonEmpty(snippet?.title)
                ?? YouTubeDTOMapper.decodedNonEmpty(snippet?.channelTitle)
        else {
            return nil
        }

        let description = YouTubeDTOMapper.decodedNonEmpty(snippet?.description) ?? ""
        let avatarURL = snippet?.thumbnails?.bestValidatedURL

        return Artist(
            id: channelID,
            name: name,
            description: description,
            avatarURL: avatarURL,
            bannerURL: nil,
            subscriberCount: nil,
            uploadsPlaylistID: nil
        )
    }

    /// Maps the search item to a `MusicPlaylist` when `id.playlistId` and decoded `title` are non-empty.
    func toMusicPlaylist() -> MusicPlaylist? {
        guard let playlistID = YouTubeDTOMapper.trimmedNonEmpty(id.playlistId),
              let title = YouTubeDTOMapper.decodedNonEmpty(snippet?.title)
        else {
            return nil
        }

        let subtitle = YouTubeDTOMapper.decodedNonEmpty(snippet?.channelTitle)
            ?? YouTubeDTOMapper.decodedNonEmpty(snippet?.description)
        let artworkURL = snippet?.thumbnails?.bestValidatedURL

        return MusicPlaylist(
            id: playlistID,
            title: title,
            subtitle: subtitle,
            artworkURL: artworkURL,
            trackCount: 0,
            origin: .youTube(playlistID: playlistID)
        )
    }
}

/// Response envelope for `channels.list`.
struct YouTubeChannelListResponse: Codable, Equatable, Sendable {
    let items: [YouTubeChannelDTO]?

    init(items: [YouTubeChannelDTO]? = nil) {
        self.items = items
    }
}

/// Channel resource DTO from `channels.list`.
struct YouTubeChannelDTO: Codable, Equatable, Sendable {
    struct Snippet: Codable, Equatable, Sendable {
        let title: String?
        let description: String?
        let thumbnails: YouTubeThumbnailSetDTO?

        init(
            title: String? = nil,
            description: String? = nil,
            thumbnails: YouTubeThumbnailSetDTO? = nil
        ) {
            self.title = title
            self.description = description
            self.thumbnails = thumbnails
        }
    }

    struct Statistics: Codable, Equatable, Sendable {
        let subscriberCount: String?

        init(subscriberCount: String? = nil) {
            self.subscriberCount = subscriberCount
        }
    }

    struct ContentDetails: Codable, Equatable, Sendable {
        struct RelatedPlaylists: Codable, Equatable, Sendable {
            let uploads: String?

            init(uploads: String? = nil) {
                self.uploads = uploads
            }
        }

        let relatedPlaylists: RelatedPlaylists?

        init(relatedPlaylists: RelatedPlaylists? = nil) {
            self.relatedPlaylists = relatedPlaylists
        }
    }

    struct BrandingSettings: Codable, Equatable, Sendable {
        struct Image: Codable, Equatable, Sendable {
            let bannerExternalUrl: String?

            init(bannerExternalUrl: String? = nil) {
                self.bannerExternalUrl = bannerExternalUrl
            }
        }

        let image: Image?

        init(image: Image? = nil) {
            self.image = image
        }
    }

    let id: String
    let snippet: Snippet?
    let statistics: Statistics?
    let contentDetails: ContentDetails?
    let brandingSettings: BrandingSettings?

    init(
        id: String,
        snippet: Snippet? = nil,
        statistics: Statistics? = nil,
        contentDetails: ContentDetails? = nil,
        brandingSettings: BrandingSettings? = nil
    ) {
        self.id = id
        self.snippet = snippet
        self.statistics = statistics
        self.contentDetails = contentDetails
        self.brandingSettings = brandingSettings
    }

    /// Maps the channel DTO to an `Artist`, validating both `avatarURL` and `bannerURL` against `.mediaImage`.
    func toArtist() -> Artist? {
        guard let channelID = YouTubeDTOMapper.trimmedNonEmpty(id),
              let name = YouTubeDTOMapper.decodedNonEmpty(snippet?.title)
        else {
            return nil
        }

        let description = YouTubeDTOMapper.decodedNonEmpty(snippet?.description) ?? ""
        let avatarURL = snippet?.thumbnails?.bestValidatedURL
        let bannerURL = brandingSettings?.image?.bannerExternalUrl.flatMap {
            try? URLValidator.validate($0, policy: .mediaImage)
        }
        let subscriberCount = YouTubeDTOMapper.parseNonNegativeInt(statistics?.subscriberCount)
        let uploadsPlaylistID = YouTubeDTOMapper.trimmedNonEmpty(contentDetails?.relatedPlaylists?.uploads)

        return Artist(
            id: channelID,
            name: name,
            description: description,
            avatarURL: avatarURL,
            bannerURL: bannerURL,
            subscriberCount: subscriberCount,
            uploadsPlaylistID: uploadsPlaylistID
        )
    }
}

/// Response envelope for `playlists.list`.
struct YouTubePlaylistListResponse: Codable, Equatable, Sendable {
    let items: [YouTubePlaylistDTO]?
    let nextPageToken: String?

    init(items: [YouTubePlaylistDTO]? = nil, nextPageToken: String? = nil) {
        self.items = items
        self.nextPageToken = nextPageToken
    }
}

/// Playlist resource DTO from `playlists.list`.
struct YouTubePlaylistDTO: Codable, Equatable, Sendable {
    struct Snippet: Codable, Equatable, Sendable {
        let title: String?
        let description: String?
        let channelId: String?
        let channelTitle: String?
        let thumbnails: YouTubeThumbnailSetDTO?

        init(
            title: String? = nil,
            description: String? = nil,
            channelId: String? = nil,
            channelTitle: String? = nil,
            thumbnails: YouTubeThumbnailSetDTO? = nil
        ) {
            self.title = title
            self.description = description
            self.channelId = channelId
            self.channelTitle = channelTitle
            self.thumbnails = thumbnails
        }
    }

    struct ContentDetails: Codable, Equatable, Sendable {
        let itemCount: Int?

        init(itemCount: Int? = nil) {
            self.itemCount = itemCount
        }
    }

    let id: String
    let snippet: Snippet?
    let contentDetails: ContentDetails?

    init(
        id: String,
        snippet: Snippet? = nil,
        contentDetails: ContentDetails? = nil
    ) {
        self.id = id
        self.snippet = snippet
        self.contentDetails = contentDetails
    }

    /// Maps the playlist DTO to a `MusicPlaylist`, returning `nil` if `id` or decoded `title` is empty.
    func toMusicPlaylist() -> MusicPlaylist? {
        guard let playlistID = YouTubeDTOMapper.trimmedNonEmpty(id),
              let title = YouTubeDTOMapper.decodedNonEmpty(snippet?.title)
        else {
            return nil
        }

        let subtitle = YouTubeDTOMapper.decodedNonEmpty(snippet?.channelTitle)
            ?? YouTubeDTOMapper.decodedNonEmpty(snippet?.description)
        let artworkURL = snippet?.thumbnails?.bestValidatedURL
        let trackCount = max(0, contentDetails?.itemCount ?? 0)

        return MusicPlaylist(
            id: playlistID,
            title: title,
            subtitle: subtitle,
            artworkURL: artworkURL,
            trackCount: trackCount,
            origin: .youTube(playlistID: playlistID)
        )
    }
}

/// Response envelope for `playlistItems.list`.
struct YouTubePlaylistItemListResponse: Codable, Equatable, Sendable {
    let items: [YouTubePlaylistItemDTO]?
    let nextPageToken: String?

    init(items: [YouTubePlaylistItemDTO]? = nil, nextPageToken: String? = nil) {
        self.items = items
        self.nextPageToken = nextPageToken
    }
}

/// Playlist item DTO from `playlistItems.list`.
struct YouTubePlaylistItemDTO: Codable, Equatable, Sendable {
    struct Snippet: Codable, Equatable, Sendable {
        struct ResourceID: Codable, Equatable, Sendable {
            let kind: String?
            let videoId: String?

            init(kind: String? = nil, videoId: String? = nil) {
                self.kind = kind
                self.videoId = videoId
            }
        }

        let title: String?
        let channelTitle: String?
        let channelId: String?
        let videoOwnerChannelTitle: String?
        let videoOwnerChannelId: String?
        let thumbnails: YouTubeThumbnailSetDTO?
        let resourceId: ResourceID?

        init(
            title: String? = nil,
            channelTitle: String? = nil,
            channelId: String? = nil,
            videoOwnerChannelTitle: String? = nil,
            videoOwnerChannelId: String? = nil,
            thumbnails: YouTubeThumbnailSetDTO? = nil,
            resourceId: ResourceID? = nil
        ) {
            self.title = title
            self.channelTitle = channelTitle
            self.channelId = channelId
            self.videoOwnerChannelTitle = videoOwnerChannelTitle
            self.videoOwnerChannelId = videoOwnerChannelId
            self.thumbnails = thumbnails
            self.resourceId = resourceId
        }
    }

    struct ContentDetails: Codable, Equatable, Sendable {
        let videoId: String?

        init(videoId: String? = nil) {
            self.videoId = videoId
        }
    }

    let snippet: Snippet?
    let contentDetails: ContentDetails?

    init(snippet: Snippet? = nil, contentDetails: ContentDetails? = nil) {
        self.snippet = snippet
        self.contentDetails = contentDetails
    }

    /// Resolves the non-empty video ID from `contentDetails?.videoId` or `snippet?.resourceId?.videoId`.
    var videoID: String? {
        YouTubeDTOMapper.trimmedNonEmpty(contentDetails?.videoId)
            ?? YouTubeDTOMapper.trimmedNonEmpty(snippet?.resourceId?.videoId)
    }

    /// Maps the playlist item to a `Track`, skipping items missing `videoID` or a non-empty title.
    func toTrack() -> Track? {
        guard let videoID,
              let title = YouTubeDTOMapper.decodedNonEmpty(snippet?.title)
        else {
            return nil
        }

        let artistName = YouTubeDTOMapper.decodedNonEmpty(snippet?.videoOwnerChannelTitle)
            ?? YouTubeDTOMapper.decodedNonEmpty(snippet?.channelTitle)
            ?? ""
        let artistChannelID = YouTubeDTOMapper.trimmedNonEmpty(snippet?.videoOwnerChannelId)
            ?? YouTubeDTOMapper.trimmedNonEmpty(snippet?.channelId)
        let artworkURL = snippet?.thumbnails?.bestValidatedURL

        return Track(
            id: videoID,
            title: title,
            artistName: artistName,
            artistChannelID: artistChannelID,
            artworkURL: artworkURL,
            durationSeconds: nil,
            isEmbeddable: true,
            source: .youTube(videoID: videoID)
        )
    }
}
