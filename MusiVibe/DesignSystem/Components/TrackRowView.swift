import SwiftUI

/// Adaptive track list row supporting Dynamic Type up to AX5 with an optional sibling overflow menu.
struct TrackRowView<MenuContent: View>: View {
    let track: Track
    let isFavorite: Bool
    let onTap: (@MainActor () -> Void)?
    private let hasMenu: Bool
    private let menuContent: @MainActor () -> MenuContent

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        track: Track,
        isFavorite: Bool = false,
        onTap: (@MainActor () -> Void)? = nil,
        @ViewBuilder menuContent: @escaping @MainActor () -> MenuContent
    ) {
        self.track = track
        self.isFavorite = isFavorite
        self.onTap = onTap
        self.hasMenu = true
        self.menuContent = menuContent
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            accessibilityLayout
        } else {
            standardLayout
        }
    }

    private var standardLayout: some View {
        HStack(spacing: AppMetrics.bezelControlPadding) {
            primaryContainer {
                HStack(spacing: AppMetrics.bezelControlPadding) {
                    ArtworkImageView(url: track.artworkURL, size: 56, cornerRadius: 8)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AppColors.labelPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Text(track.artistName)
                            .font(AppTypography.rowSubtitle)
                            .foregroundStyle(AppColors.labelSecondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if isFavorite || track.formattedDuration != nil {
                        HStack(spacing: 6) {
                            favoriteIndicator
                            durationLabel
                        }
                    }
                }
            }

            overflowMenu
        }
    }

    private var accessibilityLayout: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: AppMetrics.bezelControlPadding) {
                ArtworkImageView(url: track.artworkURL, size: 64, cornerRadius: 8)
                Spacer(minLength: AppMetrics.bezelControlPadding)
                overflowMenu
            }
            .accessibilitySortPriority(0)

            primaryContainer {
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AppColors.labelPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(track.artistName)
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppColors.labelSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if isFavorite || track.formattedDuration != nil {
                        HStack(spacing: 8) {
                            favoriteIndicator
                            durationLabel
                        }
                        .padding(.top, 2)
                    }
                }
            }
            .accessibilitySortPriority(1)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func primaryContainer<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        if let onTap {
            Button {
                onTap()
            } label: {
                content()
                    .frame(
                        maxWidth: .infinity,
                        minHeight: AppMetrics.minTouchTarget,
                        alignment: .leading
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
        } else {
            content()
                .frame(
                    maxWidth: .infinity,
                    minHeight: AppMetrics.minTouchTarget,
                    alignment: .leading
                )
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var favoriteIndicator: some View {
        if isFavorite {
            Image(systemName: "heart.fill")
                .font(AppTypography.metadataMonospaced)
                .foregroundStyle(AppColors.brandAccent)
                .accessibilityLabel(LocalizedStringKey("library.favorites.title"))
                .accessibilityRemoveTraits(.isImage)
        }
    }

    @ViewBuilder
    private var durationLabel: some View {
        if let formattedDuration = track.formattedDuration {
            Text(formattedDuration)
                .font(AppTypography.metadataMonospaced)
                .foregroundStyle(AppColors.labelSecondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder
    private var overflowMenu: some View {
        if hasMenu {
            Menu {
                menuContent()
            } label: {
                Image(systemName: "ellipsis")
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(AppColors.labelSecondary)
                    .frame(
                        width: AppMetrics.minTouchTarget,
                        height: AppMetrics.minTouchTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .fixedSize()
            .transaction { $0.animation = nil }
            .accessibilityLabel(LocalizedStringKey("action.more"))
        }
    }
}

extension TrackRowView where MenuContent == EmptyView {
    init(
        track: Track,
        isFavorite: Bool = false,
        onTap: (@MainActor () -> Void)? = nil
    ) {
        self.track = track
        self.isFavorite = isFavorite
        self.onTap = onTap
        self.hasMenu = false
        self.menuContent = { EmptyView() }
    }
}
