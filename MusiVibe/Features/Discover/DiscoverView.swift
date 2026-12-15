import Foundation
import SwiftUI

/// Root content view for the Discover tab presenting Trending highlights, Moods & Genres,
/// and More Trending tracks on opaque content surfaces.
struct DiscoverView: View {
    @Bindable var viewModel: DiscoverViewModel
    @Bindable var libraryViewModel: LibraryViewModel
    @Bindable var playerCoordinator: PlayerCoordinator
    let catalogService: any MusicCatalogService
    let onOpenSearch: @MainActor () -> Void

    @State private var trackForPlaylist: Track?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        let discoverViewModel = viewModel

        VStack(spacing: 0) {
            FixedTopHeaderView(AppTab.discover.localizedTitleKey) {
                Button {
                    onOpenSearch()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(AppColors.brandAccent)
                        .frame(
                            minWidth: AppMetrics.minTouchTarget,
                            minHeight: AppMetrics.minTouchTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(LocalizedStringKey("action.search"))
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if let refreshErrorKey = viewModel.refreshErrorKey {
                        refreshErrorBanner(messageKey: refreshErrorKey)
                    }

                    trendingSection

                    moodsSection

                    if !viewModel.remainingTrendingTracks.isEmpty {
                        moreTrendingSection
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, AppMetrics.borderlessControlPadding)
            }
            .background(AppColors.backgroundPrimary)
            .refreshable {
                await discoverViewModel.refresh()
            }
        }
        .background(AppColors.backgroundPrimary)
        .task {
            viewModel.loadIfNeeded()
        }
        .sheet(item: $trackForPlaylist) { track in
            AddToPlaylistSheet(track: track, viewModel: libraryViewModel)
        }
    }

    // MARK: - Sections

    private var trendingSection: some View {
        VStack(alignment: .leading, spacing: AppMetrics.bezelControlPadding) {
            trendingHeader
                .padding(.horizontal, AppMetrics.screenHorizontalPadding)

            trendingContent
        }
    }

    @ViewBuilder
    private var trendingHeader: some View {
        if viewModel.hasTrendingContent {
            SectionHeaderView(
                LocalizedStringKey("discover.section.trending"),
                actionTitleKey: LocalizedStringKey("discover.action.play_all"),
                action: {
                    playerCoordinator.playInOrder(tracks: viewModel.trendingTracks)
                }
            )
        } else {
            SectionHeaderView(LocalizedStringKey("discover.section.trending"))
        }
    }

    @ViewBuilder
    private var trendingContent: some View {
        switch viewModel.phase {
        case .idle, .loading:
            StateFeedbackView(
                .loading(messageKey: LocalizedStringKey("discover.loading"))
            )
            .frame(maxWidth: .infinity)

        case .failed(let presentation):
            errorFeedbackView(for: presentation)
                .frame(maxWidth: .infinity)

        case .loaded:
            if viewModel.featuredTracks.isEmpty {
                StateFeedbackView(
                    .empty(
                        symbol: AppTab.discover.symbolName,
                        titleKey: LocalizedStringKey("state.discover.empty.title"),
                        messageKey: LocalizedStringKey("state.discover.empty.message"),
                        actionTitleKey: LocalizedStringKey("action.open_search"),
                        action: { onOpenSearch() }
                    )
                )
                .frame(maxWidth: .infinity)
            } else {
                let allTrending = viewModel.trendingTracks

                HeroFeaturedCarousel(
                    tracks: viewModel.featuredTracks,
                    allTrendingTracks: allTrending,
                    favoriteTrackIDs: libraryViewModel.favoriteTrackIDs,
                    onPlayTrack: { startIndex in
                        playerCoordinator.play(tracks: allTrending, startingAt: startIndex)
                    },
                    onPlayNext: { track in
                        playerCoordinator.insertNext(track)
                    },
                    onAddToQueue: { track in
                        playerCoordinator.appendToQueue(track)
                    },
                    onToggleFavorite: { track in
                        libraryViewModel.toggleFavorite(track)
                    },
                    onAddToPlaylist: { track in
                        trackForPlaylist = track
                    }
                )
            }
        }
    }

    private var moodsSection: some View {
        VStack(alignment: .leading, spacing: AppMetrics.bezelControlPadding) {
            SectionHeaderView(LocalizedStringKey("discover.section.moods"))

            MoodGenreGridView(
                moods: viewModel.moods,
                catalogService: catalogService,
                libraryViewModel: libraryViewModel,
                playerCoordinator: playerCoordinator
            )
        }
        .padding(.horizontal, AppMetrics.screenHorizontalPadding)
    }

    private var moreTrendingSection: some View {
        let remainingTracks = viewModel.remainingTrendingTracks
        let allTrending = viewModel.trendingTracks
        let favoriteIDs = libraryViewModel.favoriteTrackIDs
        let cardShape = RoundedRectangle(
            cornerRadius: AppMetrics.cardCornerRadius,
            style: .continuous
        )

        return VStack(alignment: .leading, spacing: AppMetrics.bezelControlPadding) {
            SectionHeaderView(LocalizedStringKey("discover.section.more_trending"))

            LazyVStack(spacing: 0) {
                ForEach(Array(remainingTracks.enumerated()), id: \.offset) { offset, track in
                    let queueIndex = DiscoverViewModel.maxFeaturedCount + offset
                    let isFavorite = favoriteIDs.contains(track.id)

                    TrackRowView(
                        track: track,
                        isFavorite: isFavorite,
                        onTap: {
                            playerCoordinator.play(tracks: allTrending, startingAt: queueIndex)
                        }
                    ) {
                        trackMenuContent(track: track, isFavorite: isFavorite)
                    }
                    .padding(.horizontal, AppMetrics.bezelControlPadding)
                    .padding(.vertical, 8)

                    if offset < remainingTracks.count - 1 {
                        Divider()
                            .padding(
                                .leading,
                                dynamicTypeSize.isAccessibilitySize
                                    ? AppMetrics.bezelControlPadding
                                    : 80
                            )
                    }
                }
            }
            .background(AppColors.backgroundSecondary, in: cardShape)
            .overlay {
                if colorSchemeContrast == .increased {
                    cardShape
                        .strokeBorder(AppColors.labelSecondary.opacity(0.45), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(.horizontal, AppMetrics.screenHorizontalPadding)
    }

    // MARK: - Error Feedback & Menus

    @ViewBuilder
    private func errorFeedbackView(for presentation: ErrorPresentation) -> some View {
        if presentation.isRetryable {
            StateFeedbackView(
                .error(
                    titleKey: LocalizedStringKey(presentation.titleKey),
                    messageKey: LocalizedStringKey(presentation.messageKey),
                    retryTitleKey: LocalizedStringKey("action.retry"),
                    onRetry: { viewModel.reload() }
                )
            )
        } else {
            StateFeedbackView(
                .error(
                    titleKey: LocalizedStringKey(presentation.titleKey),
                    messageKey: LocalizedStringKey(presentation.messageKey)
                )
            )
        }
    }

    private func refreshErrorBanner(messageKey: String) -> some View {
        let bannerShape = RoundedRectangle(
            cornerRadius: AppMetrics.cardCornerRadius,
            style: .continuous
        )

        return LibraryErrorBannerRow(
            errorKey: messageKey,
            onDismiss: { viewModel.dismissRefreshError() }
        )
        .padding(.horizontal, AppMetrics.screenHorizontalPadding)
        .padding(.vertical, AppMetrics.bezelControlPadding)
        .background(AppColors.backgroundSecondary, in: bannerShape)
        .overlay {
            if colorSchemeContrast == .increased {
                bannerShape
                    .strokeBorder(AppColors.labelSecondary.opacity(0.45), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, AppMetrics.screenHorizontalPadding)
    }

    @ViewBuilder
    private func trackMenuContent(track: Track, isFavorite: Bool) -> some View {
        Button {
            playerCoordinator.insertNext(track)
        } label: {
            Label(
                LocalizedStringKey("action.play_next"),
                systemImage: "text.line.first.and.arrowtriangle.forward"
            )
        }

        Button {
            playerCoordinator.appendToQueue(track)
        } label: {
            Label(
                LocalizedStringKey("action.add_to_queue"),
                systemImage: "text.append"
            )
        }

        Button {
            libraryViewModel.toggleFavorite(track)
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
            trackForPlaylist = track
        } label: {
            Label(
                LocalizedStringKey("action.add_to_playlist"),
                systemImage: "text.badge.plus"
            )
        }
    }
}
