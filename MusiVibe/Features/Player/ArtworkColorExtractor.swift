import CoreGraphics
import CoreImage
import Foundation
import ImageIO

/// Pure WCAG 2.1 contrast and scrim calculator for adaptive full-screen player palettes.
enum ArtworkPaletteBuilder: Sendable {
    static let whiteText = RGBColor(red: 1.0, green: 1.0, blue: 1.0)
    static let secondaryText = RGBColor(red: 161.0 / 255.0, green: 161.0 / 255.0, blue: 170.0 / 255.0)
    static let scrimBase = RGBColor(red: 18.0 / 255.0, green: 18.0 / 255.0, blue: 22.0 / 255.0)

    static let defaultFloorOpacity: Double = 0.35
    static let defaultCeilingOpacity: Double = 0.88
    static let minimumPrimaryContrast: Double = 7.0
    static let minimumSecondaryContrast: Double = 4.5
    static let lightBackgroundLuminanceThreshold: Double = 0.35

    private static let binarySearchIterations = 24
    private static let safetyMarginOpacity: Double = 0.005

    /// Alpha-composites `foreground` over `background` in sRGB space (`out = fg * a + bg * (1 - a)`).
    static func composite(_ foreground: RGBColor, alpha: Double, over background: RGBColor) -> RGBColor {
        let clampedAlpha = clampUnitInterval(alpha)
        let inverse = 1.0 - clampedAlpha
        return RGBColor(
            red: foreground.red * clampedAlpha + background.red * inverse,
            green: foreground.green * clampedAlpha + background.green * inverse,
            blue: foreground.blue * clampedAlpha + background.blue * inverse
        )
    }

    /// Computes the minimum scrim opacity in `[floorOpacity, ceilingOpacity]` guaranteeing WCAG AA (`>= 4.5:1`)
    /// against `secondaryText` (`#A1A1AA`) and WCAG AAA (`>= 7.0:1`) against `whiteText` (`#FFFFFF`).
    static func minimumScrimOpacity(
        for surface: RGBColor,
        floorOpacity: Double = defaultFloorOpacity,
        ceilingOpacity: Double = defaultCeilingOpacity
    ) -> Double {
        let low = clampUnitInterval(floorOpacity)
        let high = max(low, clampUnitInterval(ceilingOpacity))

        if meetsContrastTargets(at: low, over: surface) {
            return low
        }
        guard meetsContrastTargets(at: high, over: surface) else {
            return high
        }

        var lowerBound = low
        var upperBound = high
        for _ in 0..<binarySearchIterations {
            let midpoint = (lowerBound + upperBound) * 0.5
            if meetsContrastTargets(at: midpoint, over: surface) {
                upperBound = midpoint
            } else {
                lowerBound = midpoint
            }
        }

        let padded = min(high, upperBound + safetyMarginOpacity)
        return meetsContrastTargets(at: padded, over: surface) ? padded : upperBound
    }

    /// Builds an `ArtworkPalette` with light-background classification and guaranteed WCAG scrim opacity.
    static func makePalette(primary: RGBColor, secondary: RGBColor, accent: RGBColor) -> ArtworkPalette {
        let isLight = max(primary.relativeLuminance, secondary.relativeLuminance) > lightBackgroundLuminanceThreshold
        let scrimOpacity = max(
            minimumScrimOpacity(for: primary),
            minimumScrimOpacity(for: secondary)
        )
        return ArtworkPalette(
            primary: primary,
            secondary: secondary,
            accent: accent,
            isLightBackground: isLight,
            recommendedScrimOpacity: scrimOpacity
        )
    }

    private static func meetsContrastTargets(at opacity: Double, over surface: RGBColor) -> Bool {
        let composited = composite(scrimBase, alpha: opacity, over: surface)
        return composited.contrastRatio(against: secondaryText) >= minimumSecondaryContrast
            && composited.contrastRatio(against: whiteText) >= minimumPrimaryContrast
    }

    private static func clampUnitInterval(_ value: Double) -> Double {
        guard !value.isNaN, value > 0.0 else { return 0.0 }
        return min(value, 1.0)
    }
}

/// Off-MainActor adaptive palette extractor using `ImageIO` thumbnail downscaling and CoreImage `CIAreaAverage`.
actor ArtworkColorExtractor {
    typealias ImageDataLoader = @Sendable (URL) async throws -> Data

    private struct CacheEntry: Sendable {
        let palette: ArtworkPalette
        var lastAccessedTick: UInt64
    }

    static let maxCacheEntries = 64
    static let thumbnailMaxPixelSize = 64
    static let defaultRequestTimeout: TimeInterval = 10

    private let dataLoader: ImageDataLoader
    private let ownedSession: URLSession?
    private let ciContext: CIContext
    private let maxEntries: Int
    private var cache: [URL: CacheEntry] = [:]
    private var accessCounter: UInt64 = 0
    private var inFlight: [URL: Task<ArtworkPalette?, Never>] = [:]
    private var cacheGeneration: UInt64 = 0

    init(
        maxEntries: Int = maxCacheEntries,
        dataLoader: ImageDataLoader? = nil
    ) {
        self.maxEntries = max(1, maxEntries)
        if let dataLoader {
            self.ownedSession = nil
            self.dataLoader = dataLoader
        } else {
            let session = Self.makeDefaultSession()
            self.ownedSession = session
            self.dataLoader = Self.makeDefaultLoader(session: session)
        }
        self.ciContext = CIContext(options: [.cacheIntermediates: false])
    }

    deinit {
        ownedSession?.invalidateAndCancel()
    }

    /// Validates `url`, coalesces concurrent fetches, caches extracted palettes in an LRU table,
    /// and falls back to `ArtworkPalette.defaultDark` on invalid URLs, network failures, or corrupt data.
    func palette(for url: URL?) async -> ArtworkPalette {
        guard let validatedURL = ArtworkURLResolver.validatedURL(from: url)
        else {
            return .defaultDark
        }

        if let cached = cachedPalette(for: validatedURL) {
            return cached
        }

        if let existingTask = inFlight[validatedURL] {
            return await existingTask.value ?? .defaultDark
        }

        let taskGeneration = cacheGeneration
        let loader = dataLoader
        let task = Task<ArtworkPalette?, Never> {
            let extracted: ArtworkPalette?
            if let data = try? await loader(validatedURL),
               let cgImage = Self.decodeThumbnail(from: data) {
                extracted = self.extractPaletteIfValid(from: cgImage)
            } else {
                extracted = nil
            }
            self.completeInFlight(
                for: validatedURL,
                palette: extracted,
                generation: taskGeneration
            )
            return extracted
        }

        inFlight[validatedURL] = task
        return await task.value ?? .defaultDark
    }

    /// Clears all cached palettes and cancels in-flight extraction tasks.
    func removeAllCachedPalettes() {
        cacheGeneration &+= 1
        cache.removeAll()
        for task in inFlight.values {
            task.cancel()
        }
        inFlight.removeAll()
    }

    /// Extracts a 3-zone (`top` = primary, `bottom` = secondary, `center` = accent) palette from `cgImage`.
    nonisolated static func extract(
        from cgImage: CGImage,
        context: CIContext = CIContext(options: [.cacheIntermediates: false])
    ) -> ArtworkPalette {
        extractPaletteIfValid(from: cgImage, context: context) ?? .defaultDark
    }

    private func extractPaletteIfValid(from cgImage: CGImage) -> ArtworkPalette? {
        Self.extractPaletteIfValid(from: cgImage, context: ciContext)
    }

    private func cachedPalette(for url: URL) -> ArtworkPalette? {
        guard var entry = cache[url] else {
            return nil
        }
        entry.lastAccessedTick = nextTick()
        cache[url] = entry
        return entry.palette
    }

    private func completeInFlight(
        for url: URL,
        palette: ArtworkPalette?,
        generation: UInt64
    ) {
        guard generation == cacheGeneration else {
            return
        }
        inFlight.removeValue(forKey: url)
        if let palette {
            storeInCache(palette, for: url)
        }
    }

    private func storeInCache(_ palette: ArtworkPalette, for url: URL) {
        cache[url] = CacheEntry(palette: palette, lastAccessedTick: nextTick())
        while cache.count > maxEntries {
            guard let lruURL = cache.min(by: { $0.value.lastAccessedTick < $1.value.lastAccessedTick })?.key else {
                break
            }
            cache.removeValue(forKey: lruURL)
        }
    }

    private func nextTick() -> UInt64 {
        accessCounter &+= 1
        return accessCounter
    }

    private nonisolated static func decodeThumbnail(from data: Data) -> CGImage? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil)
        else {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailMaxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]

        if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return thumbnail
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private nonisolated static func extractPaletteIfValid(
        from cgImage: CGImage,
        context: CIContext
    ) -> ArtworkPalette? {
        guard cgImage.width > 0, cgImage.height > 0 else {
            return nil
        }

        let ciImage = CIImage(cgImage: cgImage)
        let extent = ciImage.extent
        guard extent.width > 0, extent.height > 0 else {
            return nil
        }

        let topZone: CGRect
        let bottomZone: CGRect
        let centerZone: CGRect

        if extent.width < 2 || extent.height < 2 {
            topZone = extent
            bottomZone = extent
            centerZone = extent
        } else {
            let halfHeight = floor(extent.height * 0.5)
            // CIImage origin is bottom-left: y in [halfHeight, height) is the visual top half.
            topZone = CGRect(
                x: extent.minX,
                y: extent.minY + halfHeight,
                width: extent.width,
                height: extent.height - halfHeight
            )
            bottomZone = CGRect(
                x: extent.minX,
                y: extent.minY,
                width: extent.width,
                height: halfHeight
            )
            centerZone = CGRect(
                x: extent.minX + floor(extent.width * 0.25),
                y: extent.minY + floor(extent.height * 0.25),
                width: max(1.0, floor(extent.width * 0.5)),
                height: max(1.0, floor(extent.height * 0.5))
            )
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        guard let primary = averageColor(in: topZone, of: ciImage, context: context, colorSpace: colorSpace),
              let secondary = averageColor(in: bottomZone, of: ciImage, context: context, colorSpace: colorSpace),
              let accent = averageColor(in: centerZone, of: ciImage, context: context, colorSpace: colorSpace)
        else {
            return nil
        }

        return ArtworkPaletteBuilder.makePalette(
            primary: primary,
            secondary: secondary,
            accent: accent
        )
    }

    private nonisolated static func averageColor(
        in zone: CGRect,
        of image: CIImage,
        context: CIContext,
        colorSpace: CGColorSpace
    ) -> RGBColor? {
        guard zone.width > 0, zone.height > 0,
              let filter = CIFilter(
                  name: "CIAreaAverage",
                  parameters: [
                      kCIInputImageKey: image,
                      kCIInputExtentKey: CIVector(cgRect: zone)
                  ]
              ),
              let outputImage = filter.outputImage
        else {
            return nil
        }

        let originX = outputImage.extent.origin.x.isFinite ? outputImage.extent.origin.x : 0.0
        let originY = outputImage.extent.origin.y.isFinite ? outputImage.extent.origin.y : 0.0
        let sampleBounds = CGRect(x: originX, y: originY, width: 1.0, height: 1.0)

        var bitmap = [UInt8](repeating: 0, count: 4)
        context.render(
            outputImage,
            toBitmap: &bitmap,
            rowBytes: 4,
            bounds: sampleBounds,
            format: .RGBA8,
            colorSpace: colorSpace
        )

        let alpha = bitmap[3]
        guard alpha > 0 else {
            return nil
        }

        let divisor = Double(alpha)
        return RGBColor(
            red: Double(bitmap[0]) / divisor,
            green: Double(bitmap[1]) / divisor,
            blue: Double(bitmap[2]) / divisor
        )
    }

    private static func makeDefaultSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = defaultRequestTimeout
        configuration.timeoutIntervalForResource = defaultRequestTimeout * 1.5
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = ["Accept": "image/*"]
        return URLSession(configuration: configuration)
    }

    private static func makeDefaultLoader(session: URLSession) -> ImageDataLoader {
        { url in
            if url.isFileURL {
                return try Data(contentsOf: url)
            }
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode)
            else {
                throw URLError(.badServerResponse)
            }
            return data
        }
    }
}
