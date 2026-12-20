import Foundation

/// Decodes integer values returned as either JSON numbers or numeric strings across Invidious versions.
struct InvidiousFlexibleInt: Codable, Equatable, Sendable {
    let value: Int

    init(_ value: Int) {
        self.value = value
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let intValue = try? container.decode(Int.self) {
            self.value = intValue
            return
        }
        if let stringValue = try? container.decode(String.self) {
            let trimmed = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = Int(trimmed) {
                self.value = parsed
                return
            }
        }
        throw DecodingError.typeMismatch(
            Int.self,
            DecodingError.Context(
                codingPath: decoder.codingPath,
                debugDescription: "Expected Int or numeric String"
            )
        )
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

/// Normalizes Invidious thumbnail paths and validates resulting URLs strictly against `URLValidator(.mediaImage)`.
enum InvidiousThumbnailResolver: Sendable {
    private static let preferredQualities: [String] = [
        "sddefault",
        "high",
        "hqdefault",
        "medium",
        "mqdefault",
        "default"
    ]

    /// Rewrites Invidious `/vi/<videoID>/<file>` proxy URLs to YouTube's direct `i.ytimg.com` CDN
    /// and validates every returned URL against `.mediaImage`.
    static func resolve(_ rawURL: String?, fallbackVideoID: String? = nil) -> URL? {
        if let rawURL {
            let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if let direct = rewriteInvidiousProxyPath(trimmed),
                   let validated = try? URLValidator.validate(direct, policy: .mediaImage) {
                    return validated
                }

                let schemeNormalized = trimmed.hasPrefix("//") ? "https:\(trimmed)" : trimmed
                if let validated = try? URLValidator.validate(schemeNormalized, policy: .mediaImage) {
                    return validated
                }
            }
        }

        if let fallbackVideoID,
           let sanitizedID = YouTubeVideoIDValidator.sanitize(fallbackVideoID),
           let validated = try? URLValidator.validate(
               "https://i.ytimg.com/vi/\(sanitizedID)/hqdefault.jpg",
               policy: .mediaImage
           ) {
            return validated
        }

        return nil
    }

    /// Picks the highest-quality validated thumbnail URL from an Invidious thumbnail list.
    static func bestValidatedURL(
        from thumbnails: [InvidiousThumbnailDTO]?,
        fallbackVideoID: String? = nil
    ) -> URL? {
        guard let thumbnails, !thumbnails.isEmpty else {
            return resolve(nil, fallbackVideoID: fallbackVideoID)
        }

        for quality in preferredQualities {
            if let match = thumbnails.first(where: { $0.quality?.lowercased() == quality }),
               let resolved = resolve(match.url) {
                return resolved
            }
        }

        let sortedByWidth = thumbnails.sorted { ($0.width ?? 0) > ($1.width ?? 0) }
        for item in sortedByWidth {
            if let resolved = resolve(item.url) {
                return resolved
            }
        }

        return resolve(nil, fallbackVideoID: fallbackVideoID)
    }

    private static func rewriteInvidiousProxyPath(_ raw: String) -> String? {
        let pathOnly: String
        if raw.hasPrefix("/vi/") {
            pathOnly = raw
        } else if let components = URLComponents(string: raw),
                  components.path.hasPrefix("/vi/") {
            pathOnly = components.path
        } else {
            return nil
        }

        let cleanPath = pathOnly.split(separator: "?", maxSplits: 1).first.map(String.init) ?? pathOnly
        let segments = cleanPath.split(separator: "/", omittingEmptySubsequences: true)
        guard segments.count == 3,
              segments[0] == "vi",
              let videoID = YouTubeVideoIDValidator.sanitize(String(segments[1]))
        else {
            return nil
        }

        var fileName = String(segments[2])
        if fileName.lowercased().hasPrefix("maxres") {
            fileName = "hqdefault.jpg"
        }
        guard isSafeImageFilename(fileName) else {
            return nil
        }

        return "https://i.ytimg.com/vi/\(videoID)/\(fileName)"
    }

    private static func isSafeImageFilename(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 64, !name.contains("..") else {
            return false
        }
        return name.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0x30...0x39,
                 0x41...0x5A,
                 0x61...0x7A,
                 0x2E,
                 0x5F,
                 0x2D:
                return true
            default:
                return false
            }
        }
    }
}

private enum InvidiousTextMapper {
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

    static func validDuration(_ seconds: Int?) -> TimeInterval? {
        guard let seconds, seconds > 0 else {
            return nil
        }
        return TimeInterval(seconds)
    }
}

/// Thumbnail entry shared by Invidious video, channel, and playlist responses.
struct InvidiousThumbnailDTO: Codable, Equatable, Sendable {
    let quality: String?
    let url: String?
    let width: Int?
    let height: Int?

    init(
        quality: String? = nil,
        url: String? = nil,
        width: Int? = nil,
        height: Int? = nil
    ) {
        self.quality = quality
        self.url = url
        self.width = width
        self.height = height
    }
}

/// Embedded preview video returned inside Invidious playlist search results.
struct InvidiousPlaylistPreviewVideoDTO: Codable, Equatable, Sendable {
    let title: String?
    let videoId: String?
    let lengthSeconds: Int?
    let videoThumbnails: [InvidiousThumbnailDTO]?
}

/// Polymorphic search result returned by `/api/v1/search`.
struct InvidiousSearchItemDTO: Codable, Equatable, Sendable {
    let type: String?
    let title: String?
    let videoId: String?
    let author: String?
    let authorId: String?
    let videoThumbnails: [InvidiousThumbnailDTO]?
    let description: String?
    let lengthSeconds: Int?
    let liveNow: Bool?
    let playlistId: String?
    let playlistThumbnail: String?
    let videoCount: Int?
    let videos: [InvidiousPlaylistPreviewVideoDTO]?
    let authorThumbnails: [InvidiousThumbnailDTO]?
    let subCount: Int?

    /// Converts a `"video"` search item into a domain `Track`.
    func toTrack() -> Track? {
        let normalizedType = type?.lowercased()
        guard normalizedType == nil || normalizedType == "video" else {
            return nil
        }
        guard let rawVideoID = videoId,
              let videoID = YouTubeVideoIDValidator.sanitize(rawVideoID),
              let decodedTitle = InvidiousTextMapper.decodedNonEmpty(title)
        else {
            return nil
        }

        let artistName = InvidiousTextMapper.decodedNonEmpty(author) ?? ""
        let artistChannelID = InvidiousTextMapper.trimmedNonEmpty(authorId)
        let artworkURL = InvidiousThumbnailResolver.bestValidatedURL(
            from: videoThumbnails,
            fallbackVideoID: videoID
        )

        return Track(
            id: videoID,
            title: decodedTitle,
            artistName: artistName,
            artistChannelID: artistChannelID,
            artworkURL: artworkURL,
            durationSeconds: InvidiousTextMapper.validDuration(lengthSeconds),
            isEmbeddable: true,
            source: .youTube(videoID: videoID)
        )
    }

    /// Converts a `"channel"` search item into a domain `Artist`.
    func toArtist() -> Artist? {
        guard type?.lowercased() == "channel",
              let channelID = InvidiousTextMapper.trimmedNonEmpty(authorId),
              let name = InvidiousTextMapper.decodedNonEmpty(author)
                ?? InvidiousTextMapper.decodedNonEmpty(title)
        else {
            return nil
        }

        let cleanedDescription = InvidiousTextMapper.decodedNonEmpty(description) ?? ""
        let avatarURL = InvidiousThumbnailResolver.bestValidatedURL(from: authorThumbnails)
        let subscribers = subCount.flatMap { $0 >= 0 ? $0 : nil }

        return Artist(
            id: channelID,
            name: name,
            description: cleanedDescription,
            avatarURL: avatarURL,
            bannerURL: nil,
            subscriberCount: subscribers,
            uploadsPlaylistID: nil
        )
    }

    /// Converts a `"playlist"` search item into a domain `MusicPlaylist`.
    func toMusicPlaylist() -> MusicPlaylist? {
        guard type?.lowercased() == "playlist",
              let id = InvidiousTextMapper.trimmedNonEmpty(playlistId),
              let decodedTitle = InvidiousTextMapper.decodedNonEmpty(title)
        else {
            return nil
        }

        let subtitle = InvidiousTextMapper.decodedNonEmpty(author)
            ?? InvidiousTextMapper.decodedNonEmpty(description)
        let previewVideoID = videos?.first?.videoId
        let artworkURL = InvidiousThumbnailResolver.resolve(playlistThumbnail)
            ?? InvidiousThumbnailResolver.bestValidatedURL(
                from: videos?.first?.videoThumbnails,
                fallbackVideoID: previewVideoID
            )

        return MusicPlaylist(
            id: id,
            title: decodedTitle,
            subtitle: subtitle,
            artworkURL: artworkURL,
            trackCount: max(0, videoCount ?? videos?.count ?? 0),
            origin: .youTube(playlistID: id)
        )
    }
}

/// Trending video entry returned by `/api/v1/trending`.
struct InvidiousTrendingVideoDTO: Codable, Equatable, Sendable {
    let title: String?
    let videoId: String?
    let author: String?
    let authorId: String?
    let videoThumbnails: [InvidiousThumbnailDTO]?
    let lengthSeconds: Int?
    let liveNow: Bool?

    func toTrack() -> Track? {
        guard let rawVideoID = videoId,
              let videoID = YouTubeVideoIDValidator.sanitize(rawVideoID),
              let decodedTitle = InvidiousTextMapper.decodedNonEmpty(title)
        else {
            return nil
        }

        return Track(
            id: videoID,
            title: decodedTitle,
            artistName: InvidiousTextMapper.decodedNonEmpty(author) ?? "",
            artistChannelID: InvidiousTextMapper.trimmedNonEmpty(authorId),
            artworkURL: InvidiousThumbnailResolver.bestValidatedURL(
                from: videoThumbnails,
                fallbackVideoID: videoID
            ),
            durationSeconds: InvidiousTextMapper.validDuration(lengthSeconds),
            isEmbeddable: true,
            source: .youTube(videoID: videoID)
        )
    }
}

/// Video item embedded in `/api/v1/channels/<id>` (`latestVideos`).
struct InvidiousChannelVideoDTO: Codable, Equatable, Sendable {
    let title: String?
    let videoId: String?
    let author: String?
    let authorId: String?
    let videoThumbnails: [InvidiousThumbnailDTO]?
    let viewCount: Int?
    let lengthSeconds: Int?

    func toTrack(fallbackAuthor: String?, fallbackAuthorID: String?) -> Track? {
        guard let rawVideoID = videoId,
              let videoID = YouTubeVideoIDValidator.sanitize(rawVideoID),
              let decodedTitle = InvidiousTextMapper.decodedNonEmpty(title)
        else {
            return nil
        }

        let resolvedAuthor = InvidiousTextMapper.decodedNonEmpty(author)
            ?? InvidiousTextMapper.decodedNonEmpty(fallbackAuthor)
            ?? ""
        let resolvedAuthorID = InvidiousTextMapper.trimmedNonEmpty(authorId)
            ?? InvidiousTextMapper.trimmedNonEmpty(fallbackAuthorID)

        return Track(
            id: videoID,
            title: decodedTitle,
            artistName: resolvedAuthor,
            artistChannelID: resolvedAuthorID,
            artworkURL: InvidiousThumbnailResolver.bestValidatedURL(
                from: videoThumbnails,
                fallbackVideoID: videoID
            ),
            durationSeconds: InvidiousTextMapper.validDuration(lengthSeconds),
            isEmbeddable: true,
            source: .youTube(videoID: videoID)
        )
    }
}

/// Channel response returned by `/api/v1/channels/<id>`.
struct InvidiousChannelDTO: Codable, Equatable, Sendable {
    let author: String?
    let authorId: String?
    let description: String?
    let authorThumbnails: [InvidiousThumbnailDTO]?
    let authorBanners: [InvidiousThumbnailDTO]?
    let subCount: Int?
    let latestVideos: [InvidiousChannelVideoDTO]?

    func toArtist(fallbackChannelID: String) -> Artist? {
        guard let channelID = InvidiousTextMapper.trimmedNonEmpty(authorId)
                ?? InvidiousTextMapper.trimmedNonEmpty(fallbackChannelID),
              let name = InvidiousTextMapper.decodedNonEmpty(author)
        else {
            return nil
        }

        let subscribers = subCount.flatMap { $0 >= 0 ? $0 : nil }
        return Artist(
            id: channelID,
            name: name,
            description: InvidiousTextMapper.decodedNonEmpty(description) ?? "",
            avatarURL: InvidiousThumbnailResolver.bestValidatedURL(from: authorThumbnails),
            bannerURL: InvidiousThumbnailResolver.bestValidatedURL(from: authorBanners),
            subscriberCount: subscribers,
            uploadsPlaylistID: nil
        )
    }

    /// Returns deduplicated channel uploads ranked by `viewCount` descending (stable on ties).
    func rankedTopTracks() -> [Track] {
        var seen = Set<String>()
        var entries: [(index: Int, track: Track, viewCount: Int)] = []

        for (index, item) in (latestVideos ?? []).enumerated() {
            guard let track = item.toTrack(fallbackAuthor: author, fallbackAuthorID: authorId),
                  seen.insert(track.id).inserted
            else {
                continue
            }
            entries.append((index: index, track: track, viewCount: item.viewCount ?? -1))
        }

        entries.sort { lhs, rhs in
            if lhs.viewCount != rhs.viewCount {
                return lhs.viewCount > rhs.viewCount
            }
            return lhs.index < rhs.index
        }
        return entries.map(\.track)
    }
}

/// Playlist entry returned by `/api/v1/channels/<id>/playlists`.
struct InvidiousChannelPlaylistDTO: Codable, Equatable, Sendable {
    let title: String?
    let playlistId: String?
    let playlistThumbnail: String?
    let author: String?
    let videoCount: Int?
    let videos: [InvidiousPlaylistPreviewVideoDTO]?

    func toMusicPlaylist() -> MusicPlaylist? {
        guard let id = InvidiousTextMapper.trimmedNonEmpty(playlistId),
              let decodedTitle = InvidiousTextMapper.decodedNonEmpty(title)
        else {
            return nil
        }

        let artworkURL = InvidiousThumbnailResolver.resolve(playlistThumbnail)
            ?? InvidiousThumbnailResolver.bestValidatedURL(
                from: videos?.first?.videoThumbnails,
                fallbackVideoID: videos?.first?.videoId
            )

        return MusicPlaylist(
            id: id,
            title: decodedTitle,
            subtitle: InvidiousTextMapper.decodedNonEmpty(author),
            artworkURL: artworkURL,
            trackCount: max(0, videoCount ?? videos?.count ?? 0),
            origin: .youTube(playlistID: id)
        )
    }
}

/// Envelope returned by `/api/v1/channels/<id>/playlists`.
struct InvidiousChannelPlaylistsResponseDTO: Codable, Equatable, Sendable {
    let playlists: [InvidiousChannelPlaylistDTO]?
}

/// Track item returned inside `/api/v1/playlists/<id>`.
struct InvidiousPlaylistVideoDTO: Codable, Equatable, Sendable {
    let title: String?
    let videoId: String?
    let author: String?
    let authorId: String?
    let videoThumbnails: [InvidiousThumbnailDTO]?
    let lengthSeconds: Int?

    func toTrack() -> Track? {
        guard let rawVideoID = videoId,
              let videoID = YouTubeVideoIDValidator.sanitize(rawVideoID),
              let decodedTitle = InvidiousTextMapper.decodedNonEmpty(title)
        else {
            return nil
        }

        return Track(
            id: videoID,
            title: decodedTitle,
            artistName: InvidiousTextMapper.decodedNonEmpty(author) ?? "",
            artistChannelID: InvidiousTextMapper.trimmedNonEmpty(authorId),
            artworkURL: InvidiousThumbnailResolver.bestValidatedURL(
                from: videoThumbnails,
                fallbackVideoID: videoID
            ),
            durationSeconds: InvidiousTextMapper.validDuration(lengthSeconds),
            isEmbeddable: true,
            source: .youTube(videoID: videoID)
        )
    }
}

/// Playlist detail response returned by `/api/v1/playlists/<id>`.
struct InvidiousPlaylistDTO: Codable, Equatable, Sendable {
    let playlistId: String?
    let title: String?
    let author: String?
    let videos: [InvidiousPlaylistVideoDTO]?

    func toTracks() -> [Track] {
        var seen = Set<String>()
        var tracks: [Track] = []
        for item in videos ?? [] {
            guard let track = item.toTrack(), seen.insert(track.id).inserted else {
                continue
            }
            tracks.append(track)
        }
        return tracks
    }
}

/// Adaptive audio/video stream descriptor returned in `/api/v1/videos/<id>`.
struct InvidiousAdaptiveFormatDTO: Codable, Equatable, Sendable {
    let url: String?
    let type: String?
    let container: String?
    let encoding: String?
    let bitrate: InvidiousFlexibleInt?
    let itag: InvidiousFlexibleInt?
    let audioQuality: String?
    let audioChannels: InvidiousFlexibleInt?
    let audioSampleRate: InvidiousFlexibleInt?
}

/// Progressive muxed stream descriptor returned in `/api/v1/videos/<id>`.
struct InvidiousFormatStreamDTO: Codable, Equatable, Sendable {
    let url: String?
    let type: String?
    let container: String?
    let encoding: String?
    let qualityLabel: String?
    let bitrate: InvidiousFlexibleInt?
    let itag: InvidiousFlexibleInt?
}

/// Video watch response returned by `/api/v1/videos/<id>`.
struct InvidiousWatchDTO: Codable, Equatable, Sendable {
    let videoId: String?
    let title: String?
    let author: String?
    let authorId: String?
    let lengthSeconds: Int?
    let liveNow: Bool?
    let videoThumbnails: [InvidiousThumbnailDTO]?
    let adaptiveFormats: [InvidiousAdaptiveFormatDTO]?
    let formatStreams: [InvidiousFormatStreamDTO]?

    /// Selects the highest-priority `AVPlayer`-compatible direct HTTPS audio stream URL.
    ///
    /// Strictly prefers `audio/mp4` (M4A/AAC) adaptive audio streams, rejects `audio/webm` / Opus
    /// (unsupported natively by `AVPlayer`), and falls back to muxed `video/mp4` streams when needed.
    func bestAVPlayerAudioURL(instanceBaseURL: URL) -> URL? {
        guard liveNow != true else {
            return nil
        }

        let audioCandidates: [(score: Int, bitrate: Int, url: URL)] = (adaptiveFormats ?? []).compactMap { format in
            guard Self.isAVPlayerCompatibleAudioFormat(format),
                  let resolvedURL = Self.resolveValidatedStreamURL(format.url, instanceBaseURL: instanceBaseURL)
            else {
                return nil
            }

            let bitrate = max(0, format.bitrate?.value ?? 0)
            let itag = format.itag?.value
            let lowerType = format.type?.lowercased() ?? ""
            let lowerEncoding = format.encoding?.lowercased() ?? ""

            var score = 0
            if lowerType.contains("mp4a") || lowerEncoding.contains("aac") {
                score += 1_000
            }
            if itag == 140 {
                score += 500
            } else if itag == 141 {
                score += 450
            } else if itag == 139 {
                score += 200
            }
            return (score: score, bitrate: bitrate, url: resolvedURL)
        }

        if let bestAudio = audioCandidates.max(by: { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score < rhs.score
            }
            return lhs.bitrate < rhs.bitrate
        }) {
            return bestAudio.url
        }

        // Fallback to progressive muxed MP4 (`video/mp4` with AAC audio) playable natively by AVPlayer.
        let muxedCandidates: [(score: Int, bitrate: Int, url: URL)] = (formatStreams ?? []).compactMap { stream in
            guard Self.isAVPlayerCompatibleMuxedMP4(stream),
                  let resolvedURL = Self.resolveValidatedStreamURL(stream.url, instanceBaseURL: instanceBaseURL)
            else {
                return nil
            }
            let bitrate = max(0, stream.bitrate?.value ?? 0)
            let score = (stream.itag?.value == 18) ? 500 : 100
            return (score: score, bitrate: bitrate, url: resolvedURL)
        }

        return muxedCandidates.max(by: { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score < rhs.score
            }
            return lhs.bitrate < rhs.bitrate
        })?.url
    }

    private static func isAVPlayerCompatibleAudioFormat(_ format: InvidiousAdaptiveFormatDTO) -> Bool {
        let rawType = format.type?.lowercased() ?? ""
        let baseMime = rawType.split(separator: ";", maxSplits: 1).first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        let container = format.container?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let encoding = format.encoding?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // Explicitly reject WebM / Opus / Vorbis streams that iOS AVPlayer cannot decode natively.
        let combined = "\(rawType) \(container) \(encoding)"
        if combined.contains("webm")
            || combined.contains("opus")
            || combined.contains("vorbis")
            || combined.contains("vp9")
            || combined.contains("av01") {
            return false
        }

        if baseMime == "audio/mp4" || baseMime == "audio/m4a" || baseMime == "audio/aac" {
            return true
        }
        if baseMime.isEmpty && (container == "m4a" || container == "mp4") && encoding.contains("aac") {
            return true
        }
        return false
    }

    private static func isAVPlayerCompatibleMuxedMP4(_ stream: InvidiousFormatStreamDTO) -> Bool {
        let rawType = stream.type?.lowercased() ?? ""
        let baseMime = rawType.split(separator: ";", maxSplits: 1).first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        let container = stream.container?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if rawType.contains("webm") || rawType.contains("opus") || container == "webm" {
            return false
        }
        return baseMime == "video/mp4" || (baseMime.isEmpty && container == "mp4")
    }

    private static func resolveValidatedStreamURL(_ rawURL: String?, instanceBaseURL: URL) -> URL? {
        guard let rawURL else {
            return nil
        }
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        let candidateURL: URL?
        if trimmed.hasPrefix("//") {
            candidateURL = URL(string: "https:\(trimmed)")
        } else if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            candidateURL = URL(string: trimmed)
        } else {
            candidateURL = URL(string: trimmed, relativeTo: instanceBaseURL)?.absoluteURL
        }

        guard let candidateURL else {
            return nil
        }
        return try? URLValidator.validate(candidateURL, policy: .directAudioPublicHTTPS)
    }
}

/// Validated public Invidious instance descriptor.
struct InvidiousInstance: Equatable, Hashable, Codable, Sendable {
    let name: String
    let baseURL: URL
    let region: String?
}

/// Pure decoder for `https://api.invidious.io/instances.json` tuple entries (`[hostname, {type, uri, api, region}]`).
enum InvidiousInstanceDirectoryParser: Sendable {
    private struct Metadata: Decodable, Sendable {
        let type: String?
        let uri: String?
        let api: Bool?
        let region: String?
    }

    private struct TupleRow: Decodable, Sendable {
        let name: String?
        let metadata: Metadata?

        init(from decoder: any Decoder) throws {
            var container = try decoder.unkeyedContainer()
            let decodedName = try? container.decode(String.self)
            let decodedMeta = try? container.decode(Metadata.self)
            self.name = decodedName
            self.metadata = decodedMeta
        }
    }

    /// Parses HTTPS + API-enabled Invidious instances and validates every URI against `.publicHTTPSAPI`.
    static func parse(_ data: Data) -> [InvidiousInstance] {
        guard let rows = try? JSONDecoder().decode([TupleRow].self, from: data) else {
            return []
        }

        var seenHosts = Set<String>()
        var instances: [InvidiousInstance] = []

        for row in rows {
            guard let metadata = row.metadata,
                  metadata.api == true,
                  metadata.type?.lowercased() == "https",
                  let rawURI = metadata.uri,
                  let baseURL = try? InvidiousEndpoint.normalizedBaseURL(rawURI),
                  let host = baseURL.host(percentEncoded: false)?.lowercased(),
                  seenHosts.insert(host).inserted
            else {
                continue
            }

            let resolvedName = row.name?.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = (resolvedName?.isEmpty == false) ? (resolvedName ?? host) : host
            let region = metadata.region?.trimmingCharacters(in: .whitespacesAndNewlines)
            instances.append(
                InvidiousInstance(
                    name: finalName,
                    baseURL: baseURL,
                    region: (region?.isEmpty == false) ? region : nil
                )
            )
        }

        return instances
    }
}
