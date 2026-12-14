import Foundation
import SwiftUI

/// Remote YouTube playlist detail screen displaying artwork, adaptive Play/Shuffle controls, and playable tracks.
struct YouTubePlaylistDetailView: View {
    @Bindable var libraryViewModel: LibraryViewModel
    @Bindable var playerCoordinator: PlayerCoordinator

    @State private var viewModel: YouTubePlaylistDetailViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var trackForPlaylist: Track?

    init(
        playlist: MusicPlaylist,
        catalogService: any MusicCatalogService,
        libraryViewModel: LibraryViewModel,
        playerCoordinator: PlayerCoordinator
    ) {
        _libraryViewModel = Bindable(wrappedValue: libraryViewModel)
        _playerCoordinator = Bindable(wrappedValue: playerCoordinator)
        _viewModel = State(
            initialValue: YouTubePlaylistDetailViewModel(
                playlist: playlist,
                catalogService: catalogService
            )
        )
    }

    var body: some View {
        Group {
            switch viewModel.phase {
            case .idle, .loading:
                StateFeedbackView(
                    .loading(messageKey: LocalizedStringKey("youtube_playlist.loading"))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppColors.backgroundPrimary)

            case .failed(let presentation):
                errorFeedbackView(for: presentation)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppColors.backgroundPrimary)

            case .loaded:
                loadedContent
            }
        }
        .navigationTitle(viewModel.playlist.title)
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

    @ViewBuilder
    private var loadedContent: some View {
        let tracks = viewModel.tracks

        if tracks.isEmpty {
            StateFeedbackView(
                .empty(
                    symbol: "music.note.list",
                    titleKey: LocalizedStringKey("youtube_playlist.empty.title"),
                    messageKey: LocalizedStringKey("youtube_playlist.empty.message")
                )
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppColors.backgroundPrimary)
        } else {
            let favoriteIDs = libraryViewModel.favoriteTrackIDs

            List {
                Section {
                    playlistHeader(tracks: tracks)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                }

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
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 8, for: .scrollContent)
        }
    }

    private func playlistHeader(tracks: [Track]) -> some View {
        let trimmedSubtitle = viewModel.playlist.subtitle?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(spacing: AppMetrics.bezelControlPadding) {
            ArtworkImageView(
                url: viewModel.playlist.artworkURL,
                size: 160,
                cornerRadius: AppMetrics.cardCornerRadius,
                placeholderSymbol: "music.note.list"
            )

            VStack(spacing: 4) {
                Text(viewModel.playlist.title)
                    .font(AppTypography.sectionTitle)
                    .foregroundStyle(AppColors.labelPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                if let trimmedSubtitle, !trimmedSubtitle.isEmpty {
                    Text(trimmedSubtitle)
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppColors.labelSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            playbackActions(tracks: tracks)
        }
        .frame(maxWidth: .infinity)
    }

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
