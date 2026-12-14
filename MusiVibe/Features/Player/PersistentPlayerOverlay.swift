import SwiftUI
import WebKit

/// Pure, testable geometry calculator guaranteeing the YouTube video viewport never drops
/// below `AppMetrics.floatingVideoMinSide` (200x200 pt) in expanded or collapsed floating modes
/// and remains clamped within safe `GeometryReader` container bounds.
enum PersistentVideoLayout: Sendable {
    static let expandedHeaderHeight: CGFloat = 56
    static let expandedMediaTopSpacing: CGFloat = 12
    static let floatingHeaderHeight: CGFloat = 44
    static let floatingEdgeInset: CGFloat = 12
    static let collapsedBottomClearance: CGFloat = 132
    static let defaultFloatingVideoWidth: CGFloat = 200

    /// Deterministic top-anchored 16:9 video frame inside the expanded full-screen player.
    /// Always satisfies `width >= AppMetrics.floatingVideoMinSide` and `height >= AppMetrics.floatingVideoMinSide`.
    static func expandedVideoFrame(
        in containerSize: CGSize,
        safeTop: CGFloat = 0
    ) -> CGRect {
        let safeWidth = sanitizedNonNegative(containerSize.width)
        let safeHeight = sanitizedNonNegative(containerSize.height)
        let topInset = sanitizedNonNegative(safeTop)
        let minSide = AppMetrics.floatingVideoMinSide

        let availableWidth = safeWidth - (2 * AppMetrics.screenHorizontalPadding)
        let maxResponsiveHeight = max(minSide, safeHeight * 0.42)
        let landscapeCappedWidth = maxResponsiveHeight * (16.0 / 9.0)
        let width = max(minSide, min(availableWidth, landscapeCappedWidth))

        let idealHeight = width * (9.0 / 16.0)
        let height = max(minSide, min(idealHeight, maxResponsiveHeight))

        let originX = max(0, (safeWidth - width) * 0.5)
        let originY = topInset + expandedHeaderHeight + expandedMediaTopSpacing
        return CGRect(x: originX, y: originY, width: width, height: height)
    }

    /// Collapsed floating video surface size, strictly `>= 200x200 pt`.
    static func collapsedFloatingVideoSize(in containerSize: CGSize) -> CGSize {
        let safeWidth = sanitizedNonNegative(containerSize.width)
        let minSide = AppMetrics.floatingVideoMinSide
        let maxAllowedWidth = max(minSide, safeWidth - (2 * floatingEdgeInset))
        let width = min(maxAllowedWidth, max(minSide, defaultFloatingVideoWidth))
        return CGSize(width: width, height: minSide)
    }

    /// Total collapsed floating card size combining the top chrome bar above the unobstructed video frame.
    static func collapsedFloatingContainerSize(in containerSize: CGSize) -> CGSize {
        let videoSize = collapsedFloatingVideoSize(in: containerSize)
        return CGSize(
            width: videoSize.width,
            height: floatingHeaderHeight + videoSize.height
        )
    }

    /// Default bottom-trailing origin for the collapsed floating YouTube viewport above the tab bar and mini-player.
    static func defaultFloatingOrigin(
        in containerSize: CGSize,
        safeTop: CGFloat = 0,
        safeBottom: CGFloat = 0
    ) -> CGPoint {
        let floatingSize = collapsedFloatingContainerSize(in: containerSize)
        let safeWidth = sanitizedNonNegative(containerSize.width)
        let safeHeight = sanitizedNonNegative(containerSize.height)
        let bottomInset = sanitizedNonNegative(safeBottom)

        let proposed = CGPoint(
            x: safeWidth - floatingSize.width - floatingEdgeInset,
            y: safeHeight - bottomInset - collapsedBottomClearance - floatingSize.height
        )
        return clampedFloatingOrigin(
            proposed,
            floatingContainerSize: floatingSize,
            in: containerSize,
            safeTop: safeTop,
            safeBottom: safeBottom
        )
    }

    /// Clamps a proposed floating card origin inside container insets and safe clearance bounds.
    static func clampedFloatingOrigin(
        _ proposed: CGPoint,
        floatingContainerSize: CGSize,
        in containerSize: CGSize,
        safeTop: CGFloat = 0,
        safeBottom: CGFloat = 0
    ) -> CGPoint {
        let safeWidth = sanitizedNonNegative(containerSize.width)
        let safeHeight = sanitizedNonNegative(containerSize.height)
        let topInset = sanitizedNonNegative(safeTop)
        let bottomInset = sanitizedNonNegative(safeBottom)
        let cardWidth = sanitizedNonNegative(floatingContainerSize.width)
        let cardHeight = sanitizedNonNegative(floatingContainerSize.height)

        let minX = floatingEdgeInset
        let maxX = max(minX, safeWidth - cardWidth - floatingEdgeInset)
        let minY = topInset + floatingEdgeInset
        let maxY = max(minY, safeHeight - bottomInset - collapsedBottomClearance - cardHeight)

        let safeProposedX = proposed.x.isFinite ? proposed.x : minX
        let safeProposedY = proposed.y.isFinite ? proposed.y : minY

        return CGPoint(
            x: min(max(safeProposedX, minX), maxX),
            y: min(max(safeProposedY, minY), maxY)
        )
    }

    private static func sanitizedNonNegative(_ value: CGFloat) -> CGFloat {
        guard value.isFinite, value > 0 else { return 0 }
        return value
    }
}

/// Root-level persistent player overlay mounted above `TabView`.
/// Hosts `FullScreenPlayerView` when expanded and maintains a single stable `PersistentWebViewHost`
/// branch so the YouTube `WKWebView` is never destroyed or obscured across mode transitions.
struct PersistentPlayerOverlay: View {
    private static let floatingChromeBackground = Color(
        red: 18.0 / 255.0,
        green: 18.0 / 255.0,
        blue: 22.0 / 255.0
    )

    @Bindable var coordinator: PlayerCoordinator
    @Bindable var libraryViewModel: LibraryViewModel
    let colorExtractor: ArtworkColorExtractor

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var palette: ArtworkPalette = .defaultDark
    @State private var floatingOrigin: CGPoint?
    @State private var floatingDragDelta: CGSize = .zero
    @State private var interactiveCollapseOffset: CGFloat = 0

    private var hasActiveYouTubeWebView: Bool {
        guard coordinator.hasActiveSession,
              case .youTube = coordinator.currentTrack?.source,
              coordinator.youTubeWebView != nil else {
            return false
        }
        return true
    }

    private var isExpandedVideoVisible: Bool {
        hasActiveYouTubeWebView
            && !coordinator.isPictureInPictureActive
            && coordinator.isPlayerExpanded
            && coordinator.isVideoVisible
    }

    private var isFloatingVideoVisible: Bool {
        hasActiveYouTubeWebView
            && !coordinator.isPictureInPictureActive
            && !coordinator.isPlayerExpanded
            && coordinator.isFloatingVideoEnabled
    }

    private var isVideoRenderedVisibly: Bool {
        isExpandedVideoVisible || isFloatingVideoVisible
    }

    var body: some View {
        GeometryReader { proxy in
            let containerSize = proxy.size
            let expandedFrame = PersistentVideoLayout.expandedVideoFrame(in: containerSize)
            let floatingVideoSize = PersistentVideoLayout.collapsedFloatingVideoSize(in: containerSize)
            let floatingContainerSize = PersistentVideoLayout.collapsedFloatingContainerSize(in: containerSize)
            let baseFloatingOrigin = floatingOrigin
                ?? PersistentVideoLayout.defaultFloatingOrigin(in: containerSize)
            let resolvedFloatingOrigin = PersistentVideoLayout.clampedFloatingOrigin(
                CGPoint(
                    x: baseFloatingOrigin.x + floatingDragDelta.width,
                    y: baseFloatingOrigin.y + floatingDragDelta.height
                ),
                floatingContainerSize: floatingContainerSize,
                in: containerSize
            )

            ZStack(alignment: .topLeading) {
                if coordinator.isPlayerExpanded && coordinator.hasActiveSession {
                    FullScreenPlayerView(
                        coordinator: coordinator,
                        libraryViewModel: libraryViewModel,
                        palette: palette,
                        videoSlotSize: expandedFrame.size,
                        headerHeight: PersistentVideoLayout.expandedHeaderHeight,
                        onCollapse: {
                            collapsePlayer()
                        },
                        onInteractiveDragChanged: { offset in
                            interactiveCollapseOffset = offset
                        }
                    )
                    .frame(width: containerSize.width, height: containerSize.height)
                    .transition(AppMotion.playerTransition(reduceMotion: reduceMotion))
                    .zIndex(1)
                }

                if hasActiveYouTubeWebView, let webView = coordinator.youTubeWebView {
                    let showExpanded = isExpandedVideoVisible
                    let showFloating = isFloatingVideoVisible
                    let showVisibly = isVideoRenderedVisibly
                    let currentOrigin = showExpanded
                        ? CGPoint(
                            x: expandedFrame.minX,
                            y: expandedFrame.minY + (reduceMotion ? 0 : interactiveCollapseOffset)
                        )
                        : resolvedFloatingOrigin
                    let currentVideoSize = showExpanded ? expandedFrame.size : floatingVideoSize

                    VStack(spacing: 0) {
                        if showFloating {
                            floatingHeaderBar(
                                trackTitle: coordinator.currentTrack?.title ?? "",
                                width: floatingVideoSize.width,
                                baseOrigin: baseFloatingOrigin,
                                floatingContainerSize: floatingContainerSize,
                                containerSize: containerSize
                            )
                        }

                        // Single stable `PersistentWebViewHost` branch shared across artwork-only,
                        // expanded video, compact floating window, and PiP modes so playback never restarts.
                        PersistentWebViewHost(webView: webView)
                            .allowsHitTesting(false)
                            .frame(
                                width: currentVideoSize.width,
                                height: currentVideoSize.height
                            )
                            .clipShape(
                                RoundedRectangle(
                                    cornerRadius: showExpanded ? AppMetrics.cardCornerRadius : 0,
                                    style: .continuous
                                )
                            )
                    }
                    .background(showFloating ? Self.floatingChromeBackground : Color.clear)
                    .clipShape(
                        RoundedRectangle(
                            cornerRadius: showExpanded ? AppMetrics.cardCornerRadius : 14,
                            style: .continuous
                        )
                    )
                    .shadow(
                        color: showFloating ? Color.black.opacity(0.35) : .clear,
                        radius: showFloating ? 14 : 0,
                        x: 0,
                        y: showFloating ? 6 : 0
                    )
                    .opacity(showVisibly ? 1 : 0.001)
                    .allowsHitTesting(showFloating)
                    .accessibilityHidden(!showVisibly)
                    .offset(x: currentOrigin.x, y: currentOrigin.y)
                    .animation(
                        AppMotion.standardSpring(reduceMotion: reduceMotion),
                        value: coordinator.isPlayerExpanded
                    )
                    .animation(
                        AppMotion.standardSpring(reduceMotion: reduceMotion),
                        value: coordinator.isVideoVisible
                    )
                    .animation(
                        AppMotion.standardSpring(reduceMotion: reduceMotion),
                        value: coordinator.isFloatingVideoEnabled
                    )
                    .zIndex(showVisibly ? 2 : 0)
                }
            }
            .frame(
                width: containerSize.width,
                height: containerSize.height,
                alignment: .topLeading
            )
            .allowsHitTesting(coordinator.isPlayerExpanded || isFloatingVideoVisible)
            .onChange(of: containerSize) { _, newSize in
                guard let savedOrigin = floatingOrigin else {
                    return
                }
                let updatedCardSize = PersistentVideoLayout.collapsedFloatingContainerSize(in: newSize)
                floatingOrigin = PersistentVideoLayout.clampedFloatingOrigin(
                    savedOrigin,
                    floatingContainerSize: updatedCardSize,
                    in: newSize
                )
            }
        }
        .task(id: coordinator.currentTrack?.artworkURL) {
            let extracted = await colorExtractor.palette(for: coordinator.currentTrack?.artworkURL)
            guard !Task.isCancelled else {
                return
            }
            withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
                palette = extracted
            }
        }
        .onChange(of: coordinator.hasActiveSession) { _, hasSession in
            if !hasSession {
                floatingOrigin = nil
                floatingDragDelta = .zero
                interactiveCollapseOffset = 0
                palette = .defaultDark
            }
        }
    }

    // MARK: - Floating Chrome Bar (Positioned Strictly Above Video Frame)

    private func floatingHeaderBar(
        trackTitle: String,
        width: CGFloat,
        baseOrigin: CGPoint,
        floatingContainerSize: CGSize,
        containerSize: CGSize
    ) -> some View {
        HStack(spacing: 4) {
            Button {
                expandPlayer()
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(
                        width: AppMetrics.minTouchTarget,
                        height: AppMetrics.minTouchTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(LocalizedStringKey("player.floating.expand"))

            VStack(spacing: 2) {
                Capsule()
                    .fill(Color.white.opacity(0.4))
                    .frame(width: 28, height: 4)
                    .accessibilityHidden(true)

                Text(trackTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: PersistentVideoLayout.floatingHeaderHeight)
            .contentShape(Rectangle())

            Button {
                hideFloatingVideo()
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(
                        width: AppMetrics.minTouchTarget,
                        height: AppMetrics.minTouchTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(LocalizedStringKey("player.floating.hide"))
        }
        .frame(width: width, height: PersistentVideoLayout.floatingHeaderHeight)
        .background(Self.floatingChromeBackground)
        .gesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .onChanged { value in
                    floatingDragDelta = value.translation
                }
                .onEnded { value in
                    let proposed = CGPoint(
                        x: baseOrigin.x + value.translation.width,
                        y: baseOrigin.y + value.translation.height
                    )
                    let clamped = PersistentVideoLayout.clampedFloatingOrigin(
                        proposed,
                        floatingContainerSize: floatingContainerSize,
                        in: containerSize
                    )
                    floatingOrigin = clamped
                    floatingDragDelta = .zero
                }
        )
    }

    // MARK: - Transitions

    private func expandPlayer() {
        interactiveCollapseOffset = 0
        withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
            coordinator.isPlayerExpanded = true
        }
    }

    private func collapsePlayer() {
        interactiveCollapseOffset = 0
        withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
            coordinator.isPlayerExpanded = false
        }
    }

    private func hideFloatingVideo() {
        floatingDragDelta = .zero
        withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
            coordinator.hideFloatingVideo()
        }
    }
}
