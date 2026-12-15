import SwiftUI

/// Root content view for the Home (`Accueil`) tab presenting personal listening statistics,
/// top played tracks, favorite artists, and recent plays on opaque content surfaces.
struct HomeStatsView: View {
    @Bindable var libraryViewModel: LibraryViewModel
    @Bindable var playerCoordinator: PlayerCoordinator
    let onExploreDiscover: @MainActor () -> Void
    let onSearchArtist: @MainActor (String) -> Void

    @State private var trackForPlaylist: Track?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var stats: ListeningStatsSnapshot {
        ListeningStatsCalculator.build(
            from: libraryViewModel.listeningHistory,
            favoritesCount: libraryViewModel.favorites.count,
            playlistsCount: libraryViewModel.playlists.count,
            localAudioCount: libraryViewModel.importedTracks.count
        )
    }

    private var kpiColumns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible(), spacing: AppMetrics.bezelControlPadding)]
        }
        return [
            GridItem(.flexible(), spacing: AppMetrics.bezelControlPadding),
            GridItem(.flexible(), spacing: AppMetrics.bezelControlPadding)
        ]
    }

    var body: some View {
        let snapshot = stats

        VStack(spacing: 0) {
            FixedTopHeaderView(AppTab.home.localizedTitleKey)

            if snapshot.isEmpty {
                StateFeedbackView(
                    .empty(
                        symbol: "chart.bar.fill",
                        titleKey: LocalizedStringKey("home.stats.empty.title"),
                        messageKey: LocalizedStringKey("home.stats.empty.message"),
                        actionTitleKey: LocalizedStringKey("home.stats.empty.action"),
                        action: { onExploreDiscover() }
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppColors.backgroundPrimary)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        summarySection(snapshot)

                        if !snapshot.topTracks.isEmpty {
                            topTracksSection(snapshot.topTracks)
                        }

                        if !snapshot.topArtists.isEmpty {
                            topArtistsSection(snapshot.topArtists)
                        }

                        if !snapshot.recentItems.isEmpty {
                            recentSection(snapshot.recentItems)
                        }
                    }
                    .padding(.horizontal, AppMetrics.screenHorizontalPadding)
                    .padding(.top, 12)
                    .padding(.bottom, AppMetrics.borderlessControlPadding)
                }
                .background(AppColors.backgroundPrimary)
            }
        }
        .background(AppColors.backgroundPrimary)
        .sheet(item: $trackForPlaylist) { track in
            AddToPlaylistSheet(track: track, viewModel: libraryViewModel)
        }
    }

    // MARK: - KPI Summary Grid

    private func summarySection(_ snapshot: ListeningStatsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: AppMetrics.bezelControlPadding) {
            SectionHeaderView(LocalizedStringKey("home.section.stats"))

            LazyVGrid(columns: kpiColumns, spacing: AppMetrics.bezelControlPadding) {
                statCard(
                    symbolName: "play.circle.fill",
                    valueText: snapshot.totalPlays.formatted(.number),
                    titleKey: LocalizedStringKey("home.stat.total_plays")
                )

                statCard(
                    symbolName: "clock.fill",
                    valueText: ListeningStatsCalculator.formattedDuration(snapshot.estimatedListeningSeconds),
                    titleKey: LocalizedStringKey("home.stat.listening_time")
                )

                statCard(
                    symbolName: "music.mic",
                    valueText: snapshot.uniqueArtistsCount.formatted(.number),
                    titleKey: LocalizedStringKey("home.stat.artists")
                )

                statCard(
                    symbolName: "heart.fill",
                    valueText: snapshot.favoritesCount.formatted(.number),
                    titleKey: LocalizedStringKey("library.favorites.title")
                )
            }
        }
    }

    private func statCard(
        symbolName: String,
        valueText: String,
        titleKey: LocalizedStringKey
    ) -> some View {
        let cardShape = RoundedRectangle(
            cornerRadius: AppMetrics.cardCornerRadius,
            style: .continuous
        )

        return VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbolName)
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppColors.brandAccent)
                .accessibilityHidden(true)

            Text(valueText)
                .font(AppTypography.sectionTitle.monospacedDigit())
                .foregroundStyle(AppColors.labelPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            Text(titleKey)
                .font(AppTypography.rowSubtitle)
                .foregroundStyle(AppColors.labelSecondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(AppMetrics.bezelControlPadding)
        .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
        .background(AppColors.backgroundSecondary, in: cardShape)
        .overlay {
            if colorSchemeContrast == .increased {
                cardShape
                    .strokeBorder(AppColors.labelSecondary.opacity(0.45), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Top Tracks

    private func topTracksSection(_ items: [ListeningHistoryItem]) -> some View {
        let tracks = items.map(\.track)
        let favoriteIDs = libraryViewModel.favoriteTrackIDs
        let cardShape = RoundedRectangle(
            cornerRadius: AppMetrics.cardCornerRadius,
            style: .continuous
        )

        return VStack(alignment: .leading, spacing: AppMetrics.bezelControlPadding) {
            SectionHeaderView(
                LocalizedStringKey("home.section.top_tracks"),
                actionTitleKey: LocalizedStringKey("discover.action.play_all"),
                action: {
                    playerCoordinator.playInOrder(tracks: tracks)
                }
            )

            LazyVStack(spacing: 0) {
                ForEach(items) { item in
                    let isFavorite = favoriteIDs.contains(item.track.id)

                    VStack(alignment: .leading, spacing: 4) {
                        TrackRowView(
                            track: item.track,
                            isFavorite: isFavorite,
                            onTap: {
                                let startIndex = tracks.firstIndex(where: { $0.id == item.track.id }) ?? 0
                                playerCoordinator.play(tracks: tracks, startingAt: startIndex)
                            }
                        ) {
                            trackMenuContent(track: item.track, isFavorite: isFavorite)
                        }

                        Text(
                            String(
                                format: String(localized: "home.plays_count_format"),
                                Int64(item.playCount)
                            )
                        )
                        .font(AppTypography.metadataMonospaced)
                        .foregroundStyle(AppColors.labelSecondary)
                        .padding(
                            .leading,
                            dynamicTypeSize.isAccessibilitySize ? 0 : 68
                        )
                    }
                    .padding(.horizontal, AppMetrics.bezelControlPadding)
                    .padding(.vertical, 8)

                    if item.id != items.last?.id {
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
    }

    // MARK: - Top Artists

    private func topArtistsSection(_ artists: [ArtistListeningStat]) -> some View {
        let cardShape = RoundedRectangle(
            cornerRadius: AppMetrics.cardCornerRadius,
            style: .continuous
        )

        return VStack(alignment: .leading, spacing: AppMetrics.bezelControlPadding) {
            SectionHeaderView(LocalizedStringKey("home.section.top_artists"))

            LazyVStack(spacing: 0) {
                ForEach(artists) { artist in
                    Button {
                        onSearchArtist(artist.artistName)
                    } label: {
                        HStack(spacing: AppMetrics.bezelControlPadding) {
                            ArtworkImageView(
                                url: artist.sampleArtworkURL,
                                size: 48,
                                cornerRadius: 24,
                                placeholderSymbol: "person.crop.circle.fill"
                            )

                            VStack(alignment: .leading, spacing: 2) {
                                Text(artist.artistName)
                                    .font(AppTypography.rowTitle)
                                    .foregroundStyle(AppColors.labelPrimary)
                                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                                    .multilineTextAlignment(.leading)

                                Text(
                                    String(
                                        format: String(localized: "home.plays_count_format"),
                                        Int64(artist.totalPlays)
                                    )
                                )
                                .font(AppTypography.metadataMonospaced)
                                .foregroundStyle(AppColors.labelSecondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(AppColors.labelSecondary)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, AppMetrics.bezelControlPadding)
                        .padding(.vertical, 10)
                        .frame(
                            maxWidth: .infinity,
                            minHeight: AppMetrics.minTouchTarget,
                            alignment: .leading
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)

                    if artist.id != artists.last?.id {
                        Divider()
                            .padding(
                                .leading,
                                dynamicTypeSize.isAccessibilitySize
                                    ? AppMetrics.bezelControlPadding
                                    : 72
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
    }

    // MARK: - Recent Plays

    private func recentSection(_ items: [ListeningHistoryItem]) -> some View {
        let tracks = items.map(\.track)
        let favoriteIDs = libraryViewModel.favoriteTrackIDs
        let cardShape = RoundedRectangle(
            cornerRadius: AppMetrics.cardCornerRadius,
            style: .continuous
        )

        return VStack(alignment: .leading, spacing: AppMetrics.bezelControlPadding) {
            SectionHeaderView(LocalizedStringKey("home.section.recent"))

            LazyVStack(spacing: 0) {
                ForEach(items) { item in
                    let isFavorite = favoriteIDs.contains(item.track.id)

                    TrackRowView(
                        track: item.track,
                        isFavorite: isFavorite,
                        onTap: {
                            let startIndex = tracks.firstIndex(where: { $0.id == item.track.id }) ?? 0
                            playerCoordinator.play(tracks: tracks, startingAt: startIndex)
                        }
                    ) {
                        trackMenuContent(track: item.track, isFavorite: isFavorite)
                    }
                    .padding(.horizontal, AppMetrics.bezelControlPadding)
                    .padding(.vertical, 8)

                    if item.id != items.last?.id {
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
