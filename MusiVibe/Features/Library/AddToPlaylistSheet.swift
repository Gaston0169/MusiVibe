import SwiftUI

/// Modal sheet letting the user add a track to an existing local playlist or create a new one on the fly.
struct AddToPlaylistSheet: View {
    let track: Track
    @Bindable var viewModel: LibraryViewModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var newPlaylistName: String = ""

    private var canCreatePlaylist: Bool {
        (try? InputSanitizer.sanitizePlaylistName(newPlaylistName)) != nil
    }

    var body: some View {
        NavigationStack {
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
                    TextField(
                        LocalizedStringKey("playlist.name.placeholder"),
                        text: $newPlaylistName
                    )
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .onSubmit {
                        createPlaylistAndAddTrack()
                    }

                    Button {
                        createPlaylistAndAddTrack()
                    } label: {
                        Text(LocalizedStringKey("action.create"))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(
                                minWidth: AppMetrics.minTouchTarget,
                                maxWidth: .infinity,
                                minHeight: AppMetrics.minTouchTarget
                            )
                    }
                    .buttonStyle(.glassProminent)
                    .tint(AppColors.primaryActionFill)
                    .disabled(!canCreatePlaylist)
                    .listRowBackground(Color.clear)
                    .listRowInsets(
                        EdgeInsets(
                            top: 8,
                            leading: AppMetrics.screenHorizontalPadding,
                            bottom: 8,
                            trailing: AppMetrics.screenHorizontalPadding
                        )
                    )
                } header: {
                    Text(LocalizedStringKey("playlist.add_sheet.new_section"))
                        .accessibilityAddTraits(.isHeader)
                }

                if !viewModel.playlists.isEmpty {
                    Section {
                        ForEach(viewModel.playlists) { playlist in
                            let isAlreadyAdded = viewModel.containsTrack(
                                trackID: track.id,
                                inPlaylist: playlist.id
                            )

                            Button {
                                guard !isAlreadyAdded else {
                                    return
                                }
                                _ = viewModel.addTrack(track, toPlaylist: playlist.id)
                                if viewModel.errorMessageKey == nil {
                                    dismiss()
                                }
                            } label: {
                                existingPlaylistRow(
                                    playlist: playlist,
                                    isAlreadyAdded: isAlreadyAdded
                                )
                                .frame(
                                    maxWidth: .infinity,
                                    minHeight: AppMetrics.minTouchTarget,
                                    alignment: .leading
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(isAlreadyAdded)
                        }
                    } header: {
                        Text(LocalizedStringKey("playlist.add_sheet.existing_section"))
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(LocalizedStringKey("playlist.add_sheet.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(LocalizedStringKey("action.cancel"), role: .cancel) {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func existingPlaylistRow(
        playlist: LocalPlaylistSummary,
        isAlreadyAdded: Bool
    ) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                ArtworkImageView(
                    url: playlist.coverArtworkURL,
                    size: 56,
                    cornerRadius: 8,
                    placeholderSymbol: "music.note.list"
                )

                Text(playlist.name)
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(isAlreadyAdded ? AppColors.labelSecondary : AppColors.labelPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Text(playlist.trackCount, format: .number)
                    .font(AppTypography.metadataMonospaced)
                    .foregroundStyle(AppColors.labelSecondary)

                if isAlreadyAdded {
                    Label(
                        LocalizedStringKey("playlist.add_sheet.already_added"),
                        systemImage: "checkmark.circle.fill"
                    )
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppColors.brandAccent)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: AppMetrics.bezelControlPadding) {
                ArtworkImageView(
                    url: playlist.coverArtworkURL,
                    size: 48,
                    cornerRadius: 8,
                    placeholderSymbol: "music.note.list"
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.name)
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(isAlreadyAdded ? AppColors.labelSecondary : AppColors.labelPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(playlist.trackCount, format: .number)
                        .font(AppTypography.metadataMonospaced)
                        .foregroundStyle(AppColors.labelSecondary)
                }

                Spacer(minLength: 4)

                if isAlreadyAdded {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(AppColors.brandAccent)
                            .accessibilityHidden(true)

                        Text(LocalizedStringKey("playlist.add_sheet.already_added"))
                            .font(AppTypography.metadataMonospaced)
                            .foregroundStyle(AppColors.labelSecondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func createPlaylistAndAddTrack() {
        guard canCreatePlaylist else {
            return
        }
        guard let created = viewModel.createPlaylist(name: newPlaylistName) else {
            return
        }
        _ = viewModel.addTrack(track, toPlaylist: created.id)
        if viewModel.errorMessageKey == nil {
            dismiss()
        }
    }
}

/// Modal sheet for creating or renaming a local playlist with validated input and HIG-aligned actions.
struct PlaylistNameEditorSheet: View {
    let titleKey: LocalizedStringKey
    let confirmTitleKey: LocalizedStringKey
    let onConfirm: @MainActor (String) -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var playlistName: String
    @FocusState private var isNameFieldFocused: Bool

    init(
        titleKey: LocalizedStringKey,
        confirmTitleKey: LocalizedStringKey,
        initialName: String = "",
        onConfirm: @escaping @MainActor (String) -> Bool
    ) {
        self.titleKey = titleKey
        self.confirmTitleKey = confirmTitleKey
        self.onConfirm = onConfirm
        _playlistName = State(initialValue: initialName)
    }

    private var canConfirm: Bool {
        (try? InputSanitizer.sanitizePlaylistName(playlistName)) != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(
                        LocalizedStringKey("playlist.name.placeholder"),
                        text: $playlistName
                    )
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .focused($isNameFieldFocused)
                    .onSubmit {
                        submitIfValid()
                    }
                }
            }
            .navigationTitle(titleKey)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(LocalizedStringKey("action.cancel"), role: .cancel) {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        submitIfValid()
                    } label: {
                        Text(confirmTitleKey)
                            .frame(
                                minWidth: AppMetrics.minTouchTarget,
                                minHeight: AppMetrics.minTouchTarget
                            )
                    }
                    .buttonStyle(.glassProminent)
                    .tint(AppColors.primaryActionFill)
                    .disabled(!canConfirm)
                }
            }
            .onAppear {
                isNameFieldFocused = true
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func submitIfValid() {
        guard canConfirm else {
            return
        }
        _ = onConfirm(playlistName)
        dismiss()
    }
}
