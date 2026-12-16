import SwiftUI
import UniformTypeIdentifiers

/// Root content view for the Library tab rendered inside `RootTabView`'s `.library` navigation stack.
struct LibraryView: View {
    @Bindable var viewModel: LibraryViewModel
    @Bindable var playerCoordinator: PlayerCoordinator

    @State private var activeSheet: LibrarySheet?
    @State private var playlistPendingDeletion: LocalPlaylistSummary?
    @State private var isShowingDeleteConfirmation = false
    @State private var isShowingAudioImporter = false

    private enum LibrarySheet: Identifiable {
        case createPlaylist
        case renamePlaylist(LocalPlaylistSummary)
        case addDirectStream

        var id: String {
            switch self {
            case .createPlaylist:
                "create"
            case .renamePlaylist(let playlist):
                "rename-\(playlist.id.uuidString)"
            case .addDirectStream:
                "add-direct-stream"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            FixedTopHeaderView(AppTab.library.localizedTitleKey) {
                Menu {
                    Button {
                        activeSheet = .createPlaylist
                    } label: {
                        Label(
                            LocalizedStringKey("playlist.create.title"),
                            systemImage: "music.note.list"
                        )
                    }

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
                        activeSheet = .addDirectStream
                    } label: {
                        Label(
                            LocalizedStringKey("library.direct_stream.add"),
                            systemImage: "link.badge.plus"
                        )
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(AppColors.brandAccent)
                        .frame(
                            minWidth: AppMetrics.minTouchTarget,
                            minHeight: AppMetrics.minTouchTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(LocalizedStringKey("action.create"))
            }

            InlineSearchFieldBar(
                text: $viewModel.filterText,
                promptKey: LocalizedStringKey("library.filter.prompt"),
                submitLabel: .done
            )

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

                if viewModel.isFiltering
                    && viewModel.filteredPlaylists.isEmpty
                    && viewModel.filteredFavorites.isEmpty
                    && viewModel.filteredHistory.isEmpty
                    && viewModel.filteredImportedTracks.isEmpty {
                    Section {
                        StateFeedbackView(
                            .empty(
                                symbol: "magnifyingglass",
                                titleKey: LocalizedStringKey("library.filter.empty.title"),
                                messageKey: LocalizedStringKey("library.filter.empty.message")
                            )
                        )
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets())
                    }
                } else {
                    collectionsSection
                    if !viewModel.isFiltering || !viewModel.filteredPlaylists.isEmpty {
                        playlistsSection
                    }
                }
            }
            .listStyle(.insetGrouped)
            .contentMargins(.top, 8, for: .scrollContent)
        }
        .background(AppColors.backgroundPrimary)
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
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .createPlaylist:
                PlaylistNameEditorSheet(
                    titleKey: LocalizedStringKey("playlist.create.title"),
                    confirmTitleKey: LocalizedStringKey("action.create"),
                    initialName: ""
                ) { name in
                    viewModel.createPlaylist(name: name) != nil
                }
            case .renamePlaylist(let playlist):
                PlaylistNameEditorSheet(
                    titleKey: LocalizedStringKey("playlist.rename.title"),
                    confirmTitleKey: LocalizedStringKey("action.save"),
                    initialName: playlist.name
                ) { newName in
                    viewModel.renamePlaylist(id: playlist.id, newName: newName)
                }
            case .addDirectStream:
                AddDirectAudioStreamSheet(viewModel: viewModel)
            }
        }
        .confirmationDialog(
            LocalizedStringKey("playlist.delete.confirm_title"),
            isPresented: $isShowingDeleteConfirmation,
            titleVisibility: .visible,
            presenting: playlistPendingDeletion
        ) { playlist in
            Button(LocalizedStringKey("action.delete"), role: .destructive) {
                viewModel.deletePlaylist(id: playlist.id)
                playlistPendingDeletion = nil
            }
            Button(LocalizedStringKey("action.cancel"), role: .cancel) {
                playlistPendingDeletion = nil
            }
        } message: { _ in
            Text(LocalizedStringKey("playlist.delete.confirm_message"))
        }
        .onChange(of: isShowingDeleteConfirmation) { _, isPresented in
            if !isPresented {
                playlistPendingDeletion = nil
            }
        }
    }

    private var collectionsSection: some View {
        Section {
            NavigationLink {
                FavoritesListView(
                    viewModel: viewModel,
                    playerCoordinator: playerCoordinator
                )
            } label: {
                LibraryCollectionRow(
                    symbolName: "heart.fill",
                    titleKey: LocalizedStringKey("library.favorites.title"),
                    count: viewModel.filteredFavorites.count
                )
            }

            NavigationLink {
                ListeningHistoryView(
                    viewModel: viewModel,
                    playerCoordinator: playerCoordinator
                )
            } label: {
                LibraryCollectionRow(
                    symbolName: "clock.fill",
                    titleKey: LocalizedStringKey("library.history.title"),
                    count: viewModel.filteredHistory.count
                )
            }

            NavigationLink {
                LocalAudioListView(
                    viewModel: viewModel,
                    playerCoordinator: playerCoordinator
                )
            } label: {
                LibraryCollectionRow(
                    symbolName: "waveform.circle.fill",
                    titleKey: LocalizedStringKey("library.local_audio.title"),
                    count: viewModel.filteredImportedTracks.count
                )
            }
        } header: {
            SectionHeaderView(LocalizedStringKey("library.section.collections"))
        }
    }

    private var playlistsSection: some View {
        Section {
            if viewModel.playlists.isEmpty {
                StateFeedbackView(
                    .empty(
                        symbol: "music.note.list",
                        titleKey: LocalizedStringKey("library.playlists.empty.title"),
                        messageKey: LocalizedStringKey("library.playlists.empty.message"),
                        actionTitleKey: LocalizedStringKey("playlist.create.title"),
                        action: { activeSheet = .createPlaylist }
                    )
                )
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets())
            } else {
                ForEach(viewModel.filteredPlaylists) { playlist in
                    NavigationLink {
                        PlaylistDetailView(
                            playlistID: playlist.id,
                            viewModel: viewModel,
                            playerCoordinator: playerCoordinator
                        )
                    } label: {
                        PlaylistSummaryRow(playlist: playlist)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button {
                            playlistPendingDeletion = playlist
                            isShowingDeleteConfirmation = true
                        } label: {
                            Label(
                                LocalizedStringKey("action.delete"),
                                systemImage: "trash"
                            )
                        }
                        .tint(.red)

                        Button {
                            activeSheet = .renamePlaylist(playlist)
                        } label: {
                            Label(
                                LocalizedStringKey("action.rename"),
                                systemImage: "pencil"
                            )
                        }
                        .tint(AppColors.brandAccent)
                    }
                    .contextMenu {
                        if playlist.trackCount > 0 {
                            Button {
                                if let tracks = viewModel.playlistDetail(id: playlist.id)?.tracks,
                                   !tracks.isEmpty {
                                    playerCoordinator.playInOrder(tracks: tracks)
                                }
                            } label: {
                                Label(
                                    LocalizedStringKey("player.play"),
                                    systemImage: "play.fill"
                                )
                            }

                            Button {
                                if let tracks = viewModel.playlistDetail(id: playlist.id)?.tracks,
                                   !tracks.isEmpty {
                                    playerCoordinator.playShuffled(tracks: tracks)
                                }
                            } label: {
                                Label(
                                    LocalizedStringKey("player.shuffle"),
                                    systemImage: "shuffle"
                                )
                            }
                        }

                        Button {
                            activeSheet = .renamePlaylist(playlist)
                        } label: {
                            Label(
                                LocalizedStringKey("action.rename"),
                                systemImage: "pencil"
                            )
                        }

                        Button(role: .destructive) {
                            playlistPendingDeletion = playlist
                            isShowingDeleteConfirmation = true
                        } label: {
                            Label(
                                LocalizedStringKey("action.delete"),
                                systemImage: "trash"
                            )
                        }
                    }
                }
            }
        } header: {
            if viewModel.playlists.isEmpty {
                SectionHeaderView(LocalizedStringKey("library.section.playlists"))
            } else {
                SectionHeaderView(
                    LocalizedStringKey("library.section.playlists"),
                    actionTitleKey: LocalizedStringKey("action.create"),
                    action: { activeSheet = .createPlaylist }
                )
            }
        }
    }
}

/// Destination list displaying the user's favorited tracks with quick unfavorite and playlist assignment actions.
struct FavoritesListView: View {
    @Bindable var viewModel: LibraryViewModel
    @Bindable var playerCoordinator: PlayerCoordinator
    @State private var trackForPlaylist: Track?

    var body: some View {
        Group {
            if viewModel.favorites.isEmpty {
                StateFeedbackView(
                    .empty(
                        symbol: "heart",
                        titleKey: LocalizedStringKey("library.favorites.empty.title"),
                        messageKey: LocalizedStringKey("library.favorites.empty.message")
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppColors.backgroundPrimary)
            } else if viewModel.filteredFavorites.isEmpty {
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

                    Section {
                        let tracks = viewModel.filteredFavorites
                        ForEach(tracks) { track in
                            TrackRowView(
                                track: track,
                                isFavorite: true,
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
                                    trackForPlaylist = track
                                } label: {
                                    Label(
                                        LocalizedStringKey("action.add_to_playlist"),
                                        systemImage: "text.badge.plus"
                                    )
                                }

                                Button(role: .destructive) {
                                    viewModel.toggleFavorite(track)
                                } label: {
                                    Label(
                                        LocalizedStringKey("action.unfavorite"),
                                        systemImage: "heart.slash"
                                    )
                                }
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    viewModel.toggleFavorite(track)
                                } label: {
                                    Label(
                                        LocalizedStringKey("action.unfavorite"),
                                        systemImage: "heart.slash"
                                    )
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .contentMargins(.top, 8, for: .scrollContent)
            }
        }
        .navigationTitle(LocalizedStringKey("library.favorites.title"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $viewModel.filterText,
            prompt: LocalizedStringKey("library.filter.prompt")
        )
        .sheet(item: $trackForPlaylist) { track in
            AddToPlaylistSheet(track: track, viewModel: viewModel)
        }
    }
}

/// Destination list displaying recent listening history with favorite/playlist menus and destructive clear confirmation.
struct ListeningHistoryView: View {
    @Bindable var viewModel: LibraryViewModel
    @Bindable var playerCoordinator: PlayerCoordinator
    @State private var trackForPlaylist: Track?
    @State private var isShowingClearConfirmation = false

    var body: some View {
        let favoriteIDs = viewModel.favoriteTrackIDs

        Group {
            if viewModel.listeningHistory.isEmpty {
                StateFeedbackView(
                    .empty(
                        symbol: "clock",
                        titleKey: LocalizedStringKey("library.history.empty.title"),
                        messageKey: LocalizedStringKey("library.history.empty.message")
                    )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppColors.backgroundPrimary)
            } else if viewModel.filteredHistory.isEmpty {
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

                    Section {
                        let items = viewModel.filteredHistory
                        let tracks = items.map(\.track)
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
                                Button {
                                    playerCoordinator.insertNext(item.track)
                                } label: {
                                    Label(
                                        LocalizedStringKey("action.play_next"),
                                        systemImage: "text.line.first.and.arrowtriangle.forward"
                                    )
                                }

                                Button {
                                    playerCoordinator.appendToQueue(item.track)
                                } label: {
                                    Label(
                                        LocalizedStringKey("action.add_to_queue"),
                                        systemImage: "text.append"
                                    )
                                }

                                Button {
                                    viewModel.toggleFavorite(item.track)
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
                                    trackForPlaylist = item.track
                                } label: {
                                    Label(
                                        LocalizedStringKey("action.add_to_playlist"),
                                        systemImage: "text.badge.plus"
                                    )
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .contentMargins(.top, 8, for: .scrollContent)
            }
        }
        .navigationTitle(LocalizedStringKey("library.history.title"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $viewModel.filterText,
            prompt: LocalizedStringKey("library.filter.prompt")
        )
        .toolbar {
            if !viewModel.isFiltering && !viewModel.listeningHistory.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isShowingClearConfirmation = true
                    } label: {
                        Label(
                            LocalizedStringKey("action.clear"),
                            systemImage: "trash"
                        )
                    }
                }
            }
        }
        .sheet(item: $trackForPlaylist) { track in
            AddToPlaylistSheet(track: track, viewModel: viewModel)
        }
        .confirmationDialog(
            LocalizedStringKey("library.history.clear.confirm_title"),
            isPresented: $isShowingClearConfirmation,
            titleVisibility: .visible
        ) {
            Button(LocalizedStringKey("action.clear"), role: .destructive) {
                viewModel.clearListeningHistory()
            }
            Button(LocalizedStringKey("action.cancel"), role: .cancel) {}
        } message: {
            Text(LocalizedStringKey("library.history.clear.confirm_message"))
        }
    }
}

/// Non-blocking inline error row displayed inside Library lists with an accessible dismiss action.
struct LibraryErrorBannerRow: View {
    let errorKey: String
    let onDismiss: @MainActor () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    messageContent
                    dismissButton(alignment: .leading)
                }
            } else {
                HStack(spacing: AppMetrics.bezelControlPadding) {
                    messageContent
                        .frame(maxWidth: .infinity, alignment: .leading)
                    dismissButton(alignment: .trailing)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: AppMetrics.minTouchTarget, alignment: .leading)
    }

    private var messageContent: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(AppTypography.rowSubtitle)
                .foregroundStyle(AppColors.brandAccent)
                .accessibilityHidden(true)

            Text(LocalizedStringKey(errorKey))
                .font(AppTypography.rowSubtitle)
                .foregroundStyle(AppColors.labelPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func dismissButton(alignment: Alignment) -> some View {
        Button {
            onDismiss()
        } label: {
            Text(LocalizedStringKey("action.done"))
                .font(AppTypography.rowSubtitle.weight(.semibold))
                .foregroundStyle(AppColors.brandAccent)
                .frame(
                    minWidth: AppMetrics.minTouchTarget,
                    minHeight: AppMetrics.minTouchTarget,
                    alignment: alignment
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct LibraryCollectionRow: View {
    let symbolName: String
    let titleKey: LocalizedStringKey
    let count: Int

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: AppMetrics.bezelControlPadding) {
                        Image(systemName: symbolName)
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppColors.brandAccent)
                            .accessibilityHidden(true)

                        Text(titleKey)
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppColors.labelPrimary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text(count, format: .number)
                        .font(AppTypography.metadataMonospaced)
                        .foregroundStyle(AppColors.labelSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: AppMetrics.minTouchTarget, alignment: .leading)
            } else {
                HStack(spacing: AppMetrics.bezelControlPadding) {
                    Image(systemName: symbolName)
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AppColors.brandAccent)
                        .frame(width: 28, alignment: .center)
                        .accessibilityHidden(true)

                    Text(titleKey)
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AppColors.labelPrimary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text(count, format: .number)
                        .font(AppTypography.metadataMonospaced)
                        .foregroundStyle(AppColors.labelSecondary)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .frame(minHeight: AppMetrics.minTouchTarget)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PlaylistSummaryRow: View {
    let playlist: LocalPlaylistSummary

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    ArtworkImageView(
                        url: playlist.coverArtworkURL,
                        size: 64,
                        cornerRadius: 8,
                        placeholderSymbol: "music.note.list"
                    )

                    Text(playlist.name)
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AppColors.labelPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(playlist.trackCount, format: .number)
                        .font(AppTypography.metadataMonospaced)
                        .foregroundStyle(AppColors.labelSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: AppMetrics.minTouchTarget, alignment: .leading)
            } else {
                HStack(spacing: AppMetrics.bezelControlPadding) {
                    ArtworkImageView(
                        url: playlist.coverArtworkURL,
                        size: 56,
                        cornerRadius: 8,
                        placeholderSymbol: "music.note.list"
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(playlist.name)
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppColors.labelPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Text(playlist.trackCount, format: .number)
                            .font(AppTypography.metadataMonospaced)
                            .foregroundStyle(AppColors.labelSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: AppMetrics.minTouchTarget)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
