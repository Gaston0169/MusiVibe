import Foundation
import SwiftUI

/// Root content view for the unified Music search tab with native `.searchable` and `.searchScopes`,
/// local history suggestions, zero-unit scope projection, pagination, and full playback wiring.
struct MusicSearchView: View {
    @Bindable var viewModel: MusicSearchViewModel
    @Bindable var libraryViewModel: LibraryViewModel
    @Bindable var playerCoordinator: PlayerCoordinator
    let catalogService: any MusicCatalogService

    @State private var trackForPlaylist: Track?
    @State private var isShowingClearHistoryConfirmation = false
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.supportsAudiusSearch {
                providerPickerHeader
            }

            contentBody
        }
        .background(AppColors.backgroundPrimary)
        .searchable(
            text: $viewModel.queryText,
            isPresented: $viewModel.isSearchPresented,
            prompt: LocalizedStringKey("search.prompt")
        )
        .searchScopes($viewModel.selectedScope) {
            if viewModel.selectedProvider == .youTube {
                ForEach(SearchScope.allCases) { scope in
                    Text(LocalizedStringKey(scope.localizedTitleKey))
                        .tag(scope)
                }
            }
        }
        .onSubmit(of: .search) {
            viewModel.submitSearch()
        }
        .onChange(of: viewModel.queryText) { _, _ in
            viewModel.onQueryTextChanged()
        }
        .onChange(of: viewModel.isSearchPresented) { _, isPresented in
            if !isPresented {
                viewModel.dismissInlineValidation()
            }
        }
        .task {
            viewModel.loadSearchHistory()
        }
        .sheet(item: $trackForPlaylist) { track in
            AddToPlaylistSheet(track: track, viewModel: libraryViewModel)
        }
        .confirmationDialog(
            LocalizedStringKey("search.history.clear.confirm_title"),
            isPresented: $isShowingClearHistoryConfirmation,
            titleVisibility: .visible
        ) {
            Button(LocalizedStringKey("action.clear"), role: .destructive) {
                viewModel.clearSearchHistory()
            }
            Button(LocalizedStringKey("action.cancel"), role: .cancel) {}
        } message: {
            Text(LocalizedStringKey("search.history.clear.confirm_message"))
        }
    }

    private var providerPickerHeader: some View {
        Picker(
            LocalizedStringKey("search.provider.label"),
            selection: $viewModel.selectedProvider
        ) {
            ForEach(MusicSearchProvider.allCases) { provider in
                Text(LocalizedStringKey(provider.localizedTitleKey))
                    .tag(provider)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, AppMetrics.screenHorizontalPadding)
        .padding(.vertical, 8)
        .background(AppColors.backgroundPrimary)
    }

    // MARK: - Content Routing

    @ViewBuilder
    private var contentBody: some View {
        switch viewModel.phase {
        case .loading:
            StateFeedbackView(
                .loading(messageKey: LocalizedStringKey("search.loading"))
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppColors.backgroundPrimary)

        case .idle:
            if viewModel.isShowingSuggestions {
                suggestionsContent
            } else {
                recentSearchesContent
            }

        case .failed(let presentation):
            if viewModel.isShowingSuggestions {
                suggestionsContent
            } else {
                VStack(spacing: 0) {
                    if let validationKey = viewModel.inlineValidationKey {
                        standaloneValidationBanner(messageKey: validationKey)
                    }

                    errorFeedbackView(for: presentation)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppColors.backgroundPrimary)
            }

        case .loaded:
            if viewModel.isShowingSuggestions {
                suggestionsContent
            } else {
                resultsContent
            }
        }
    }

    @ViewBuilder
    private func errorFeedbackView(for presentation: ErrorPresentation) -> some View {
        if presentation.isRetryable {
            StateFeedbackView(
                .error(
                    titleKey: LocalizedStringKey(presentation.titleKey),
                    messageKey: LocalizedStringKey(presentation.messageKey),
                    retryTitleKey: LocalizedStringKey("action.retry"),
                    onRetry: { viewModel.retry() }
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

    // MARK: - Suggestions & Recent Searches

    @ViewBuilder
    private var suggestionsContent: some View {
        if viewModel.filteredSuggestions.isEmpty {
            VStack(spacing: 0) {
                if let validationKey = viewModel.inlineValidationKey {
                    standaloneValidationBanner(messageKey: validationKey)
                }

                StateFeedbackView(
                    .empty(
                        symbol: "magnifyingglass",
                        titleKey: LocalizedStringKey("state.music.empty.title"),
                        messageKey: LocalizedStringKey("state.music.empty.message")
                    )
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppColors.backgroundPrimary)
        } else {
            List {
                if let validationKey = viewModel.inlineValidationKey {
                    Section {
                        LibraryErrorBannerRow(
                            errorKey: validationKey,
                            onDismiss: { viewModel.dismissInlineValidation() }
                        )
                    }
                }

                Section {
                    ForEach(viewModel.filteredSuggestions) { item in
                        Button {
                            viewModel.selectSuggestion(item)
                        } label: {
                            SearchQueryRowView(
                                symbolName: "magnifyingglass",
                                query: item.displayQuery
                            )
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    SectionHeaderView(LocalizedStringKey("search.suggestions.title"))
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 8, for: .scrollContent)
        }
    }

    @ViewBuilder
    private var recentSearchesContent: some View {
        if viewModel.recentSearches.isEmpty {
            VStack(spacing: 0) {
                if let validationKey = viewModel.inlineValidationKey {
                    standaloneValidationBanner(messageKey: validationKey)
                }

                StateFeedbackView(
                    .empty(
                        symbol: AppTab.music.symbolName,
                        titleKey: LocalizedStringKey("state.music.empty.title"),
                        messageKey: LocalizedStringKey("state.music.empty.message")
                    )
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppColors.backgroundPrimary)
        } else {
            List {
                if let validationKey = viewModel.inlineValidationKey {
                    Section {
                        LibraryErrorBannerRow(
                            errorKey: validationKey,
                            onDismiss: { viewModel.dismissInlineValidation() }
                        )
                    }
                }

                Section {
                    ForEach(viewModel.recentSearches) { item in
                        Button {
                            viewModel.selectSuggestion(item)
                        } label: {
                            SearchQueryRowView(
                                symbolName: "clock.arrow.circlepath",
                                query: item.displayQuery
                            )
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                viewModel.removeSearchHistoryItem(item)
                            } label: {
                                Label(
                                    LocalizedStringKey("action.delete"),
                                    systemImage: "trash"
                                )
                            }
                        }
                    }
                } header: {
                    SectionHeaderView(
                        LocalizedStringKey("search.history.title"),
                        actionTitleKey: LocalizedStringKey("action.clear"),
                        action: { isShowingClearHistoryConfirmation = true }
                    )
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 8, for: .scrollContent)
        }
    }

    // MARK: - Search Results

    @ViewBuilder
    private var resultsContent: some View {
        if !viewModel.hasDisplayedResults {
            VStack(spacing: 0) {
                if let validationKey = viewModel.inlineValidationKey {
                    standaloneValidationBanner(messageKey: validationKey)
                }

                if viewModel.canRunTargetedScopeSearch {
                    StateFeedbackView(
                        .empty(
                            symbol: "magnifyingglass",
                            titleKey: LocalizedStringKey("search.empty.title"),
                            messageKey: LocalizedStringKey("search.empty.message"),
                            actionTitleKey: LocalizedStringKey("search.empty.scoped_action"),
                            action: { viewModel.searchCurrentScopeTargeted() }
                        )
                    )
                } else {
                    StateFeedbackView(
                        .empty(
                            symbol: "magnifyingglass",
                            titleKey: LocalizedStringKey("search.empty.title"),
                            messageKey: LocalizedStringKey("search.empty.message")
                        )
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppColors.backgroundPrimary)
        } else {
            let favoriteIDs = libraryViewModel.favoriteTrackIDs
            let tracks = viewModel.displayedTracks
            let artists = viewModel.displayedArtists
            let playlists = viewModel.displayedPlaylists

            List {
                if let validationKey = viewModel.inlineValidationKey {
                    Section {
                        LibraryErrorBannerRow(
                            errorKey: validationKey,
                            onDismiss: { viewModel.dismissInlineValidation() }
                        )
                    }
                }

                if let topResult = viewModel.topResult {
                    Section {
                        topResultRow(
                            topResult,
                            tracks: tracks,
                            favoriteIDs: favoriteIDs
                        )
                    } header: {
                        SectionHeaderView(LocalizedStringKey("search.section.top_result"))
                    }
                }

                if !tracks.isEmpty {
                    Section {
                        ForEach(Array(tracks.enumerated()), id: \.offset) { index, track in
                            let isFavorite = favoriteIDs.contains(track.id)

                            TrackRowView(
                                track: track,
                                isFavorite: isFavorite,
                                onTap: {
                                    playerCoordinator.play(tracks: tracks, startingAt: index)
                                }
                            ) {
                                trackMenuContent(track: track, isFavorite: isFavorite)
                            }
                        }
                    } header: {
                        SectionHeaderView(LocalizedStringKey("search.section.tracks"))
                    }
                }

                if !artists.isEmpty {
                    Section {
                        ForEach(Array(artists.enumerated()), id: \.offset) { _, artist in
                            NavigationLink {
                                ArtistDetailView(
                                    artist: artist,
                                    catalogService: catalogService,
                                    libraryViewModel: libraryViewModel,
                                    playerCoordinator: playerCoordinator
                                )
                            } label: {
                                SearchArtistRowView(
                                    artist: artist,
                                    avatarSize: 56,
                                    showSubtitle: false
                                )
                            }
                        }
                    } header: {
                        SectionHeaderView(LocalizedStringKey("search.section.artists"))
                    }
                }

                if !playlists.isEmpty {
                    Section {
                        ForEach(Array(playlists.enumerated()), id: \.offset) { _, playlist in
                            NavigationLink {
                                YouTubePlaylistDetailView(
                                    playlist: playlist,
                                    catalogService: catalogService,
                                    libraryViewModel: libraryViewModel,
                                    playerCoordinator: playerCoordinator
                                )
                            } label: {
                                SearchPlaylistRowView(playlist: playlist)
                            }
                        }
                    } header: {
                        SectionHeaderView(LocalizedStringKey("search.section.playlists"))
                    }
                }

                if viewModel.paginationErrorKey != nil || viewModel.canLoadMore || viewModel.isLoadingMore {
                    Section {
                        if let paginationErrorKey = viewModel.paginationErrorKey {
                            LibraryErrorBannerRow(
                                errorKey: paginationErrorKey,
                                onDismiss: { viewModel.dismissPaginationError() }
                            )
                        }

                        if viewModel.isLoadingMore {
                            ProgressView()
                                .frame(
                                    maxWidth: .infinity,
                                    minHeight: AppMetrics.minTouchTarget,
                                    alignment: .center
                                )
                        } else if viewModel.canLoadMore {
                            Button {
                                viewModel.loadMore()
                            } label: {
                                Text(LocalizedStringKey("search.load_more"))
                                    .font(AppTypography.rowTitle)
                                    .foregroundStyle(AppColors.brandAccent)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(
                                        minWidth: AppMetrics.minTouchTarget,
                                        maxWidth: .infinity,
                                        minHeight: AppMetrics.minTouchTarget
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 8, for: .scrollContent)
        }
    }

    @ViewBuilder
    private func topResultRow(
        _ topResult: SearchTopResult,
        tracks: [Track],
        favoriteIDs: Set<String>
    ) -> some View {
        switch topResult {
        case .artist(let artist):
            NavigationLink {
                ArtistDetailView(
                    artist: artist,
                    catalogService: catalogService,
                    libraryViewModel: libraryViewModel,
                    playerCoordinator: playerCoordinator
                )
            } label: {
                SearchArtistRowView(
                    artist: artist,
                    avatarSize: 64,
                    showSubtitle: true
                )
            }

        case .track(let track):
            let isFavorite = favoriteIDs.contains(track.id)
            let queueTracks = tracks.isEmpty ? [track] : tracks
            let startIndex = tracks.firstIndex(where: { $0.id == track.id }) ?? 0

            TrackRowView(
                track: track,
                isFavorite: isFavorite,
                onTap: {
                    playerCoordinator.play(tracks: queueTracks, startingAt: startIndex)
                }
            ) {
                trackMenuContent(track: track, isFavorite: isFavorite)
            }
        }
    }

    private func standaloneValidationBanner(messageKey: String) -> some View {
        let bannerShape = RoundedRectangle(
            cornerRadius: AppMetrics.cardCornerRadius,
            style: .continuous
        )

        return LibraryErrorBannerRow(
            errorKey: messageKey,
            onDismiss: { viewModel.dismissInlineValidation() }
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
        .padding(.top, AppMetrics.bezelControlPadding)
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

private struct SearchQueryRowView: View {
    let symbolName: String
    let query: String

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(
            alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center,
            spacing: AppMetrics.bezelControlPadding
        ) {
            Image(systemName: symbolName)
                .font(AppTypography.rowSubtitle)
                .foregroundStyle(AppColors.labelSecondary)
                .accessibilityHidden(true)

            Text(query)
                .font(AppTypography.rowBody)
                .foregroundStyle(AppColors.labelPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: AppMetrics.minTouchTarget, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct SearchArtistRowView: View {
    let artist: Artist
    let avatarSize: CGFloat
    let showSubtitle: Bool

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let trimmedDescription = artist.description.trimmingCharacters(in: .whitespacesAndNewlines)

        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    ArtworkImageView(
                        url: artist.avatarURL,
                        size: max(avatarSize, 64),
                        cornerRadius: max(avatarSize, 64) / 2,
                        placeholderSymbol: "person.crop.circle.fill"
                    )

                    Text(artist.name)
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AppColors.labelPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if showSubtitle, !trimmedDescription.isEmpty {
                        Text(trimmedDescription)
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppColors.labelSecondary)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: AppMetrics.minTouchTarget, alignment: .leading)
            } else {
                HStack(spacing: AppMetrics.bezelControlPadding) {
                    ArtworkImageView(
                        url: artist.avatarURL,
                        size: avatarSize,
                        cornerRadius: avatarSize / 2,
                        placeholderSymbol: "person.crop.circle.fill"
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(artist.name)
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppColors.labelPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if showSubtitle, !trimmedDescription.isEmpty {
                            Text(trimmedDescription)
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppColors.labelSecondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: AppMetrics.minTouchTarget)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct SearchPlaylistRowView: View {
    let playlist: MusicPlaylist

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let trimmedSubtitle = playlist.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines)

        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    ArtworkImageView(
                        url: playlist.artworkURL,
                        size: 64,
                        cornerRadius: 8,
                        placeholderSymbol: "music.note.list"
                    )

                    Text(playlist.title)
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AppColors.labelPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if let trimmedSubtitle, !trimmedSubtitle.isEmpty {
                        Text(trimmedSubtitle)
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppColors.labelSecondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if playlist.trackCount > 0 {
                        Text(playlist.trackCount, format: .number)
                            .font(AppTypography.metadataMonospaced)
                            .foregroundStyle(AppColors.labelSecondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: AppMetrics.minTouchTarget, alignment: .leading)
            } else {
                HStack(spacing: AppMetrics.bezelControlPadding) {
                    ArtworkImageView(
                        url: playlist.artworkURL,
                        size: 56,
                        cornerRadius: 8,
                        placeholderSymbol: "music.note.list"
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(playlist.title)
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppColors.labelPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if let trimmedSubtitle, !trimmedSubtitle.isEmpty {
                            Text(trimmedSubtitle)
                                .font(AppTypography.rowSubtitle)
                                .foregroundStyle(AppColors.labelSecondary)
                                .lineLimit(1)
                        }

                        if playlist.trackCount > 0 {
                            Text(playlist.trackCount, format: .number)
                                .font(AppTypography.metadataMonospaced)
                                .foregroundStyle(AppColors.labelSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: AppMetrics.minTouchTarget)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
