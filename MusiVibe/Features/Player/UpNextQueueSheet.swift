import SwiftUI

/// Sheet displaying the currently playing track and the reorderable, deletable Up Next queue.
struct UpNextQueueSheet: View {
    @Bindable var coordinator: PlayerCoordinator
    @Bindable var libraryViewModel: LibraryViewModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var editMode: EditMode = .inactive

    var body: some View {
        let favoriteIDs = libraryViewModel.favoriteTrackIDs
        let upNextTracks = coordinator.upNextTracks

        NavigationStack {
            List {
                if let currentTrack = coordinator.currentTrack {
                    Section {
                        TrackRowView(
                            track: currentTrack,
                            isFavorite: favoriteIDs.contains(currentTrack.id)
                        )
                    } header: {
                        Text(LocalizedStringKey("player.up_next.now_playing"))
                            .accessibilityAddTraits(.isHeader)
                    }

                    Section {
                        playbackModeButtons
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    }
                }

                Section {
                    if upNextTracks.isEmpty {
                        StateFeedbackView(
                            .empty(
                                symbol: "text.line.first.and.arrowtriangle.forward",
                                titleKey: LocalizedStringKey("player.up_next.empty.title"),
                                messageKey: LocalizedStringKey("player.up_next.empty.message")
                            )
                        )
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets())
                    } else {
                        let indexedTracks = Array(upNextTracks.enumerated())

                        ForEach(indexedTracks, id: \.offset) { entry in
                            let track = entry.element
                            let isFavorite = favoriteIDs.contains(track.id)

                            TrackRowView(
                                track: track,
                                isFavorite: isFavorite,
                                onTap: {
                                    coordinator.jumpToUpNext(at: entry.offset)
                                }
                            ) {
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

                                Button(role: .destructive) {
                                    coordinator.removeFromUpNext(at: entry.offset)
                                } label: {
                                    Label(
                                        LocalizedStringKey("action.delete"),
                                        systemImage: "minus.circle"
                                    )
                                }
                            }
                        }
                        .onMove { fromOffsets, toOffset in
                            coordinator.moveUpNext(fromOffsets: fromOffsets, toOffset: toOffset)
                        }
                        .onDelete { offsets in
                            for offset in offsets.sorted(by: >) {
                                coordinator.removeFromUpNext(at: offset)
                            }
                        }
                    }
                } header: {
                    Text(LocalizedStringKey("player.up_next.title"))
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(LocalizedStringKey("player.up_next.title"))
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: upNextTracks.isEmpty) { _, isEmpty in
                if isEmpty {
                    editMode = .inactive
                }
            }
            .toolbar {
                if !upNextTracks.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        EditButton()
                    }

                    if editMode != .active {
                        ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    }
                }

                if editMode != .active {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(LocalizedStringKey("action.done")) {
                            dismiss()
                        }
                    }
                }
            }
        }
        .environment(\.editMode, $editMode)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private var playbackModeButtons: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: AppMetrics.bezelControlPadding) {
                shuffleModeButton
                repeatModeButton
            }
        } else {
            HStack(spacing: AppMetrics.bezelControlPadding) {
                shuffleModeButton
                repeatModeButton
            }
        }
    }

    private var shuffleModeButton: some View {
        Button {
            coordinator.toggleShuffle()
        } label: {
            Label(LocalizedStringKey("player.shuffle"), systemImage: "shuffle")
                .font(AppTypography.rowSubtitle.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(
                    minWidth: AppMetrics.minTouchTarget,
                    maxWidth: .infinity,
                    minHeight: AppMetrics.minTouchTarget
                )
        }
        .buttonStyle(.bordered)
        .tint(coordinator.isShuffled ? AppColors.brandAccent : AppColors.labelSecondary)
        .accessibilityAddTraits(coordinator.isShuffled ? .isSelected : [])
    }

    private var repeatModeButton: some View {
        let symbolName = coordinator.repeatMode == .one ? "repeat.1" : "repeat"
        let titleKey: LocalizedStringKey
        switch coordinator.repeatMode {
        case .off:
            titleKey = LocalizedStringKey("player.repeat.off")
        case .all:
            titleKey = LocalizedStringKey("player.repeat.all")
        case .one:
            titleKey = LocalizedStringKey("player.repeat.one")
        }

        return Button {
            coordinator.cycleRepeatMode()
        } label: {
            Label(titleKey, systemImage: symbolName)
                .font(AppTypography.rowSubtitle.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(
                    minWidth: AppMetrics.minTouchTarget,
                    maxWidth: .infinity,
                    minHeight: AppMetrics.minTouchTarget
                )
        }
        .buttonStyle(.bordered)
        .tint(coordinator.repeatMode == .off ? AppColors.labelSecondary : AppColors.brandAccent)
        .accessibilityAddTraits(coordinator.repeatMode == .off ? [] : .isSelected)
    }
}
