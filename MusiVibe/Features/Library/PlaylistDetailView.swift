import Foundation
import SwiftUI

/// Ordered track list view for a single local playlist with drag reordering, swipe deletion, and rename/delete actions.
struct PlaylistDetailView: View {
    let playlistID: UUID
    @Bindable var viewModel: LibraryViewModel

    @Environment(\.dismiss) private var dismiss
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
                        ForEach(tracks) { track in
                            let isFavorite = favoriteIDs.contains(track.id)

                            TrackRowView(track: track, isFavorite: isFavorite) {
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
            }
        }
        .navigationTitle(detail?.name ?? "")
        .navigationBarTitleDisplayMode(.large)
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
}
