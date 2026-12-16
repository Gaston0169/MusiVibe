import SwiftUI
import UniformTypeIdentifiers

/// Destination list displaying locally imported audio files with offline/Lock Screen playback, import, and deletion.
struct LocalAudioListView: View {
    @Bindable var viewModel: LibraryViewModel
    @Bindable var playerCoordinator: PlayerCoordinator

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var trackForPlaylist: Track?
    @State private var trackPendingDeletion: Track?
    @State private var isShowingDeleteConfirmation = false
    @State private var isShowingAudioImporter = false
    @State private var isShowingDirectStreamSheet = false

    var body: some View {
        let favoriteIDs = viewModel.favoriteTrackIDs
        let tracks = viewModel.filteredImportedTracks

        Group {
            if viewModel.isImportingAudio && viewModel.importedTracks.isEmpty {
                StateFeedbackView(
                    .loading(messageKey: LocalizedStringKey("library.local_audio.importing"))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppColors.backgroundPrimary)
            } else if viewModel.importedTracks.isEmpty {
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
                            symbol: "waveform.circle",
                            titleKey: LocalizedStringKey("library.local_audio.empty.title"),
                            messageKey: LocalizedStringKey("library.local_audio.empty.message"),
                            actionTitleKey: LocalizedStringKey("library.local_audio.import"),
                            action: { isShowingAudioImporter = true }
                        )
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppColors.backgroundPrimary)
            } else if tracks.isEmpty {
                StateFeedbackView(
                    .empty(
                        symbol: "magnifyingglass",
                        titleKey: LocalizedStringKey("library.filter.empty.title"),
                        messageKey: LocalizedStringKey("library.filter.empty.message")
                    )
                )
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

                    if viewModel.isImportingAudio {
                        Section {
                            HStack(spacing: AppMetrics.bezelControlPadding) {
                                ProgressView()
                                    .accessibilityHidden(true)

                                Text(LocalizedStringKey("library.local_audio.importing"))
                                    .font(AppTypography.rowSubtitle)
                                    .foregroundStyle(AppColors.labelSecondary)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(
                                maxWidth: .infinity,
                                minHeight: AppMetrics.minTouchTarget,
                                alignment: .leading
                            )
                            .accessibilityElement(children: .combine)
                        }
                    }

                    Section {
                        playbackActions(tracks: tracks)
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
                                    trackForPlaylist = track
                                } label: {
                                    Label(
                                        LocalizedStringKey("action.add_to_playlist"),
                                        systemImage: "text.badge.plus"
                                    )
                                }

                                Button(role: .destructive) {
                                    trackPendingDeletion = track
                                    isShowingDeleteConfirmation = true
                                } label: {
                                    Label(
                                        LocalizedStringKey("action.delete"),
                                        systemImage: "trash"
                                    )
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button {
                                    trackPendingDeletion = track
                                    isShowingDeleteConfirmation = true
                                } label: {
                                    Label(
                                        LocalizedStringKey("action.delete"),
                                        systemImage: "trash"
                                    )
                                }
                                .tint(.red)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .contentMargins(.top, 8, for: .scrollContent)
            }
        }
        .navigationTitle(LocalizedStringKey("library.local_audio.title"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $viewModel.filterText,
            prompt: LocalizedStringKey("library.filter.prompt")
        )
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        isShowingAudioImporter = true
                    } label: {
                        Label(
                            LocalizedStringKey("library.local_audio.import"),
                            systemImage: "square.and.arrow.down"
                        )
                    }
                    .disabled(viewModel.isImportingAudio)

                    Button {
                        isShowingDirectStreamSheet = true
                    } label: {
                        Label(
                            LocalizedStringKey("library.direct_stream.add"),
                            systemImage: "link.badge.plus"
                        )
                    }
                } label: {
                    Label(
                        LocalizedStringKey("action.add"),
                        systemImage: "plus"
                    )
                }
            }
        }
        .sheet(isPresented: $isShowingDirectStreamSheet) {
            AddDirectAudioStreamSheet(viewModel: viewModel)
        }
        .fileImporter(
            isPresented: $isShowingAudioImporter,
            allowedContentTypes: [.audio],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task { @MainActor in
                    await viewModel.importAudioFiles(from: urls)
                }
            case .failure:
                Task { @MainActor in
                    viewModel.reportAudioImportFailure()
                }
            }
        }
        .sheet(item: $trackForPlaylist) { track in
            AddToPlaylistSheet(track: track, viewModel: viewModel)
        }
        .confirmationDialog(
            LocalizedStringKey("library.local_audio.delete.confirm_title"),
            isPresented: $isShowingDeleteConfirmation,
            titleVisibility: .visible,
            presenting: trackPendingDeletion
        ) { track in
            Button(LocalizedStringKey("action.delete"), role: .destructive) {
                viewModel.deleteImportedTrack(trackID: track.id)
                playerCoordinator.handleTrackDeleted(trackID: track.id)
                trackPendingDeletion = nil
            }
            Button(LocalizedStringKey("action.cancel"), role: .cancel) {
                trackPendingDeletion = nil
            }
        } message: { _ in
            Text(LocalizedStringKey("library.local_audio.delete.confirm_message"))
        }
        .onChange(of: isShowingDeleteConfirmation) { _, isPresented in
            if !isPresented {
                trackPendingDeletion = nil
            }
        }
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
}
