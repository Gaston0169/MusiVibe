import Foundation
import SwiftUI

/// Ordered track list view for a single local playlist with drag reordering, swipe deletion, and rename/delete actions.
struct PlaylistDetailView: View {
    let playlistID: UUID
    @Bindable var viewModel: LibraryViewModel
    @Bindable var playerCoordinator: PlayerCoordinator

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.editMode) private var editMode
    @State private var activeSheet: DetailSheet?
    @State private var isShowingDeleteConfirmation = false

    private enum DetailSheet: Identifiable {
        case rename(currentName: String)
        case addToPlaylist(Track)

        var id: String {
            switch self {
            case .rename:
                "rename"
            case .addToPlaylist(let track):
                "add-\(track.id)"
            }
        }
    }

    var body: some View {
        let detail = viewModel.playlistDetail(id: playlistID)
        let tracks = detail?.tracks ?? []
        let favoriteIDs = viewModel.favoriteTrackIDs

        Group {
            if tracks.isEmpty {
                VStack(spacing: 0) {
                    if let errorKey = viewModel.errorMessageKey {
                        LibraryErrorBannerRow(
                            errorKey: errorKey,
                            onDismiss: { viewModel.dismissError() }
                        )
                        .padding(.horizontal, AppMetrics.screenHorizontalPadding)
                        .padding(.top, AppMetrics.bezelControlPadding)
                    }

                    StateFeedbackView(
                        .empty(
                            symbol: "music.note.list",
                            titleKey: LocalizedStringKey("playlist.detail.empty.title"),
                            messageKey: LocalizedStringKey("playlist.detail.empty.message")
                        )
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppColors.backgroundPrimary)
            } else {
                List {
                    if let errorKey = viewModel.errorMessageKey {
                        Section {
                            LibraryErrorBannerRow(
                                errorKey: errorKey,
                                onDismiss: { viewModel.dismissError() }
                            )
                        }
                    }

                    Section {
                        playlistPlaybackActions(tracks: tracks)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    }

                    Section {
                        ForEach(tracks) { track in
                            let isFavorite = favoriteIDs.contains(track.id)

                            TrackRowView(
                                track: track,
                                isFavorite: isFavorite,
                                onTap: {
                                    let startIndex = tracks.firstIndex(where: { $0.id == track.id }) ?? 0
                                    playerCoordinator.play(tracks: tracks, startingAt: startIndex)
                                }
                            ) {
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
                                    viewModel.toggleFavorite(track)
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
                                    activeSheet = .addToPlaylist(track)
                                } label: {
                                    Label(
                                        LocalizedStringKey("action.add_to_playlist"),
                                        systemImage: "text.badge.plus"
                                    )
                                }

                                Button(role: .destructive) {
                                    viewModel.removeTrack(
                                        trackID: track.id,
                                        fromPlaylist: playlistID
                                    )
                                } label: {
                                    Label(
                                        LocalizedStringKey("action.remove_from_playlist"),
                                        systemImage: "minus.circle"
                                    )
                                }
                            }
                        }
                        .onMove { fromOffsets, toOffset in
                            viewModel.moveTracks(
                                inPlaylist: playlistID,
                                fromOffsets: fromOffsets,
                                toOffset: toOffset
                            )
                        }
                        .onDelete { offsets in
                            let tracksToRemove = offsets.compactMap { index in
                                tracks.indices.contains(index) ? tracks[index] : nil
                            }
                            for track in tracksToRemove {
                                viewModel.removeTrack(
                                    trackID: track.id,
                                    fromPlaylist: playlistID
                                )
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .contentMargins(.top, 8, for: .scrollContent)
            }
        }
        .navigationTitle(detail?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: detail?.tracks.isEmpty ?? true) { _, isEmpty in
            if isEmpty {
                editMode?.wrappedValue = .inactive
            }
        }
        .toolbar {
            if let detail {
                if !tracks.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        EditButton()
                    }

                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            activeSheet = .rename(currentName: detail.name)
                        } label: {
                            Label(
                                LocalizedStringKey("action.rename"),
                                systemImage: "pencil"
                            )
                        }

                        Button(role: .destructive) {
                            isShowingDeleteConfirmation = true
                        } label: {
                            Label(
                                LocalizedStringKey("action.delete"),
                                systemImage: "trash"
                            )
                        }
                    } label: {
                        Label(
                            LocalizedStringKey("action.more"),
                            systemImage: "ellipsis"
                        )
                    }
                }
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .rename(let currentName):
                PlaylistNameEditorSheet(
                    titleKey: LocalizedStringKey("playlist.rename.title"),
                    confirmTitleKey: LocalizedStringKey("action.save"),
                    initialName: currentName
                ) { newName in
                    viewModel.renamePlaylist(id: playlistID, newName: newName)
                }
            case .addToPlaylist(let track):
                AddToPlaylistSheet(track: track, viewModel: viewModel)
            }
        }
        .confirmationDialog(
            LocalizedStringKey("playlist.delete.confirm_title"),
            isPresented: $isShowingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button(LocalizedStringKey("action.delete"), role: .destructive) {
                viewModel.deletePlaylist(id: playlistID)
                dismiss()
            }
            Button(LocalizedStringKey("action.cancel"), role: .cancel) {}
        } message: {
            Text(LocalizedStringKey("playlist.delete.confirm_message"))
        }
    }

    @ViewBuilder
    private func playlistPlaybackActions(tracks: [Track]) -> some View {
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
}
