import Foundation

/// Pure, stateless parser and deterministic format ranker for generic JSON media manifests.
///
/// Educational note: This parser intentionally handles a clean, generic JSON descriptor schema
/// (for local fixtures and authorized demo feeds) rather than proprietary platform payloads.
/// Separating decoding from transport (`StreamManifestProviding`) keeps parsing 100% deterministic
/// and testable without any real network calls.
enum MediaStreamParser: Sendable {
    /// Decodes and validates a generic JSON manifest payload into a `StreamMetadata` snapshot.
    ///
    /// Parsing steps:
    /// 1. Guard against empty payloads and decode the raw JSON DTO.
    /// 2. Validate required top-level identifiers (`id`, `title`) and optional positive finite duration.
    /// 3. Validate each format entry individually (skipping malformed or unsafe entries instead of
    ///    failing the whole manifest when at least one valid format remains).
    /// 4. Deduplicate by format `id` and sort deterministically (audio-only first, highest bitrate first).
    static func parse(data: Data) throws(StreamInspectionError) -> StreamMetadata {
        guard !data.isEmpty else {
            throw .malformedResponse("empty payload")
        }

        let dto: RawManifestDTO
        do {
            dto = try JSONDecoder().decode(RawManifestDTO.self, from: data)
        } catch {
            throw .malformedResponse("invalid JSON structure")
        }

        guard let id = normalizedNonEmpty(dto.id) else {
            throw .malformedResponse("missing or blank 'id'")
        }
        guard let title = normalizedNonEmpty(dto.title) else {
            throw .malformedResponse("missing or blank 'title'")
        }

        let durationSeconds: TimeInterval?
        if let rawDuration = dto.durationSeconds {
            guard rawDuration.isFinite, rawDuration >= 0 else {
                throw .malformedResponse("invalid 'durationSeconds'")
            }
            durationSeconds = rawDuration > 0 ? rawDuration : nil
        } else {
            durationSeconds = nil
        }

        guard let rawFormats = dto.formats, !rawFormats.isEmpty else {
            throw .noValidFormats
        }

        var seenIDs: Set<String> = []
        var validFormats: [MediaFormatDescriptor] = []
        validFormats.reserveCapacity(rawFormats.count)

        for raw in rawFormats {
            guard let descriptor = validateFormat(raw),
                  seenIDs.insert(descriptor.id).inserted else {
                continue
            }
            validFormats.append(descriptor)
        }

        guard !validFormats.isEmpty else {
            throw .noValidFormats
        }

        let sortedFormats = sortFormats(validFormats, preferredAudioCodecs: [])

        return StreamMetadata(
            id: id,
            title: title,
            durationSeconds: durationSeconds,
            formats: sortedFormats
        )
    }

    /// Filters and ranks formats from `metadata` according to `filter`.
    ///
    /// Ranking order:
    /// 1. Position of `audioCodec` in `filter.preferredAudioCodecs` (earlier = higher priority).
    /// 2. Higher `bitrateBps` first (within `filter.maxBitrateBps` when specified).
    /// 3. Lexicographical `id` ascending as a deterministic tie-breaker.
    static func selectFormats(
        from metadata: StreamMetadata,
        matching filter: StreamFormatFilter = StreamFormatFilter()
    ) -> [MediaFormatDescriptor] {
        let filtered = metadata.formats.filter { format in
            if filter.audioOnly && !format.isAudioOnly {
                return false
            }
            if let maxBitrate = filter.maxBitrateBps, format.bitrateBps > maxBitrate {
                return false
            }
            return true
        }
        return sortFormats(filtered, preferredAudioCodecs: filter.preferredAudioCodecs)
    }

    /// Returns the single highest-ranked format matching `filter`, or `nil` if none qualify.
    static func bestFormat(
        from metadata: StreamMetadata,
        matching filter: StreamFormatFilter = StreamFormatFilter()
    ) -> MediaFormatDescriptor? {
        selectFormats(from: metadata, matching: filter).first
    }

    // MARK: - Private DTOs & Validation Helpers

    private struct RawManifestDTO: Decodable {
        let id: String?
        let title: String?
        let durationSeconds: Double?
        let formats: [RawFormatDTO]?
    }

    private struct RawFormatDTO: Decodable {
        let id: String?
        let container: String?
        let audioCodec: String?
        let videoCodec: String?
        let bitrateBps: Int?
        let sampleRateHz: Int?
        let url: String?
    }

    private static func validateFormat(_ raw: RawFormatDTO) -> MediaFormatDescriptor? {
        guard let id = normalizedNonEmpty(raw.id),
              let container = normalizedNonEmpty(raw.container)?.lowercased(),
              let bitrateBps = raw.bitrateBps, bitrateBps > 0,
              let rawURLString = normalizedNonEmpty(raw.url),
              let validatedURL = try? URLValidator.validate(rawURLString, policy: .directAudioPublicHTTPS),
              !validatedURL.isFileURL
        else {
            return nil
        }

        let audioCodec = normalizedNonEmpty(raw.audioCodec)?.lowercased()
        let videoCodec = normalizedNonEmpty(raw.videoCodec)?.lowercased()

        // A valid media representation must advertise at least an audio or video codec.
        guard audioCodec != nil || videoCodec != nil else {
            return nil
        }

        let sampleRateHz: Int?
        if let rawSampleRate = raw.sampleRateHz, rawSampleRate > 0 {
            sampleRateHz = rawSampleRate
        } else {
            sampleRateHz = nil
        }

        return MediaFormatDescriptor(
            id: id,
            container: container,
            audioCodec: audioCodec,
            videoCodec: videoCodec,
            bitrateBps: bitrateBps,
            sampleRateHz: sampleRateHz,
            url: validatedURL
        )
    }

    private static func sortFormats(
        _ formats: [MediaFormatDescriptor],
        preferredAudioCodecs: [String]
    ) -> [MediaFormatDescriptor] {
        var codecRanks: [String: Int] = [:]
        codecRanks.reserveCapacity(preferredAudioCodecs.count)
        for (index, codec) in preferredAudioCodecs.enumerated() where codecRanks[codec] == nil {
            codecRanks[codec] = index
        }

        return formats.sorted { lhs, rhs in
            let lhsRank = lhs.audioCodec.flatMap { codecRanks[$0] } ?? Int.max
            let rhsRank = rhs.audioCodec.flatMap { codecRanks[$0] } ?? Int.max
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            if lhs.bitrateBps != rhs.bitrateBps {
                return lhs.bitrateBps > rhs.bitrateBps
            }
            return lhs.id < rhs.id
        }
    }

    private static func normalizedNonEmpty(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
