import Foundation

private func clampUnitInterval(_ value: Double) -> Double {
    guard !value.isNaN, value > 0.0 else { return 0.0 }
    return min(value, 1.0)
}

/// Normalized sRGB color in `0.0...1.0` with WCAG 2.1 luminance and contrast math.
struct RGBColor: Hashable, Codable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    private enum CodingKeys: String, CodingKey {
        case red
        case green
        case blue
    }

    init(red: Double, green: Double, blue: Double) {
        self.red = clampUnitInterval(red)
        self.green = clampUnitInterval(green)
        self.blue = clampUnitInterval(blue)
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let red = try container.decode(Double.self, forKey: .red)
        let green = try container.decode(Double.self, forKey: .green)
        let blue = try container.decode(Double.self, forKey: .blue)
        self.init(red: red, green: green, blue: blue)
    }

    /// Relative luminance using the exact WCAG 2.1 sRGB linearization piecewise function.
    var relativeLuminance: Double {
        let r = Self.linearize(red)
        let g = Self.linearize(green)
        let b = Self.linearize(blue)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// Computes the WCAG 2.1 contrast ratio (`1.0...21.0`) against `other`.
    func contrastRatio(against other: RGBColor) -> Double {
        let l1 = relativeLuminance
        let l2 = other.relativeLuminance
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    private static func linearize(_ channel: Double) -> Double {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
}

/// Extracted adaptive artwork palette for immersive player backgrounds.
struct ArtworkPalette: Hashable, Codable, Sendable {
    let primary: RGBColor
    let secondary: RGBColor
    let accent: RGBColor
    let isLightBackground: Bool
    let recommendedScrimOpacity: Double

    private enum CodingKeys: String, CodingKey {
        case primary
        case secondary
        case accent
        case isLightBackground
        case recommendedScrimOpacity
    }

    init(
        primary: RGBColor,
        secondary: RGBColor,
        accent: RGBColor,
        isLightBackground: Bool,
        recommendedScrimOpacity: Double
    ) {
        self.primary = primary
        self.secondary = secondary
        self.accent = accent
        self.isLightBackground = isLightBackground
        self.recommendedScrimOpacity = clampUnitInterval(recommendedScrimOpacity)
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let primary = try container.decode(RGBColor.self, forKey: .primary)
        let secondary = try container.decode(RGBColor.self, forKey: .secondary)
        let accent = try container.decode(RGBColor.self, forKey: .accent)
        let isLightBackground = try container.decode(Bool.self, forKey: .isLightBackground)
        let recommendedScrimOpacity = try container.decode(Double.self, forKey: .recommendedScrimOpacity)
        self.init(
            primary: primary,
            secondary: secondary,
            accent: accent,
            isLightBackground: isLightBackground,
            recommendedScrimOpacity: recommendedScrimOpacity
        )
    }

    /// Fallback dark palette matching `#121216`, `#1C1C24`, and dark `BrandAccent` (`#FF5277`).
    static let defaultDark = ArtworkPalette(
        primary: RGBColor(red: 18.0 / 255.0, green: 18.0 / 255.0, blue: 22.0 / 255.0),
        secondary: RGBColor(red: 28.0 / 255.0, green: 28.0 / 255.0, blue: 36.0 / 255.0),
        accent: RGBColor(red: 1.0, green: 82.0 / 255.0, blue: 119.0 / 255.0),
        isLightBackground: false,
        recommendedScrimOpacity: 0.35
    )
}
