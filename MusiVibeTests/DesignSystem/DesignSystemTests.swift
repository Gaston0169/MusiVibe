import Foundation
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

        _ = AppTypography.screenTitle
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
                titleKey: "library.playlists.empty.title",
                messageKey: "library.playlists.empty.message"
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

    @Test func artworkURLResolverAcceptsYouTubeCDNsAndRejectsUntrustedHosts() throws {
        let youtubeThumbnail = try #require(URL(string: "https://i.ytimg.com/vi/abc/hqdefault.jpg"))
        let googleAvatar = try #require(URL(string: "https://yt3.googleusercontent.com/avatar"))
        let localArtwork = try #require(URL(string: "file:///tmp/ImportedArtwork/cover.jpg"))
        let disallowedLocalFile = try #require(URL(string: "file:///tmp/ImportedAudio/song.mp3"))
        let insecureThumbnail = try #require(URL(string: "http://i.ytimg.com/vi/abc/hqdefault.jpg"))
        let untrustedHost = try #require(URL(string: "https://evil.example.com/a.jpg"))

        #expect(ArtworkURLResolver.validatedURL(from: youtubeThumbnail) == youtubeThumbnail)
        #expect(ArtworkURLResolver.validatedURL(from: googleAvatar) == googleAvatar)
        #expect(ArtworkURLResolver.validatedURL(from: localArtwork) == localArtwork)
        #expect(ArtworkURLResolver.validatedURL(from: disallowedLocalFile) == nil)
        #expect(ArtworkURLResolver.validatedURL(from: nil) == nil)
        #expect(ArtworkURLResolver.validatedURL(from: insecureThumbnail) == nil)
        #expect(ArtworkURLResolver.validatedURL(from: untrustedHost) == nil)
    }

    @MainActor
    @Test func sharedLibraryDesignComponentsConstructCleanly() throws {
        let artworkURL = try #require(URL(string: "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"))
        let track = Track(
            id: "dQw4w9WgXcQ",
            title: "Instant Crush",
            artistName: "Daft Punk",
            artworkURL: artworkURL,
            durationSeconds: 337,
            source: .youTube(videoID: "dQw4w9WgXcQ")
        )

        _ = ArtworkImageView(url: artworkURL)
        _ = ArtworkImageView(url: nil, size: 64, cornerRadius: 12, placeholderSymbol: "music.note.list")

        _ = SectionHeaderView("library.section.collections")
        _ = SectionHeaderView(
            "library.section.playlists",
            actionTitleKey: "action.create",
            action: {}
        )

        _ = TrackRowView(track: track)
        _ = TrackRowView(track: track, isFavorite: true, onTap: {})
        _ = TrackRowView(track: track, isFavorite: false, onTap: nil) {
            Button("action.favorite") {}
        }
        _ = TrackRowView(track: track, isFavorite: true, onTap: {}) {
            Button("action.unfavorite") {}
            Button("action.add_to_playlist") {}
        }
    }
}
