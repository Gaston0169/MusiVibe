import SwiftUI

/// Adaptive 2-column (1-column in AX1–AX5) grid of curated mood and genre tiles on the opaque content layer.
struct MoodGenreGridView: View {
    let moods: [MoodCategory]
    let catalogService: any MusicCatalogService
    let libraryViewModel: LibraryViewModel
    let playerCoordinator: PlayerCoordinator

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @ScaledMetric(relativeTo: .headline) private var scaledBadgeSize: CGFloat = 40

    private var columns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [
                GridItem(.flexible(), spacing: AppMetrics.bezelControlPadding)
            ]
        }
        return [
            GridItem(.flexible(), spacing: AppMetrics.bezelControlPadding),
            GridItem(.flexible(), spacing: AppMetrics.bezelControlPadding)
        ]
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: AppMetrics.bezelControlPadding) {
            ForEach(moods) { mood in
                NavigationLink {
                    MoodTracksDetailView(
                        mood: mood,
                        catalogService: catalogService,
                        libraryViewModel: libraryViewModel,
                        playerCoordinator: playerCoordinator
                    )
                } label: {
                    moodTile(mood)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func moodTile(_ mood: MoodCategory) -> some View {
        let tileShape = RoundedRectangle(
            cornerRadius: AppMetrics.cardCornerRadius,
            style: .continuous
        )
        let badgeSide = min(max(scaledBadgeSize, 40), 64)

        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: AppMetrics.bezelControlPadding) {
                    moodBadge(mood, side: badgeSide)
                    moodTitle(mood)
                    disclosureChevron
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: AppMetrics.bezelControlPadding) {
                        moodBadge(mood, side: badgeSide)
                        Spacer(minLength: 4)
                        disclosureChevron
                    }

                    moodTitle(mood)
                }
            }
        }
        .padding(.horizontal, AppMetrics.bezelControlPadding)
        .padding(.vertical, AppMetrics.bezelControlPadding)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .background(AppColors.backgroundSecondary, in: tileShape)
        .overlay {
            if colorSchemeContrast == .increased {
                tileShape
                    .strokeBorder(AppColors.labelSecondary.opacity(0.5), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(tileShape)
        .accessibilityElement(children: .combine)
    }

    private func moodBadge(_ mood: MoodCategory, side: CGFloat) -> some View {
        let badgeShape = RoundedRectangle(
            cornerRadius: min(side * 0.25, 14),
            style: .continuous
        )
        let iconPointSize = min(side * 0.45, 28)

        return ZStack {
            badgeShape
                .fill(AppColors.brandAccent.opacity(0.14))

            Image(systemName: mood.symbolName)
                .font(.system(size: iconPointSize, weight: .semibold))
                .foregroundStyle(AppColors.brandAccent)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    private func moodTitle(_ mood: MoodCategory) -> some View {
        Text(LocalizedStringKey(mood.titleKey))
            .font(AppTypography.rowTitle)
            .foregroundStyle(AppColors.labelPrimary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var disclosureChevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(AppColors.labelSecondary)
            .accessibilityHidden(true)
    }
}
