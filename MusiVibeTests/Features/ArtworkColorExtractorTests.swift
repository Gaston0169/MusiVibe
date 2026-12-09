import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import MusiVibe

@Suite("ArtworkColorExtractorTests")
struct ArtworkColorExtractorTests {
    private actor LoaderSpy {
        enum StubOutcome: Sendable {
            case data(Data)
            case failure(URLError.Code)
        }

        private var outcomesByURL: [URL: [StubOutcome]] = [:]
        private var recordedURLs: [URL] = []

        func enqueue(_ outcome: StubOutcome, for url: URL) {
            outcomesByURL[url, default: []].append(outcome)
        }

        func load(_ url: URL) throws -> Data {
            recordedURLs.append(url)
            guard var queue = outcomesByURL[url], !queue.isEmpty else {
                throw URLError(.resourceUnavailable)
            }
            let next = queue.count > 1 ? queue.removeFirst() : queue[0]
            outcomesByURL[url] = queue
            switch next {
            case .data(let data):
                return data
            case .failure(let code):
                throw URLError(code)
            }
        }

        func callCount(for url: URL) -> Int {
            recordedURLs.filter { $0 == url }.count
        }

        func totalCallCount() -> Int {
            recordedURLs.count
        }
    }

    private func makeSolidCGImage(
        color: RGBColor,
        width: Int = 64,
        height: Int = 64
    ) throws -> CGImage {
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        let components: [CGFloat] = [CGFloat(color.red), CGFloat(color.green), CGFloat(color.blue), 1.0]
        let fillColor = try #require(CGColor(colorSpace: colorSpace, components: components))
        context.setFillColor(fillColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(context.makeImage())
    }

    private func makeSplitCGImage(
        top: RGBColor,
        bottom: RGBColor,
        width: Int = 64,
        height: Int = 64
    ) throws -> CGImage {
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        let halfHeight = height / 2
        let bottomComponents: [CGFloat] = [CGFloat(bottom.red), CGFloat(bottom.green), CGFloat(bottom.blue), 1.0]
        let topComponents: [CGFloat] = [CGFloat(top.red), CGFloat(top.green), CGFloat(top.blue), 1.0]
        let bottomColor = try #require(CGColor(colorSpace: colorSpace, components: bottomComponents))
        let topColor = try #require(CGColor(colorSpace: colorSpace, components: topComponents))

        // CGContext uses bottom-left origin matching CIImage: y in [0, half) is visual bottom, [half, height) is top.
        context.setFillColor(bottomColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: halfHeight))
        context.setFillColor(topColor)
        context.fill(CGRect(x: 0, y: halfHeight, width: width, height: height - halfHeight))
        return try #require(context.makeImage())
    }

    private func encodePNG(_ image: CGImage) throws -> Data {
        let buffer = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(
                buffer as CFMutableData,
                UTType.png.identifier as CFString,
                1,
                nil
            )
        )
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return buffer as Data
    }

    private func assertWCAGContrast(for palette: ArtworkPalette) {
        #expect(palette.recommendedScrimOpacity >= ArtworkPaletteBuilder.defaultFloorOpacity)
        #expect(palette.recommendedScrimOpacity <= ArtworkPaletteBuilder.defaultCeilingOpacity)

        let compositedPrimary = ArtworkPaletteBuilder.composite(
            ArtworkPaletteBuilder.scrimBase,
            alpha: palette.recommendedScrimOpacity,
            over: palette.primary
        )
        let compositedSecondary = ArtworkPaletteBuilder.composite(
            ArtworkPaletteBuilder.scrimBase,
            alpha: palette.recommendedScrimOpacity,
            over: palette.secondary
        )

        #expect(compositedPrimary.contrastRatio(against: ArtworkPaletteBuilder.secondaryText) >= 4.5)
        #expect(compositedSecondary.contrastRatio(against: ArtworkPaletteBuilder.secondaryText) >= 4.5)
        #expect(compositedPrimary.contrastRatio(against: ArtworkPaletteBuilder.whiteText) >= 7.0)
        #expect(compositedSecondary.contrastRatio(against: ArtworkPaletteBuilder.whiteText) >= 7.0)
    }

    @Test func solidColorFixturesGuaranteeWCAGContrast() throws {
        struct Fixture {
            let color: RGBColor
            let expectLight: Bool
            let expectFloorScrim: Bool
        }

        let fixtures: [Fixture] = [
            // Pure white (#FFFFFF)
            Fixture(color: RGBColor(red: 1.0, green: 1.0, blue: 1.0), expectLight: true, expectFloorScrim: false),
            // Bright pastel (#FFF4B8)
            Fixture(
                color: RGBColor(red: 1.0, green: 244.0 / 255.0, blue: 184.0 / 255.0),
                expectLight: true,
                expectFloorScrim: false
            ),
            // Pure black (#000000)
            Fixture(color: RGBColor(red: 0.0, green: 0.0, blue: 0.0), expectLight: false, expectFloorScrim: true),
            // Vivid red (#E53935)
            Fixture(
                color: RGBColor(red: 229.0 / 255.0, green: 57.0 / 255.0, blue: 53.0 / 255.0),
                expectLight: false,
                expectFloorScrim: false
            ),
            // Bright cyan (#00E5FF)
            Fixture(
                color: RGBColor(red: 0.0, green: 229.0 / 255.0, blue: 1.0),
                expectLight: true,
                expectFloorScrim: false
            )
        ]

        for fixture in fixtures {
            let image = try makeSolidCGImage(color: fixture.color)
            let palette = ArtworkColorExtractor.extract(from: image)

            #expect(abs(palette.primary.red - fixture.color.red) < 0.02)
            #expect(abs(palette.primary.green - fixture.color.green) < 0.02)
            #expect(abs(palette.primary.blue - fixture.color.blue) < 0.02)
            #expect(palette.isLightBackground == fixture.expectLight)

            if fixture.expectFloorScrim {
                #expect(palette.recommendedScrimOpacity == ArtworkPaletteBuilder.defaultFloorOpacity)
            } else {
                #expect(palette.recommendedScrimOpacity > ArtworkPaletteBuilder.defaultFloorOpacity)
            }

            assertWCAGContrast(for: palette)
        }
    }

    @Test func twoToneSplitImageExtractsDistinctTopPrimaryAndBottomSecondary() throws {
        let pureRed = RGBColor(red: 1.0, green: 0.0, blue: 0.0)
        let pureBlue = RGBColor(red: 0.0, green: 0.0, blue: 1.0)
        let splitImage = try makeSplitCGImage(top: pureRed, bottom: pureBlue)

        let palette = ArtworkColorExtractor.extract(from: splitImage)

        #expect(palette.primary.red > 0.90)
        #expect(palette.primary.green < 0.05)
        #expect(palette.primary.blue < 0.05)

        #expect(palette.secondary.blue > 0.90)
        #expect(palette.secondary.red < 0.05)
        #expect(palette.secondary.green < 0.05)

        #expect(palette.accent.red > 0.45)
        #expect(palette.accent.blue > 0.45)
        #expect(palette.accent.green < 0.05)

        assertWCAGContrast(for: palette)
    }

    @Test func builderCompositeClampsAlphaAndHandlesNaN() {
        let white = RGBColor(red: 1.0, green: 1.0, blue: 1.0)
        let black = RGBColor(red: 0.0, green: 0.0, blue: 0.0)

        #expect(ArtworkPaletteBuilder.composite(black, alpha: .nan, over: white) == white)
        #expect(ArtworkPaletteBuilder.composite(black, alpha: -0.5, over: white) == white)
        #expect(ArtworkPaletteBuilder.composite(black, alpha: 1.5, over: white) == black)

        let midpoint = ArtworkPaletteBuilder.composite(black, alpha: 0.5, over: white)
        #expect(abs(midpoint.red - 0.5) < 0.0001)
        #expect(abs(midpoint.green - 0.5) < 0.0001)
        #expect(abs(midpoint.blue - 0.5) < 0.0001)
    }

    @Test func invalidAndDisallowedURLsReturnDefaultDarkWithoutInvokingLoader() async throws {
        let spy = LoaderSpy()
        let extractor = ArtworkColorExtractor { url in
            try await spy.load(url)
        }

        let insecureURL = try #require(URL(string: "http://i.ytimg.com/vi/abc/hqdefault.jpg"))
        let disallowedHostURL = try #require(URL(string: "https://evil.example.com/cover.jpg"))
        let credentialsURL = try #require(URL(string: "https://user:pass@i.ytimg.com/vi/abc/hqdefault.jpg"))

        #expect(await extractor.palette(for: nil) == .defaultDark)
        #expect(await extractor.palette(for: insecureURL) == .defaultDark)
        #expect(await extractor.palette(for: disallowedHostURL) == .defaultDark)
        #expect(await extractor.palette(for: credentialsURL) == .defaultDark)
        #expect(await spy.totalCallCount() == 0)
    }

    @Test func cachesValidPaletteAndEvictsLeastRecentlyUsedEntry() async throws {
        let spy = LoaderSpy()
        let urlA = try #require(URL(string: "https://i.ytimg.com/vi/abc/hqdefault.jpg"))
        let urlB = try #require(URL(string: "https://i.ytimg.com/vi/def/hqdefault.jpg"))
        let urlC = try #require(URL(string: "https://i.ytimg.com/vi/ghi/hqdefault.jpg"))

        let whitePNG = try encodePNG(try makeSolidCGImage(color: RGBColor(red: 1.0, green: 1.0, blue: 1.0)))
        let redPNG = try encodePNG(try makeSolidCGImage(color: RGBColor(red: 1.0, green: 0.0, blue: 0.0)))
        let bluePNG = try encodePNG(try makeSolidCGImage(color: RGBColor(red: 0.0, green: 0.0, blue: 1.0)))

        await spy.enqueue(.data(whitePNG), for: urlA)
        await spy.enqueue(.data(redPNG), for: urlB)
        await spy.enqueue(.data(bluePNG), for: urlC)

        let extractor = ArtworkColorExtractor(maxEntries: 2) { url in
            try await spy.load(url)
        }

        let firstA = await extractor.palette(for: urlA)
        let secondA = await extractor.palette(for: urlA)
        #expect(firstA == secondA)
        #expect(firstA.isLightBackground)
        assertWCAGContrast(for: firstA)
        #expect(await spy.callCount(for: urlA) == 1)

        // Load B, then touch A to make B the least-recently-used entry.
        let firstB = await extractor.palette(for: urlB)
        #expect(firstB.primary.red > 0.90)
        #expect(await spy.callCount(for: urlB) == 1)

        _ = await extractor.palette(for: urlA)
        #expect(await spy.callCount(for: urlA) == 1)

        // Loading C exceeds maxEntries (2), evicting B while retaining A and C.
        let firstC = await extractor.palette(for: urlC)
        #expect(firstC.primary.blue > 0.90)
        #expect(await spy.totalCallCount() == 3)

        _ = await extractor.palette(for: urlA)
        _ = await extractor.palette(for: urlC)
        #expect(await spy.totalCallCount() == 3)

        // Accessing evicted B triggers a fresh load.
        let reloadedB = await extractor.palette(for: urlB)
        #expect(reloadedB == firstB)
        #expect(await spy.callCount(for: urlB) == 2)

        // Clearing cache forces subsequent loads.
        await extractor.removeAllCachedPalettes()
        _ = await extractor.palette(for: urlC)
        #expect(await spy.callCount(for: urlC) == 2)
    }

    @Test func corruptDataAndNetworkErrorsFallbackWithoutCachingFailure() async throws {
        let spy = LoaderSpy()
        let corruptURL = try #require(URL(string: "https://i.ytimg.com/vi/corrupt/hqdefault.jpg"))
        let errorURL = try #require(URL(string: "https://i.ytimg.com/vi/offline/hqdefault.jpg"))

        let pastelColor = RGBColor(red: 1.0, green: 244.0 / 255.0, blue: 184.0 / 255.0)
        let validPastelPNG = try encodePNG(try makeSolidCGImage(color: pastelColor))

        await spy.enqueue(.data(Data([0x00, 0xFF, 0x13, 0x37])), for: corruptURL)
        await spy.enqueue(.data(validPastelPNG), for: corruptURL)

        await spy.enqueue(.failure(.notConnectedToInternet), for: errorURL)
        await spy.enqueue(.data(validPastelPNG), for: errorURL)

        let extractor = ArtworkColorExtractor { url in
            try await spy.load(url)
        }

        // Corrupt image returns defaultDark and does not cache the failure.
        let corruptFirst = await extractor.palette(for: corruptURL)
        #expect(corruptFirst == .defaultDark)
        #expect(await spy.callCount(for: corruptURL) == 1)

        let corruptRetry = await extractor.palette(for: corruptURL)
        #expect(corruptRetry.isLightBackground)
        assertWCAGContrast(for: corruptRetry)
        #expect(await spy.callCount(for: corruptURL) == 2)

        // Network error returns defaultDark and does not cache the failure.
        let errorFirst = await extractor.palette(for: errorURL)
        #expect(errorFirst == .defaultDark)
        #expect(await spy.callCount(for: errorURL) == 1)

        let errorRetry = await extractor.palette(for: errorURL)
        #expect(errorRetry.isLightBackground)
        assertWCAGContrast(for: errorRetry)
        #expect(await spy.callCount(for: errorURL) == 2)

        // Subsequent read after successful retry is served from cache.
        _ = await extractor.palette(for: errorURL)
        #expect(await spy.callCount(for: errorURL) == 2)
    }
}
