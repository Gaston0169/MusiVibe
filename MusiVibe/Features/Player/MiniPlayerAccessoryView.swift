import SwiftUI

/// Compact Mini-Player mounted inside iOS 26 `.tabViewBottomAccessory`.
/// Adapts between `.expanded` (above tab bar) and `.inline` (minimized on scroll)
/// while relying solely on the system Liquid Glass accessory pill.
struct MiniPlayerAccessoryView: View {
    @Bindable var coordinator: PlayerCoordinator
    let onExpand: @MainActor () -> Void

    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragOffsetY: CGFloat = 0

    var body: some View {
        if let track = coordinator.currentTrack {
            let isInline = (placement == .inline)

            HStack(spacing: 10) {
                Button {
                    withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
                        onExpand()
                    }
                } label: {
                    HStack(spacing: 10) {
                        ArtworkImageView(
                            url: track.artworkURL,
                            size: isInline ? 30 : 38,
                            cornerRadius: 6
                        )

                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.title)
                                .font(AppTypography.rowSubtitle.weight(.semibold))
                                .foregroundStyle(AppColors.labelPrimary)
                                .lineLimit(1)

                            if !isInline {
                                Text(track.artistName)
                                    .font(.caption)
                                    .foregroundStyle(AppColors.labelSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(
                        maxWidth: .infinity,
                        minHeight: AppMetrics.minTouchTarget,
                        alignment: .leading
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(LocalizedStringKey("player.mini.expand"))

                Button {
                    coordinator.togglePlayPause()
                } label: {
                    Group {
                        if coordinator.isLoading {
                            ProgressView()
                                .controlSize(.small)
                                .tint(AppColors.labelPrimary)
                                .accessibilityHidden(true)
                        } else {
                            Image(systemName: coordinator.isPlaying ? "pause.fill" : "play.fill")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(AppColors.labelPrimary)
                        }
                    }
                    .frame(
                        minWidth: AppMetrics.minTouchTarget,
                        minHeight: AppMetrics.minTouchTarget
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playPauseAccessibilityKey)

                if !isInline {
                    Button {
                        coordinator.skipToNext()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(
                                coordinator.queue.hasNext
                                    ? AppColors.labelPrimary
                                    : AppColors.labelSecondary
                            )
                            .frame(
                                minWidth: AppMetrics.minTouchTarget,
                                minHeight: AppMetrics.minTouchTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!coordinator.queue.hasNext)
                    .accessibilityLabel(LocalizedStringKey("player.next"))
                }
            }
            .padding(.horizontal, 12)
            .offset(y: reduceMotion ? 0 : dragOffsetY)
            .simultaneousGesture(expandDragGesture)
        }
    }

    private var playPauseAccessibilityKey: LocalizedStringKey {
        if coordinator.isLoading {
            return LocalizedStringKey("player.loading")
        }
        return LocalizedStringKey(coordinator.isPlaying ? "player.pause" : "player.play")
    }

    private var expandDragGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard value.translation.height < 0,
                      abs(value.translation.height) > abs(value.translation.width) else {
                    dragOffsetY = 0
                    return
                }
                dragOffsetY = max(-28, value.translation.height * 0.45)
            }
            .onEnded { value in
                let isVerticalSwipe = abs(value.translation.height) > abs(value.translation.width)
                let shouldExpand = isVerticalSwipe
                    && (value.translation.height < -24 || value.predictedEndTranslation.height < -48)

                if shouldExpand {
                    dragOffsetY = 0
                    withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
                        onExpand()
                    }
                } else {
                    withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
                        dragOffsetY = 0
                    }
                }
            }
    }
}
