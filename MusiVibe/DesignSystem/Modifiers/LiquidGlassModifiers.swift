import SwiftUI

/// Floating functional-layer Liquid Glass variants supported across MusiVibe controls.
enum LiquidGlassStyle: Equatable, Sendable {
    case regular
    case clear
    case interactiveRegular
    case interactiveClear
}

/// Resolved surface rendering mode accounting for system Reduce Transparency and Increase Contrast settings.
enum LiquidGlassRenderMode: Equatable, Sendable {
    case nativeGlass(LiquidGlassStyle)
    case opaqueFallback(increasedContrast: Bool)
}

/// Pure resolver deciding between iOS 26 native Liquid Glass and an accessible opaque surface.
enum LiquidGlassResolver: Sendable {
    static func resolve(
        style: LiquidGlassStyle,
        reduceTransparency: Bool,
        increasedContrast: Bool
    ) -> LiquidGlassRenderMode {
        if reduceTransparency {
            return .opaqueFallback(increasedContrast: increasedContrast)
        }
        return .nativeGlass(style)
    }
}

/// ViewModifier applying Liquid Glass only to floating controls with an accessible opaque fallback.
struct LiquidGlassSurfaceModifier<SurfaceShape: InsettableShape>: ViewModifier {
    let style: LiquidGlassStyle
    let shape: SurfaceShape

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    init(style: LiquidGlassStyle, shape: SurfaceShape) {
        self.style = style
        self.shape = shape
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        switch LiquidGlassResolver.resolve(
            style: style,
            reduceTransparency: reduceTransparency,
            increasedContrast: colorSchemeContrast == .increased
        ) {
        case .nativeGlass(let resolvedStyle):
            content.glassEffect(nativeGlass(for: resolvedStyle), in: shape)
        case .opaqueFallback(let increasedContrast):
            content
                .background(AppColors.backgroundSecondary, in: shape)
                .overlay {
                    shape.strokeBorder(
                        Color.primary.opacity(increasedContrast ? 0.45 : 0.15),
                        lineWidth: increasedContrast ? 1.5 : 1
                    )
                    .allowsHitTesting(false)
                }
        }
    }

    private func nativeGlass(for style: LiquidGlassStyle) -> Glass {
        switch style {
        case .regular:
            .regular
        case .clear:
            .clear
        case .interactiveRegular:
            .regular.interactive()
        case .interactiveClear:
            .clear.interactive()
        }
    }
}

extension View {
    /// Applies iOS 26 Liquid Glass to a floating control, switching to an opaque bordered surface under Reduce Transparency.
    @MainActor
    func musivibeGlass<S: InsettableShape>(
        _ style: LiquidGlassStyle = .regular,
        in shape: S = Capsule()
    ) -> some View {
        modifier(LiquidGlassSurfaceModifier(style: style, shape: shape))
    }
}
