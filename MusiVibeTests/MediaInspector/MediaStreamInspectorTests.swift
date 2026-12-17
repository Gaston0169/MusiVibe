import Foundation
import Testing
@testable import MusiVibe

@Suite("MediaStreamInspectorTests")
struct MediaStreamInspectorTests {
    private static let nominalManifestJSON = """
    {
      "id": "demo-track-01",
      "title": "  Horizon Nocturne  ",
      "durationSeconds": 245.5,
      "formats": [
        {
          "id": "audio-aac-128",
          "container": "M4A",
          "audioCodec": "AAC",
          "videoCodec": null,
          "bitrateBps": 128000,
          "sampleRateHz": 44100,
          "url": "https://cdn.example.org/demo-track-01/audio-128.m4a"
        },
        {
          "id": "audio-opus-160",
          "container": "webm",
          "audioCodec": "opus",
          "videoCodec": null,
          "bitrateBps": 160000,
          "sampleRateHz": 48000,
          "url": "https://cdn.example.org/demo-track-01/audio-160.webm"
        },
        {
          "id": "audio-aac-256",
          "container": "m4a",
          "audioCodec": "aac",
          "videoCodec": null,
          "bitrateBps": 256000,
          "sampleRateHz": 48000,
          "url": "https://cdn.example.org/demo-track-01/audio-256.m4a"
        },
        {
          "id": "video-avc-1500",
          "container": "mp4",
          "audioCodec": "aac",
          "videoCodec": "avc1",
          "bitrateBps": 1500000,
          "sampleRateHz": 44100,
          "url": "https://cdn.example.org/demo-track-01/video-720p.mp4"
        }
      ]
    }
    """

    @Test func parseNominalManifestNormalizesAndSortsDeterministically() throws {
        let data = Data(Self.nominalManifestJSON.utf8)
        let metadata = try MediaStreamParser.parse(data: data)

        #expect(metadata.id == "demo-track-01")
        #expect(metadata.title == "Horizon Nocturne")
        #expect(metadata.durationSeconds == 245.5)
        #expect(metadata.formats.count == 4)
        #expect(metadata.audioOnlyFormats.count == 3)
        #expect(metadata.videoFormats.count == 1)

        // Default order is descending bitrate when no codec preference is supplied.
        #expect(
            metadata.formats.map(\.id) == [
                "video-avc-1500",
                "audio-aac-256",
                "audio-opus-160",
                "audio-aac-128"
            ]
        )
        #expect(metadata.audioOnlyFormats.first?.bitrateKbps == 256)
        #expect(metadata.formats.last?.container == "m4a")
        #expect(metadata.formats.last?.audioCodec == "aac")
    }

    @Test func selectFormatsFiltersByAudioOnlyMaxBitrateAndPreferredCodecs() throws {
        let metadata = try MediaStreamParser.parse(data: Data(Self.nominalManifestJSON.utf8))

        // Duplicate preferred codec names ("AAC", "aac") must not crash and preserve earliest rank.
        let aacCappedFilter = StreamFormatFilter(
            audioOnly: true,
            preferredAudioCodecs: ["AAC", "aac", "opus"],
            maxBitrateBps: 200_000
        )
        let ranked = MediaStreamParser.selectFormats(from: metadata, matching: aacCappedFilter)
        #expect(ranked.map(\.id) == ["audio-aac-128", "audio-opus-160"])
        #expect(MediaStreamParser.bestFormat(from: metadata, matching: aacCappedFilter)?.id == "audio-aac-128")

        let opusBest = MediaStreamParser.bestFormat(
            from: metadata,
            matching: StreamFormatFilter(audioOnly: true, preferredAudioCodecs: ["opus"])
        )
        #expect(opusBest?.id == "audio-opus-160")

        let tooLowCap = MediaStreamParser.bestFormat(
            from: metadata,
            matching: StreamFormatFilter(maxBitrateBps: 32_000)
        )
        #expect(tooLowCap == nil)
    }

    @Test func parseSkipsMalformedOrUnsafeFormatsAndDeduplicatesIDs() throws {
        let partialJSON = """
        {
          "id": "partial-01",
          "title": "Partial Manifest",
          "formats": [
            {
              "id": "bad-http",
              "container": "mp3",
              "audioCodec": "mp3",
              "bitrateBps": 128000,
              "url": "http://cdn.example.org/insecure.mp3"
            },
            {
              "id": "bad-ssrf",
              "container": "mp3",
              "audioCodec": "mp3",
              "bitrateBps": 128000,
              "url": "https://127.0.0.1/private.mp3"
            },
            {
              "id": "bad-file",
              "container": "mp3",
              "audioCodec": "mp3",
              "bitrateBps": 128000,
              "url": "file:///etc/passwd"
            },
            {
              "id": "bad-no-codec",
              "container": "bin",
              "bitrateBps": 128000,
              "url": "https://cdn.example.org/data.bin"
            },
            {
              "id": "bad-zero-bitrate",
              "container": "m4a",
              "audioCodec": "aac",
              "bitrateBps": 0,
              "url": "https://cdn.example.org/zero.m4a"
            },
            {
              "id": "good-1",
              "container": "m4a",
              "audioCodec": "aac",
              "bitrateBps": 128000,
              "sampleRateHz": -44100,
              "url": "https://cdn.example.org/good-1.m4a"
            },
            {
              "id": "good-1",
              "container": "m4a",
              "audioCodec": "aac",
              "bitrateBps": 256000,
              "url": "https://cdn.example.org/good-1-dup.m4a"
            }
          ]
        }
        """

        let metadata = try MediaStreamParser.parse(data: Data(partialJSON.utf8))
        #expect(metadata.durationSeconds == nil)
        #expect(metadata.formats.count == 1)
        #expect(metadata.formats.first?.id == "good-1")
        #expect(metadata.formats.first?.bitrateBps == 128_000)
        #expect(metadata.formats.first?.sampleRateHz == nil)
    }

    @Test func parseRejectsEmptyMalformedAndNoValidFormatPayloads() {
        #expect(throws: StreamInspectionError.malformedResponse("empty payload")) {
            _ = try MediaStreamParser.parse(data: Data())
        }
        #expect(throws: StreamInspectionError.malformedResponse("invalid JSON structure")) {
            _ = try MediaStreamParser.parse(data: Data("{not-json".utf8))
        }
        #expect(throws: StreamInspectionError.malformedResponse("missing or blank 'id'")) {
            _ = try MediaStreamParser.parse(data: Data(#"{"id":"  ","title":"Ok","formats":[]}"#.utf8))
        }
        #expect(throws: StreamInspectionError.malformedResponse("missing or blank 'title'")) {
            _ = try MediaStreamParser.parse(data: Data(#"{"id":"1","formats":[]}"#.utf8))
        }
        #expect(throws: StreamInspectionError.malformedResponse("invalid 'durationSeconds'")) {
            _ = try MediaStreamParser.parse(data: Data(#"{"id":"1","title":"Ok","durationSeconds":-5,"formats":[]}"#.utf8))
        }
        #expect(throws: StreamInspectionError.noValidFormats) {
            _ = try MediaStreamParser.parse(data: Data(#"{"id":"1","title":"Ok","formats":[]}"#.utf8))
        }
    }

    @Test func inspectorValidatesURLsBeforeCallingProviderAndPropagatesErrors() async throws {
        let validURL = try #require(URL(string: "https://api.example.org/manifests/demo-01.json"))
        let timeoutURL = try #require(URL(string: "https://api.example.org/manifests/timeout.json"))
        let deniedURL = try #require(URL(string: "https://api.example.org/manifests/denied.json"))

        let provider = InMemoryStreamManifestProvider(responses: [
            validURL: .success(Data(Self.nominalManifestJSON.utf8)),
            timeoutURL: .failure(.timeout),
            deniedURL: .failure(.accessDenied)
        ])
        let inspector = MediaStreamInspector(provider: provider)

        let metadata = try await inspector.inspect(urlString: "  \(validURL.absoluteString)  ")
        #expect(metadata.id == "demo-track-01")
        #expect(metadata.formats.count == 4)

        await #expect(throws: StreamInspectionError.timeout) {
            _ = try await inspector.inspect(urlString: timeoutURL.absoluteString)
        }
        await #expect(throws: StreamInspectionError.accessDenied) {
            _ = try await inspector.inspect(urlString: deniedURL.absoluteString)
        }
        await #expect(throws: StreamInspectionError.unsupportedScheme("http")) {
            _ = try await inspector.inspect(urlString: "http://api.example.org/manifests/demo-01.json")
        }
        await #expect(throws: StreamInspectionError.unsupportedScheme("file")) {
            _ = try await inspector.inspect(urlString: "file:///tmp/manifest.json")
        }

        let invalidURLs = [
            "",
            "   ",
            "https://localhost/manifest.json",
            "https://127.0.0.1/manifest.json",
            "https://0177.0.0.1/manifest.json",
            "https://0x7f.0x0.0x0.0x1/manifest.json",
            "https://user:pass@api.example.org/manifest.json",
            "https://api.example.org:8443/manifest.json"
        ]
        for badURL in invalidURLs {
            await #expect(throws: StreamInspectionError.self) {
                _ = try await inspector.inspect(urlString: badURL)
            }
        }

        // Verify provider is never invoked when URL validation fails.
        let spy = CountingManifestProvider()
        let spyInspector = MediaStreamInspector(provider: spy)
        await #expect(throws: StreamInspectionError.self) {
            _ = try await spyInspector.inspect(urlString: "https://127.0.0.1/blocked.json")
        }
        #expect(await spy.callCount == 0)
    }
}

private actor CountingManifestProvider: StreamManifestProviding {
    private(set) var callCount = 0

    func fetchManifest(for url: URL) async throws(StreamInspectionError) -> Data {
        callCount += 1
        throw .networkUnavailable
    }
}
