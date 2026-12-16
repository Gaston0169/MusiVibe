import SwiftUI
import UIKit

/// Pure time formatting helpers for playback scrubber elapsed and remaining labels.
enum PlayerTimeFormatter: Sendable {
    private static let maxFormattableSeconds: TimeInterval = 1_000_000_000

    /// Formats an elapsed time in seconds as `"M:SS"` or `"H:MM:SS"`, clamping invalid or negative values to `"0:00"`.
    static func formatElapsed(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else {
            return "0:00"
        }
        let totalSeconds = Int(min(seconds.rounded(.down), maxFormattableSeconds))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let remainingSeconds = totalSeconds % 60
        if hours > 0 {
            return "\(hours):\(twoDigits(minutes)):\(twoDigits(remainingSeconds))"
        }
        return "\(minutes):\(twoDigits(remainingSeconds))"
    }

    /// Formats remaining time as `"-M:SS"` / `"-H:MM:SS"`, or `"--:--"` when duration is unknown or non-positive.
    static func formatRemaining(currentTime: TimeInterval, duration: TimeInterval?) -> String {
        guard let duration, duration.isFinite, duration > 0 else {
            return "--:--"
        }
        let safeCurrent = (currentTime.isFinite && currentTime > 0) ? currentTime : 0
        let remaining = max(0, duration - safeCurrent)
        return "-\(formatElapsed(remaining))"
    }

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }
}

/// Always-dark immersive full-screen player surface with charcoal artwork-tinted backdrop,
/// centered rounded square artwork by default (or unobstructed 16:9 YouTube video slot on demand),
/// slim interactive scrubber, iconic 3-button transport row, hardware volume slider, and 3-icon utility bar.
struct FullScreenPlayerView: View {
    private enum ActivePlayerSheet: Identifiable {
        case upNext
        case addToPlaylist(Track)

        var id: String {
            switch self {
            case .upNext:
                return "upNext"
            case .addToPlaylist(let track):
                return "addToPlaylist:\(track.id)"
            }
        }
    }

    private struct StatusBadge {
        let symbolName: String
        let titleKey: String
    }

    private static let secondaryLabelColor = Color(
        red: 161.0 / 255.0,
        green: 161.0 / 255.0,
        blue: 170.0 / 255.0
    )

    private static let horizontalPadding: CGFloat = 28
    private static let charcoalScrimFloor: Double = 0.62

    @Bindable var coordinator: PlayerCoordinator
    @Bindable var libraryViewModel: LibraryViewModel
    let palette: ArtworkPalette
    let videoSlotSize: CGSize
    let headerHeight: CGFloat
    let onCollapse: @MainActor () -> Void
    let onInteractiveDragChanged: (@MainActor (CGFloat) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.openURL) private var openURL

    @State private var activeSheet: ActivePlayerSheet?
    @State private var isScrubbing = false
    @State private var scrubbingTime: TimeInterval = 0
    @State private var dragOffsetY: CGFloat = 0
    @State private var scrubFeedbackTrigger = false

    init(
        coordinator: PlayerCoordinator,
        libraryViewModel: LibraryViewModel,
        palette: ArtworkPalette,
        videoSlotSize: CGSize,
        headerHeight: CGFloat = PersistentVideoLayout.expandedHeaderHeight,
        onCollapse: @escaping @MainActor () -> Void,
        onInteractiveDragChanged: (@MainActor (CGFloat) -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.libraryViewModel = libraryViewModel
        self.palette = palette
        self.videoSlotSize = videoSlotSize
        self.headerHeight = headerHeight
        self.onCollapse = onCollapse
        self.onInteractiveDragChanged = onInteractiveDragChanged
    }

    private var isShowingExpandedYouTubeVideo: Bool {
        coordinator.isYouTubeSourceActive
            && coordinator.isVideoVisible
            && !coordinator.isPictureInPictureActive
    }

    var body: some View {
        GeometryReader { proxy in
            let containerSize = proxy.size
            let useScrollableControls = dynamicTypeSize.isAccessibilitySize || containerSize.height < 640

            ZStack {
                adaptiveBackdrop

                if let track = coordinator.currentTrack {
                    VStack(spacing: 0) {
                        headerGrabberBar
                            .frame(height: headerHeight)
                            .simultaneousGesture(collapseDragGesture)

                        Spacer()
                            .frame(height: PersistentVideoLayout.expandedMediaTopSpacing)

                        mediaStage(for: track, in: containerSize)
                            .simultaneousGesture(collapseDragGesture)

                        if useScrollableControls {
                            ScrollView(.vertical, showsIndicators: false) {
                                controlsStack(for: track, compactSpacing: true)
                                    .padding(.horizontal, Self.horizontalPadding)
                                    .padding(.top, 20)
                                    .padding(.bottom, 20)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            Spacer(minLength: 16)

                            controlsStack(for: track, compactSpacing: false)
                                .padding(.horizontal, Self.horizontalPadding)
                                .padding(.bottom, 12)
                        }
                    }
                    .frame(width: containerSize.width, height: containerSize.height, alignment: .top)
                    .offset(y: reduceMotion ? 0 : dragOffsetY)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .onChange(of: coordinator.currentTrack?.id) { _, _ in
            isScrubbing = false
            scrubbingTime = 0
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .upNext:
                UpNextQueueSheet(
                    coordinator: coordinator,
                    libraryViewModel: libraryViewModel
                )
            case .addToPlaylist(let track):
                AddToPlaylistSheet(
                    track: track,
                    viewModel: libraryViewModel
                )
            }
        }
    }

    // MARK: - Backdrop

    private var effectiveScrimOpacity: Double {
        if reduceTransparency || colorSchemeContrast == .increased {
            return max(0.84, palette.recommendedScrimOpacity)
        }
        return max(Self.charcoalScrimFloor, palette.recommendedScrimOpacity)
    }

    private var scrimBaseColor: Color {
        if colorSchemeContrast == .increased {
            return .black
        }
        let base = ArtworkPaletteBuilder.scrimBase
        return Color(red: base.red, green: base.green, blue: base.blue)
    }

    private var adaptiveBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(
                        red: palette.primary.red,
                        green: palette.primary.green,
                        blue: palette.primary.blue
                    ),
                    Color(
                        red: palette.secondary.red,
                        green: palette.secondary.green,
                        blue: palette.secondary.blue
                    )
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            scrimBaseColor
                .opacity(effectiveScrimOpacity)
        }
        .ignoresSafeArea()
    }

    // MARK: - Top Grabber

    private var headerGrabberBar: some View {
        HStack {
            Spacer()

            Button {
                onCollapse()
            } label: {
                Capsule()
                    .fill(Color.white.opacity(0.38))
                    .frame(width: 38, height: 5)
                    .frame(minWidth: 64, minHeight: AppMetrics.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(LocalizedStringKey("player.collapse"))

            Spacer()
        }
        .contentShape(Rectangle())
    }

    // MARK: - Media Stage

    @ViewBuilder
    private func mediaStage(for track: Track, in containerSize: CGSize) -> some View {
        if isShowingExpandedYouTubeVideo {
            // Transparent reserved slot matching `PersistentVideoLayout.expandedVideoFrame` 1:1.
            // Zero UI controls or overlays are ever placed over the hosted YouTube WKWebView.
            Color.clear
                .frame(width: videoSlotSize.width, height: videoSlotSize.height)
                .frame(maxWidth: .infinity)
        } else {
            let side = resolvedArtworkSide(in: containerSize)
            let isRestingPaused = !coordinator.isPlaying && !coordinator.isLoading

            ArtworkImageView(
                url: track.artworkURL,
                size: side,
                cornerRadius: 12
            )
            .shadow(color: Color.black.opacity(0.45), radius: 24, x: 0, y: 12)
            .scaleEffect(reduceMotion || !isRestingPaused ? 1.0 : 0.90)
            .animation(
                AppMotion.standardSpring(reduceMotion: reduceMotion),
                value: isRestingPaused
            )
            .frame(maxWidth: .infinity)
            .frame(height: side)
            .padding(.top, containerSize.height >= 700 ? 12 : 4)
        }
    }

    private func resolvedArtworkSide(in containerSize: CGSize) -> CGFloat {
        let safeWidth = containerSize.width.isFinite && containerSize.width > 0 ? containerSize.width : 375
        let safeHeight = containerSize.height.isFinite && containerSize.height > 0 ? containerSize.height : 667
        let horizontalMargin: CGFloat = dynamicTypeSize.isAccessibilitySize ? 40 : 52
        let widthBound = max(160, safeWidth - (horizontalMargin * 2))
        let heightFraction: CGFloat = dynamicTypeSize.isAccessibilitySize ? 0.28 : 0.35
        let heightBound = max(160, safeHeight * heightFraction)
        return min(widthBound, heightBound)
    }

    // MARK: - Controls Stack

    private func controlsStack(for track: Track, compactSpacing: Bool) -> some View {
        VStack(spacing: compactSpacing ? 20 : 26) {
            if let notice = coordinator.inlineNotice {
                inlineNoticeBanner(notice)
            }

            VStack(spacing: 18) {
                metadataAndActionsRow(for: track)
                scrubberSection(for: track)
            }

            transportControls

            VStack(spacing: compactSpacing ? 14 : 18) {
                SystemVolumeSliderView()
                bottomUtilityBar(for: track)
            }
        }
    }

    // MARK: - Inline Notice Banner

    private func inlineNoticeBanner(_ notice: PlaybackNotice) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let validatedFallbackURL = notice.fallbackYouTubeURL.flatMap {
            try? URLValidator.validate($0, policy: .webTopLevel)
        }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    if let failedTitle = notice.failedTrackTitle, !failedTitle.isEmpty {
                        Text(failedTitle)
                            .font(AppTypography.rowSubtitle.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text(LocalizedStringKey(notice.messageKey))
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    coordinator.dismissNotice()
                } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(
                            minWidth: AppMetrics.minTouchTarget,
                            minHeight: AppMetrics.minTouchTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(LocalizedStringKey("action.done"))
            }

            if let fallbackURL = validatedFallbackURL {
                Button {
                    openURL(fallbackURL)
                } label: {
                    Label(
                        LocalizedStringKey("action.open_on_youtube"),
                        systemImage: "arrow.up.right.square"
                    )
                    .font(AppTypography.rowSubtitle.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(minHeight: AppMetrics.minTouchTarget)
                    .background(Color.white.opacity(0.14), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.45), in: shape)
        .overlay {
            if colorSchemeContrast == .increased {
                shape
                    .strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Metadata & Overflow Options

    @ViewBuilder
    private func metadataAndActionsRow(for track: Track) -> some View {
        let isFavorite = libraryViewModel.favoriteTrackIDs.contains(track.id)

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                trackMetadata(for: track)
                overflowMenu(for: track, isFavorite: isFavorite)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .center, spacing: 12) {
                trackMetadata(for: track)
                    .frame(maxWidth: .infinity, alignment: .leading)

                overflowMenu(for: track, isFavorite: isFavorite)
            }
        }
    }

    private func trackMetadata(for track: Track) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(track.title)
                .font(AppTypography.playerTitle.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            Text(track.artistName)
                .font(AppTypography.rowBody)
                .foregroundStyle(Self.secondaryLabelColor)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func overflowMenu(for track: Track, isFavorite: Bool) -> some View {
        Menu {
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

            Button {
                activeSheet = .addToPlaylist(track)
            } label: {
                Label(
                    LocalizedStringKey("action.add_to_playlist"),
                    systemImage: "text.badge.plus"
                )
            }

            Divider()

            Button {
                coordinator.toggleShuffle()
            } label: {
                Label(
                    LocalizedStringKey("player.shuffle"),
                    systemImage: coordinator.isShuffled ? "checkmark" : "shuffle"
                )
            }

            Button {
                coordinator.cycleRepeatMode()
            } label: {
                Label(
                    repeatAccessibilityKey,
                    systemImage: repeatSymbolName
                )
            }

            if case .youTube(let videoID) = track.source {
                Divider()

                Button {
                    withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
                        coordinator.toggleVideoVisibility()
                    }
                } label: {
                    Label(
                        LocalizedStringKey(
                            coordinator.isVideoVisible ? "player.video.hide" : "player.video.show"
                        ),
                        systemImage: coordinator.isVideoVisible ? "photo.fill" : "play.rectangle.fill"
                    )
                }

                Button {
                    withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
                        coordinator.toggleFloatingVideo()
                    }
                } label: {
                    Label(
                        LocalizedStringKey("player.video.mini_window"),
                        systemImage: coordinator.isFloatingVideoEnabled ? "pip.fill" : "pip"
                    )
                }

                if let watchURL = YouTubeVideoIDValidator.watchURL(for: videoID) {
                    Button {
                        openURL(watchURL)
                    } label: {
                        Label(
                            LocalizedStringKey("action.open_on_youtube"),
                            systemImage: "arrow.up.right.square"
                        )
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(
                    minWidth: AppMetrics.minTouchTarget,
                    minHeight: AppMetrics.minTouchTarget
                )
                .contentShape(Circle())
        }
        .accessibilityLabel(LocalizedStringKey("action.more"))
    }

    // MARK: - Slim Scrubber & Timestamps

    private func scrubberSection(for track: Track) -> some View {
        let rawDuration = coordinator.duration ?? 0
        let effectiveDuration = (rawDuration.isFinite && rawDuration > 0) ? rawDuration : 0
        let displayedTime = isScrubbing ? scrubbingTime : coordinator.currentTime
        let safeCurrent = min(
            max(displayedTime.isFinite ? displayedTime : 0, 0),
            effectiveDuration > 0 ? effectiveDuration : 0
        )
        let progress = effectiveDuration > 0 ? (safeCurrent / effectiveDuration) : 0
        let badge = activeStatusBadge(for: track)

        return VStack(spacing: 6) {
            SlimScrubberBar(
                progress: progress,
                isEnabled: effectiveDuration > 0,
                isDragging: isScrubbing,
                reduceMotion: reduceMotion,
                elapsedText: PlayerTimeFormatter.formatElapsed(displayedTime),
                onScrubChanged: { fraction in
                    guard effectiveDuration > 0 else { return }
                    if !isScrubbing {
                        isScrubbing = true
                        scrubFeedbackTrigger.toggle()
                    }
                    scrubbingTime = fraction * effectiveDuration
                },
                onScrubEnded: { fraction in
                    guard effectiveDuration > 0 else { return }
                    let target = fraction * effectiveDuration
                    scrubbingTime = target
                    isScrubbing = false
                    coordinator.seek(to: target)
                    scrubFeedbackTrigger.toggle()
                },
                onAccessibilityAdjust: { deltaSeconds in
                    guard effectiveDuration > 0 else { return }
                    let target = min(max(coordinator.currentTime + deltaSeconds, 0), effectiveDuration)
                    coordinator.seek(to: target)
                }
            )
            .sensoryFeedback(.selection, trigger: scrubFeedbackTrigger)

            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 6) {
                    HStack {
                        Text(PlayerTimeFormatter.formatElapsed(displayedTime))
                        Spacer()
                        Text(
                            PlayerTimeFormatter.formatRemaining(
                                currentTime: displayedTime,
                                duration: coordinator.duration
                            )
                        )
                    }
                    .font(AppTypography.metadataMonospaced)
                    .foregroundStyle(Self.secondaryLabelColor)

                    if let badge {
                        statusPillView(badge)
                    }
                }
            } else {
                HStack(alignment: .center, spacing: 8) {
                    Text(PlayerTimeFormatter.formatElapsed(displayedTime))
                        .font(AppTypography.metadataMonospaced)
                        .foregroundStyle(Self.secondaryLabelColor)

                    Spacer(minLength: 4)

                    if let badge {
                        statusPillView(badge)
                    }

                    Spacer(minLength: 4)

                    Text(
                        PlayerTimeFormatter.formatRemaining(
                            currentTime: displayedTime,
                            duration: coordinator.duration
                        )
                    )
                    .font(AppTypography.metadataMonospaced)
                    .foregroundStyle(Self.secondaryLabelColor)
                }
            }
        }
    }

    private func activeStatusBadge(for track: Track) -> StatusBadge? {
        if coordinator.isPictureInPictureActive {
            return StatusBadge(symbolName: "pip.enter", titleKey: "player.pip.active_banner")
        }
        if case .directAudio(let url) = track.source {
            if url.isFileURL {
                return StatusBadge(symbolName: "waveform", titleKey: "player.badge.local_audio")
            }
            return StatusBadge(
                symbolName: "antenna.radiowaves.left.and.right",
                titleKey: "player.badge.direct_stream"
            )
        }
        if coordinator.isYouTubeSourceActive && coordinator.isVideoVisible {
            return StatusBadge(symbolName: "play.rectangle.fill", titleKey: "player.badge.video")
        }
        return nil
    }

    private func statusPillView(_ badge: StatusBadge) -> some View {
        Label(LocalizedStringKey(badge.titleKey), systemImage: badge.symbolName)
            .font(.caption2.weight(.medium))
            .foregroundStyle(Color.white.opacity(0.8))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Color.white.opacity(0.12),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
    }

    // MARK: - Transport Controls (3 Iconic Center Buttons)

    private var transportControls: some View {
        HStack(spacing: dynamicTypeSize.isAccessibilitySize ? 20 : 44) {
            previousButton
            playPauseButton
            nextButton
        }
        .frame(maxWidth: .infinity)
    }

    private var previousButton: some View {
        Button {
            coordinator.skipToPrevious()
        } label: {
            Image(systemName: "backward.fill")
                .font(.title.weight(.semibold))
                .foregroundStyle(
                    coordinator.hasActiveSession ? .white : Self.secondaryLabelColor
                )
                .frame(width: 56, height: 56)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!coordinator.hasActiveSession)
        .accessibilityLabel(LocalizedStringKey("player.previous"))
    }

    private var playPauseButton: some View {
        Button {
            coordinator.togglePlayPause()
        } label: {
            Group {
                if coordinator.isLoading {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: coordinator.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 68, height: 68)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playPauseAccessibilityKey)
    }

    private var nextButton: some View {
        Button {
            coordinator.skipToNext()
        } label: {
            Image(systemName: "forward.fill")
                .font(.title.weight(.semibold))
                .foregroundStyle(
                    coordinator.queue.hasNext ? .white : Self.secondaryLabelColor
                )
                .frame(width: 56, height: 56)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!coordinator.queue.hasNext)
        .accessibilityLabel(LocalizedStringKey("player.next"))
    }

    // MARK: - Bottom Utility Bar (3 Evenly Spaced Icons)

    private func bottomUtilityBar(for track: Track) -> some View {
        let isFavorite = libraryViewModel.favoriteTrackIDs.contains(track.id)

        return HStack {
            Spacer()

            if coordinator.isYouTubeSourceActive {
                Button {
                    withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
                        coordinator.toggleVideoVisibility()
                    }
                } label: {
                    Image(systemName: coordinator.isVideoVisible ? "play.rectangle.fill" : "play.rectangle")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(
                            coordinator.isVideoVisible ? AppColors.brandAccent : Color.white.opacity(0.75)
                        )
                        .frame(
                            width: AppMetrics.minTouchTarget,
                            height: AppMetrics.minTouchTarget
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    LocalizedStringKey(
                        coordinator.isVideoVisible ? "player.video.hide" : "player.video.show"
                    )
                )
                .accessibilityAddTraits(coordinator.isVideoVisible ? .isSelected : [])
            } else {
                Button {
                    libraryViewModel.toggleFavorite(track)
                } label: {
                    Image(systemName: isFavorite ? "heart.fill" : "heart")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(
                            isFavorite ? AppColors.brandAccent : Color.white.opacity(0.75)
                        )
                        .frame(
                            width: AppMetrics.minTouchTarget,
                            height: AppMetrics.minTouchTarget
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    LocalizedStringKey(isFavorite ? "action.unfavorite" : "action.favorite")
                )
            }

            Spacer()

            AirPlayRoutePickerView(
                tintColor: UIColor.white.withAlphaComponent(0.75)
            )

            Spacer()

            Button {
                activeSheet = .upNext
            } label: {
                Image(systemName: "list.bullet")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .frame(
                        width: AppMetrics.minTouchTarget,
                        height: AppMetrics.minTouchTarget
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(LocalizedStringKey("player.up_next.title"))

            Spacer()
        }
    }

    // MARK: - Helpers & Gesture

    private var playPauseAccessibilityKey: LocalizedStringKey {
        if coordinator.isLoading {
            return LocalizedStringKey("player.loading")
        }
        return LocalizedStringKey(coordinator.isPlaying ? "player.pause" : "player.play")
    }

    private var repeatSymbolName: String {
        switch coordinator.repeatMode {
        case .off, .all:
            return "repeat"
        case .one:
            return "repeat.1"
        }
    }

    private var repeatAccessibilityKey: LocalizedStringKey {
        switch coordinator.repeatMode {
        case .off:
            return LocalizedStringKey("player.repeat.off")
        case .all:
            return LocalizedStringKey("player.repeat.all")
        case .one:
            return LocalizedStringKey("player.repeat.one")
        }
    }

    private var collapseDragGesture: some Gesture {
        DragGesture(minimumDistance: 20, coordinateSpace: .global)
            .onChanged { value in
                guard value.translation.height > 0,
                      abs(value.translation.height) > abs(value.translation.width) * 1.5 else {
                    dragOffsetY = 0
                    onInteractiveDragChanged?(0)
                    return
                }
                let clamped = min(value.translation.height, 260)
                dragOffsetY = clamped
                onInteractiveDragChanged?(clamped)
            }
            .onEnded { value in
                let isDownwardVertical = value.translation.height > 0
                    && abs(value.translation.height) > abs(value.translation.width) * 1.5
                let shouldCollapse = isDownwardVertical
                    && (value.translation.height > 110 || value.predictedEndTranslation.height > 180)

                if shouldCollapse {
                    dragOffsetY = 0
                    onInteractiveDragChanged?(0)
                    onCollapse()
                } else {
                    withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
                        dragOffsetY = 0
                        onInteractiveDragChanged?(0)
                    }
                }
            }
    }
}

/// Slim, Apple Music-inspired interactive progress track with full 44 pt vertical hit area and VoiceOver adjustability.
private struct SlimScrubberBar: View {
    let progress: Double
    let isEnabled: Bool
    let isDragging: Bool
    let reduceMotion: Bool
    let elapsedText: String
    let onScrubChanged: @MainActor (Double) -> Void
    let onScrubEnded: @MainActor (Double) -> Void
    let onAccessibilityAdjust: @MainActor (TimeInterval) -> Void

    var body: some View {
        let clampedProgress = min(max(progress.isFinite ? progress : 0, 0), 1)
        let trackHeight: CGFloat = (isDragging && !reduceMotion) ? 10 : 7

        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.22))
                    .frame(height: trackHeight)

                Capsule()
                    .fill(Color.white.opacity(isEnabled ? 0.92 : 0.35))
                    .frame(width: max(trackHeight, width * clampedProgress), height: trackHeight)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .animation(
                AppMotion.standardSpring(reduceMotion: reduceMotion),
                value: isDragging
            )
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isEnabled else { return }
                        let fraction = min(max(value.location.x / width, 0), 1)
                        onScrubChanged(fraction)
                    }
                    .onEnded { value in
                        guard isEnabled else { return }
                        let fraction = min(max(value.location.x / width, 0), 1)
                        onScrubEnded(fraction)
                    }
            )
        }
        .frame(height: AppMetrics.minTouchTarget)
        .accessibilityElement()
        .accessibilityLabel(LocalizedStringKey("player.scrubber.label"))
        .accessibilityValue(elapsedText)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                onAccessibilityAdjust(10)
            case .decrement:
                onAccessibilityAdjust(-10)
            @unknown default:
                break
            }
        }
    }
}
