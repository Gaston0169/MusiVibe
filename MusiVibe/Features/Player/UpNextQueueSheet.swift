import SwiftUI

/// Sheet displaying the currently playing track and the reorderable, deletable Up Next queue.
struct UpNextQueueSheet: View {
    @Bindable var coordinator: PlayerCoordinator
    @Bindable var libraryViewModel: LibraryViewModel

    @Environment(\.dismiss) private var dismiss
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
}
