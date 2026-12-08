import SwiftUI
import Testing
@testable import MusiVibe

@Suite("DesignSystemTests")
struct DesignSystemTests {
    @Test func touchTargetAndFloatingVideoMetricsMeetHIGAndYouTubeFloors() {
        #expect(AppMetrics.minTouchTarget >= 44)
        #expect(AppMetrics.bezelControlPadding >= 12)
        #expect(AppMetrics.borderlessControlPadding >= 24)
        #expect(AppMetrics.floatingVideoMinSide >= 200)
    }

    @Test func liquidGlassResolvesToOpaqueFallbackWhenReduceTransparencyEnabled() {
        let allStyles: [LiquidGlassStyle] = [
            .regular,
            .clear,
            .interactiveRegular,
            .interactiveClear
        ]

        for style in allStyles {
            #expect(
                LiquidGlassResolver.resolve(
                    style: style,
                    reduceTransparency: false,
                    increasedContrast: false
                ) == .nativeGlass(style)
            )
            #expect(
                LiquidGlassResolver.resolve(
                    style: style,
                    reduceTransparency: false,
                    increasedContrast: true
                ) == .nativeGlass(style)
            )
            #expect(
                LiquidGlassResolver.resolve(
                    style: style,
                    reduceTransparency: true,
                    increasedContrast: false
                ) == .opaqueFallback(increasedContrast: false)
            )
            #expect(
                LiquidGlassResolver.resolve(
                    style: style,
                    reduceTransparency: true,
                    increasedContrast: true
                ) == .opaqueFallback(increasedContrast: true)
            )
        }
    }

    @Test func appMotionRemovesSpringBounceWhenReduceMotionEnabled() {
        #expect(AppMotion.spec(reduceMotion: false) == .spring(duration: 0.38, bounce: 0.2))
        #expect(AppMotion.spec(reduceMotion: true) == .reducedEase(duration: 0.2))
        #expect(AppMotion.standardSpring(reduceMotion: true) != AppMotion.standardSpring(reduceMotion: false))
    }

    @MainActor
    @Test func designTokensAndFeedbackViewsConstructCleanly() {
        _ = AppColors.brandAccent
        _ = AppColors.primaryActionFill
        _ = AppColors.playerDimScrim
        _ = AppColors.backgroundPrimary
        _ = AppColors.backgroundSecondary
        _ = AppColors.backgroundElevated
        _ = AppColors.labelPrimary
        _ = AppColors.labelSecondary

        _ = AppTypography.sectionTitle
        _ = AppTypography.playerTitle
        _ = AppTypography.rowTitle
        _ = AppTypography.rowBody
        _ = AppTypography.rowSubtitle
        _ = AppTypography.metadataMonospaced

        _ = AppMotion.playerTransition(reduceMotion: false)
        _ = AppMotion.playerTransition(reduceMotion: true)

        _ = Text("Default Glass").musivibeGlass()
        _ = Text("Custom Glass").musivibeGlass(
            .interactiveClear,
            in: RoundedRectangle(cornerRadius: AppMetrics.cardCornerRadius)
        )

        _ = StateFeedbackView(.loading(messageKey: "action.search"))
        _ = StateFeedbackView(
            .empty(
                symbol: "music.note.list",
                titleKey: "state.library.empty.title",
                messageKey: "state.library.empty.message"
            )
        )
        _ = StateFeedbackView(
            .empty(
                symbol: "magnifyingglass",
                titleKey: "state.music.empty.title",
                messageKey: "state.music.empty.message",
                actionTitleKey: "action.open_search",
                action: {}
            )
        )
        _ = StateFeedbackView(
            .error(
                titleKey: "state.api_key_missing.title",
                messageKey: "state.api_key_missing.message",
                retryTitleKey: "action.retry",
                onRetry: {}
            )
        )
    }
}
