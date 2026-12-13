import Foundation
import SwiftUI

/// Horizontal editorial carousel showcasing featured trending tracks on the opaque content layer.
struct HeroFeaturedCarousel: View {
    let tracks: [Track]
    let allTrendingTracks: [Track]
    let favoriteTrackIDs: Set<String>
    let onPlayTrack: @MainActor (Int) -> Void
    let onPlayNext: @MainActor (Track) -> Void
    let onAddToQueue: @MainActor (Track) -> Void
    let onToggleFavorite: @MainActor (Track) -> Void
    let onAddToPlaylist: @MainActor (Track) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var cardWidth: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 280 : 232
    }

    private var cardArtworkSize: CGFloat {
        cardWidth - (AppMetrics.bezelControlPadding * 2)
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: AppMetrics.bezelControlPadding) {
                ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                    let isFavorite = favoriteTrackIDs.contains(track.id)
                    let targetIndex = resolvedQueueIndex(for: track, fallbackOffset: index)

                    featuredCard(
                        track: track,
                        isFavorite: isFavorite,
                        targetIndex: targetIndex
                    )
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, AppMetrics.screenHorizontalPadding, for: .scrollContent)
    }

    private func featuredCard(
        track: Track,
        isFavorite: Bool,
        targetIndex: Int
    ) -> some View {
        let cardShape = RoundedRectangle(
            cornerRadius: AppMetrics.cardCornerRadius,
            style: .continuous
        )

        return Button {
            onPlayTrack(targetIndex)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                ArtworkImageView(
                    url: track.artworkURL,
                    size: cardArtworkSize,
                    cornerRadius: 12,
                    placeholderSymbol: "music.note"
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AppColors.labelPrimary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(track.artistName)
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppColors.labelSecondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 6) {
                    if let formattedDuration = track.formattedDuration {
                        Text(formattedDuration)
                            .font(AppTypography.metadataMonospaced)
                            .foregroundStyle(AppColors.labelSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    if isFavorite {
                        Image(systemName: "heart.fill")
                            .font(AppTypography.metadataMonospaced)
                            .foregroundStyle(AppColors.brandAccent)
                            .accessibilityLabel(LocalizedStringKey("library.favorites.title"))
                            .accessibilityRemoveTraits(.isImage)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "play.circle.fill")
                        .font(.title2)
                        .foregroundStyle(AppColors.brandAccent)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 28)
            }
            .padding(AppMetrics.bezelControlPadding)
            .frame(width: cardWidth, alignment: .leading)
            .background(AppColors.backgroundSecondary, in: cardShape)
            .overlay {
                if colorSchemeContrast == .increased {
                    cardShape
                        .strokeBorder(AppColors.labelSecondary.opacity(0.45), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(cardShape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(LocalizedStringKey("discover.featured.play_hint"))
        .contextMenu {
            trackMenuContent(track: track, isFavorite: isFavorite)
        }
    }

    private func resolvedQueueIndex(for track: Track, fallbackOffset: Int) -> Int {
        if allTrendingTracks.indices.contains(fallbackOffset),
           allTrendingTracks[fallbackOffset].id == track.id {
            return fallbackOffset
        }
        if let matchedIndex = allTrendingTracks.firstIndex(where: { $0.id == track.id }) {
            return matchedIndex
        }
        return fallbackOffset
    }

    @ViewBuilder
    private func trackMenuContent(track: Track, isFavorite: Bool) -> some View {
        Button {
            onPlayNext(track)
        } label: {
            Label(
                LocalizedStringKey("action.play_next"),
                systemImage: "text.line.first.and.arrowtriangle.forward"
            )
        }

        Button {
            onAddToQueue(track)
        } label: {
            Label(
                LocalizedStringKey("action.add_to_queue"),
                systemImage: "text.append"
            )
        }

        Button {
            onToggleFavorite(track)
        } label: {
            if isFavorite {
                Label(
                    LocalizedStringKey("action.unfavorite"),
                    systemImage: "heart.slash"
                )
            } else {
                Label(
                    LocalizedStringKey("action.favorite"),
                    systemImage: "heart"
                )
            }
        }

        Button {
            onAddToPlaylist(track)
        } label: {
            Label(
                LocalizedStringKey("action.add_to_playlist"),
                systemImage: "text.badge.plus"
            )
        }
    }
}
