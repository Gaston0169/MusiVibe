import Foundation
import SwiftUI

/// Artist detail screen featuring an edge-to-edge `.backgroundExtensionEffect()` hero banner,
/// adaptive Play/Shuffle controls, top tracks, playlists, and an expandable biography.
struct ArtistDetailView: View {
    private let catalogService: any MusicCatalogService
    @Bindable var libraryViewModel: LibraryViewModel
    @Bindable var playerCoordinator: PlayerCoordinator

    @State private var viewModel: ArtistDetailViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.locale) private var locale
    @State private var isBioExpanded = false
    @State private var trackForPlaylist: Track?

    init(
        artist: Artist,
        catalogService: any MusicCatalogService,
        libraryViewModel: LibraryViewModel,
        playerCoordinator: PlayerCoordinator
    ) {
        self.catalogService = catalogService
        _libraryViewModel = Bindable(wrappedValue: libraryViewModel)
        _playerCoordinator = Bindable(wrappedValue: playerCoordinator)
        _viewModel = State(
            initialValue: ArtistDetailViewModel(
                channelID: artist.id,
                initialArtist: artist,
                catalogService: catalogService
            )
        )
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                artistHeroHeader

                switch viewModel.phase {
                case .idle, .loading:
                    StateFeedbackView(
                        .loading(messageKey: LocalizedStringKey("artist.loading"))
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, AppMetrics.borderlessControlPadding)

                case .failed(let presentation):
                    errorFeedbackView(for: presentation)
                        .frame(maxWidth: .infinity)

                case .loaded:
                    loadedContent
                }
            }
            .padding(.bottom, AppMetrics.borderlessControlPadding)
        }
        .background(AppColors.backgroundPrimary)
        .navigationTitle(viewModel.displayedArtist.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            viewModel.loadIfNeeded()
        }
        .sheet(item: $trackForPlaylist) { track in
            AddToPlaylistSheet(track: track, viewModel: libraryViewModel)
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

    // MARK: - Hero Header

    private var artistHeroHeader: some View {
        let artist = viewModel.displayedArtist

        return VStack(spacing: AppMetrics.bezelControlPadding) {
            heroBannerMedia(artist: artist)

            VStack(spacing: 8) {
                ArtworkImageView(
                    url: artist.avatarURL,
                    size: 88,
                    cornerRadius: 44,
                    placeholderSymbol: "person.crop.circle.fill"
                )
                .overlay {
                    Circle()
                        .strokeBorder(AppColors.backgroundPrimary, lineWidth: 3)
                        .allowsHitTesting(false)
                }
                .padding(.top, -52)

                Text(artist.name)
                    .font(AppTypography.sectionTitle)
                    .foregroundStyle(AppColors.labelPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                if let formattedCount = ArtistDetailViewModel.formattedSubscriberCount(
                    artist.subscriberCount,
                    locale: locale
                ) {
                    subscriberCountView(formattedCount: formattedCount)
                }
            }
            .padding(.horizontal, AppMetrics.screenHorizontalPadding)
        }
    }

    private func heroBannerMedia(artist: Artist) -> some View {
        let bannerCandidate = artist.bannerURL ?? artist.avatarURL

        return AppColors.backgroundSecondary
            .frame(maxWidth: .infinity)
            .frame(height: 180)
            .overlay {
                if let validatedURL = ArtworkURLResolver.validatedURL(from: bannerCandidate) {
                    AsyncImage(url: validatedURL) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .scaledToFill()
                        case .empty, .failure:
                            EmptyView()
                        @unknown default:
                            EmptyView()
                        }
                    }
                }
            }
            .clipped()
            .overlay(alignment: .bottom) {
                LinearGradient(
                    colors: [
                        .clear,
                        AppColors.backgroundPrimary.opacity(0.65),
                        AppColors.backgroundPrimary
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 96)
                .allowsHitTesting(false)
            }
            .backgroundExtensionEffect()
            .accessibilityHidden(true)
    }

    private func subscriberCountView(formattedCount: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 2) {
                    subscriberCountLabels(formattedCount: formattedCount)
                }
            } else {
                HStack(spacing: 4) {
                    subscriberCountLabels(formattedCount: formattedCount)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func subscriberCountLabels(formattedCount: String) -> some View {
        Text(formattedCount)
            .font(AppTypography.metadataMonospaced)
            .foregroundStyle(AppColors.labelSecondary)

        Text(LocalizedStringKey("artist.subscribers_suffix"))
            .font(AppTypography.rowSubtitle)
            .foregroundStyle(AppColors.labelSecondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Loaded Sections

    private var loadedContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            topTracksSection

            if !viewModel.playlists.isEmpty {
                playlistsSection
            }

            if viewModel.hasBio {
                bioSection
            }
        }
        .padding(.horizontal, AppMetrics.screenHorizontalPadding)
    }

    @ViewBuilder
    private var topTracksSection: some View {
        let tracks = viewModel.topTracks

        if tracks.isEmpty {
            StateFeedbackView(
                .empty(
                    symbol: "music.note",
                    titleKey: LocalizedStringKey("artist.top_tracks.empty.title"),
                    messageKey: LocalizedStringKey("artist.top_tracks.empty.message")
                )
            )
            .frame(maxWidth: .infinity)
        } else {
            let favoriteIDs = libraryViewModel.favoriteTrackIDs

            VStack(alignment: .leading, spacing: AppMetrics.bezelControlPadding) {
                playbackActions(tracks: tracks)

                SectionHeaderView(LocalizedStringKey("artist.top_tracks.title"))

                LazyVStack(spacing: 0) {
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
                        .padding(.horizontal, AppMetrics.bezelControlPadding)
                        .padding(.vertical, 8)

                        if index < tracks.count - 1 {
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
                .background(
                    AppColors.backgroundSecondary,
                    in: RoundedRectangle(
                        cornerRadius: AppMetrics.cardCornerRadius,
                        style: .continuous
                    )
                )
                .overlay {
                    if colorSchemeContrast == .increased {
                        RoundedRectangle(
                            cornerRadius: AppMetrics.cardCornerRadius,
                            style: .continuous
                        )
                        .strokeBorder(AppColors.labelSecondary.opacity(0.45), lineWidth: 1)
                        .allowsHitTesting(false)
                    }
                }
            }
        }
    }

    private var playlistsSection: some View {
        let playlists = viewModel.playlists

        return VStack(alignment: .leading, spacing: AppMetrics.bezelControlPadding) {
            SectionHeaderView(LocalizedStringKey("artist.playlists.title"))

            LazyVStack(spacing: 0) {
                ForEach(Array(playlists.enumerated()), id: \.offset) { index, playlist in
                    NavigationLink {
                        YouTubePlaylistDetailView(
                            playlist: playlist,
                            catalogService: catalogService,
                            libraryViewModel: libraryViewModel,
                            playerCoordinator: playerCoordinator
                        )
                    } label: {
                        ArtistPlaylistRowView(playlist: playlist)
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

                    if index < playlists.count - 1 {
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
            .background(
                AppColors.backgroundSecondary,
                in: RoundedRectangle(
                    cornerRadius: AppMetrics.cardCornerRadius,
                    style: .continuous
                )
            )
            .overlay {
                if colorSchemeContrast == .increased {
                    RoundedRectangle(
                        cornerRadius: AppMetrics.cardCornerRadius,
                        style: .continuous
                    )
                    .strokeBorder(AppColors.labelSecondary.opacity(0.45), lineWidth: 1)
                    .allowsHitTesting(false)
                }
            }
        }
    }

    private var bioSection: some View {
        let trimmedBio = viewModel.displayedArtist.description
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: AppMetrics.bezelControlPadding) {
            SectionHeaderView(LocalizedStringKey("artist.about.title"))

            VStack(alignment: .leading, spacing: 8) {
                Text(trimmedBio)
                    .font(AppTypography.rowBody)
                    .foregroundStyle(AppColors.labelPrimary)
                    .lineLimit(isBioExpanded ? nil : 4)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
                        isBioExpanded.toggle()
                    }
                } label: {
                    Text(
                        LocalizedStringKey(
                            isBioExpanded ? "artist.about.less" : "artist.about.more"
                        )
                    )
                    .font(AppTypography.rowSubtitle.weight(.semibold))
                    .foregroundStyle(AppColors.brandAccent)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(
                        minWidth: AppMetrics.minTouchTarget,
                        minHeight: AppMetrics.minTouchTarget,
                        alignment: .leading
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(AppMetrics.screenHorizontalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                AppColors.backgroundSecondary,
                in: RoundedRectangle(
                    cornerRadius: AppMetrics.cardCornerRadius,
                    style: .continuous
                )
            )
            .overlay {
                if colorSchemeContrast == .increased {
                    RoundedRectangle(
                        cornerRadius: AppMetrics.cardCornerRadius,
                        style: .continuous
                    )
                    .strokeBorder(AppColors.labelSecondary.opacity(0.45), lineWidth: 1)
                    .allowsHitTesting(false)
                }
            }
        }
    }

    // MARK: - Playback Controls & Menus

    @ViewBuilder
    private func playbackActions(tracks: [Track]) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: AppMetrics.bezelControlPadding) {
                playAllButton(tracks: tracks)
                shuffleAllButton(tracks: tracks)
            }
        } else {
            HStack(spacing: AppMetrics.bezelControlPadding) {
                playAllButton(tracks: tracks)
                shuffleAllButton(tracks: tracks)
            }
        }
    }

    private func playAllButton(tracks: [Track]) -> some View {
        Button {
            playerCoordinator.playInOrder(tracks: tracks)
        } label: {
            Label(LocalizedStringKey("player.play"), systemImage: "play.fill")
                .font(AppTypography.rowTitle)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(
                    minWidth: AppMetrics.minTouchTarget,
                    maxWidth: .infinity,
                    minHeight: AppMetrics.minTouchTarget
                )
        }
        .buttonStyle(.borderedProminent)
        .tint(AppColors.primaryActionFill)
    }

    private func shuffleAllButton(tracks: [Track]) -> some View {
        Button {
            playerCoordinator.playShuffled(tracks: tracks)
        } label: {
            Label(LocalizedStringKey("player.shuffle"), systemImage: "shuffle")
                .font(AppTypography.rowTitle)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(
                    minWidth: AppMetrics.minTouchTarget,
                    maxWidth: .infinity,
                    minHeight: AppMetrics.minTouchTarget
                )
        }
        .buttonStyle(.bordered)
        .tint(AppColors.brandAccent)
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

private struct ArtistPlaylistRowView: View {
    let playlist: MusicPlaylist

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let trimmedSubtitle = playlist.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines)

        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: AppMetrics.bezelControlPadding) {
                        ArtworkImageView(
                            url: playlist.artworkURL,
                            size: 64,
                            cornerRadius: 8,
                            placeholderSymbol: "music.note.list"
                        )
                        Spacer(minLength: AppMetrics.bezelControlPadding)
                        disclosureChevron
                    }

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

                    disclosureChevron
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var disclosureChevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(AppColors.labelSecondary)
            .accessibilityHidden(true)
    }
}
