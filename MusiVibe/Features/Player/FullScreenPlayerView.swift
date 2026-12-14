import SwiftUI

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

/// Always-dark immersive full-screen player surface with adaptive WCAG-backed backdrop,
/// deterministic media slot matching `PersistentVideoLayout`, interactive scrubber,
/// and `GlassEffectContainer` transport controls.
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

    private static let secondaryLabelColor = Color(
        red: 161.0 / 255.0,
        green: 161.0 / 255.0,
        blue: 170.0 / 255.0
    )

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

    var body: some View {
        ZStack {
            adaptiveBackdrop

            if let track = coordinator.currentTrack {
                VStack(spacing: 0) {
                    headerBar
                        .frame(height: headerHeight)
                        .padding(.horizontal, AppMetrics.screenHorizontalPadding)
                        .simultaneousGesture(collapseDragGesture)

                    Spacer()
                        .frame(height: PersistentVideoLayout.expandedMediaTopSpacing)

                    mediaStage(for: track)
                        .frame(maxWidth: .infinity)
                        .frame(height: videoSlotSize.height)
                        .simultaneousGesture(collapseDragGesture)

                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 20) {
                            if let notice = coordinator.inlineNotice {
                                inlineNoticeBanner(notice)
                            }

                            metadataAndActionsRow(for: track)

                            scrubberSection

                            transportControls

                            footerActionsSection
                        }
                        .padding(.horizontal, AppMetrics.screenHorizontalPadding)
                        .padding(.top, 20)
                        .padding(.bottom, 24)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .offset(y: reduceMotion ? 0 : dragOffsetY)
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
            return max(0.78, palette.recommendedScrimOpacity)
        }
        return palette.recommendedScrimOpacity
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

    // MARK: - Top Bar

    private var headerBar: some View {
        HStack {
            Button {
                onCollapse()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(
                        width: AppMetrics.minTouchTarget,
                        height: AppMetrics.minTouchTarget
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .musivibeGlass(.interactiveClear, in: Circle())
            .accessibilityLabel(LocalizedStringKey("player.collapse"))

            Spacer()

            Capsule()
                .fill(Color.white.opacity(0.35))
                .frame(width: 36, height: 5)
                .accessibilityHidden(true)

            Spacer()

            AirPlayRoutePickerView()
                .musivibeGlass(.interactiveClear, in: Circle())
        }
        .contentShape(Rectangle())
    }

    // MARK: - Media Stage

    @ViewBuilder
    private func mediaStage(for track: Track) -> some View {
        switch track.source {
        case .youTube where coordinator.isVideoVisible && !coordinator.isPictureInPictureActive:
            // Transparent reserved slot matching `PersistentVideoLayout.expandedVideoFrame` 1:1.
            // Zero UI controls or overlays are ever placed over the hosted YouTube WKWebView.
            Color.clear
                .frame(width: videoSlotSize.width, height: videoSlotSize.height)

        case .youTube where coordinator.isPictureInPictureActive:
            let labelAllowance: CGFloat = dynamicTypeSize.isAccessibilitySize ? 96 : 40
            let artworkSide = min(videoSlotSize.width, max(64, videoSlotSize.height - labelAllowance))
            VStack(spacing: 10) {
                ArtworkImageView(
                    url: track.artworkURL,
                    size: artworkSide,
                    cornerRadius: AppMetrics.cardCornerRadius
                )

                Label(
                    LocalizedStringKey("player.pip.active_banner"),
                    systemImage: "pip.enter"
                )
                .font(AppTypography.metadataMonospaced)
                .foregroundStyle(Self.secondaryLabelColor)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, AppMetrics.screenHorizontalPadding)
            }

        case .youTube, .directAudio:
            ArtworkImageView(
                url: track.artworkURL,
                size: min(videoSlotSize.width, videoSlotSize.height),
                cornerRadius: AppMetrics.cardCornerRadius
            )
            .shadow(color: Color.black.opacity(0.35), radius: 18, x: 0, y: 10)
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

    // MARK: - Metadata & Actions

    @ViewBuilder
    private func metadataAndActionsRow(for track: Track) -> some View {
        let isFavorite = libraryViewModel.favoriteTrackIDs.contains(track.id)

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                trackMetadata(for: track)

                HStack(spacing: 12) {
                    favoriteButton(for: track, isFavorite: isFavorite)
                    overflowMenu(for: track)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .center, spacing: 8) {
                trackMetadata(for: track)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 4) {
                    favoriteButton(for: track, isFavorite: isFavorite)
                    overflowMenu(for: track)
                }
            }
        }
    }

    private func trackMetadata(for track: Track) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(track.title)
                .font(AppTypography.playerTitle)
                .foregroundStyle(.white)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            Text(track.artistName)
                .font(AppTypography.rowSubtitle)
                .foregroundStyle(Self.secondaryLabelColor)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func favoriteButton(for track: Track, isFavorite: Bool) -> some View {
        Button {
            libraryViewModel.toggleFavorite(track)
        } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.title3.weight(.semibold))
                .foregroundStyle(isFavorite ? AppColors.brandAccent : .white)
                .frame(
                    minWidth: AppMetrics.minTouchTarget,
                    minHeight: AppMetrics.minTouchTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            LocalizedStringKey(isFavorite ? "action.unfavorite" : "action.favorite")
        )
    }

    private func overflowMenu(for track: Track) -> some View {
        Menu {
            Button {
                activeSheet = .addToPlaylist(track)
            } label: {
                Label(
                    LocalizedStringKey("action.add_to_playlist"),
                    systemImage: "text.badge.plus"
                )
            }

            if case .youTube(let videoID) = track.source,
               let watchURL = YouTubeVideoIDValidator.watchURL(for: videoID) {
                Button {
                    openURL(watchURL)
                } label: {
                    Label(
                        LocalizedStringKey("action.open_on_youtube"),
                        systemImage: "arrow.up.right.square"
                    )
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
                .contentShape(Rectangle())
        }
        .accessibilityLabel(LocalizedStringKey("action.more"))
    }

    // MARK: - Scrubber

    private var scrubberSection: some View {
        let rawDuration = coordinator.duration ?? 0
        let effectiveDuration = (rawDuration.isFinite && rawDuration > 0) ? rawDuration : 0
        let sliderUpperBound = effectiveDuration > 0 ? effectiveDuration : 1
        let displayedTime = isScrubbing ? scrubbingTime : coordinator.currentTime
        let safeSliderValue = min(
            max(displayedTime.isFinite ? displayedTime : 0, 0),
            sliderUpperBound
        )

        return VStack(spacing: 6) {
            Slider(
                value: Binding(
                    get: { safeSliderValue },
                    set: { newValue in
                        scrubbingTime = newValue
                        if !isScrubbing {
                            coordinator.seek(to: newValue)
                        }
                    }
                ),
                in: 0...sliderUpperBound,
                label: {
                    Text(LocalizedStringKey("player.scrubber.label"))
                },
                onEditingChanged: { editing in
                    if editing {
                        scrubbingTime = coordinator.currentTime
                        isScrubbing = true
                        scrubFeedbackTrigger.toggle()
                    } else if isScrubbing {
                        isScrubbing = false
                        coordinator.seek(to: scrubbingTime)
                        scrubFeedbackTrigger.toggle()
                    }
                }
            )
            .disabled(effectiveDuration <= 0)
            .tint(.white)
            .sensoryFeedback(.selection, trigger: scrubFeedbackTrigger)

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
        }
    }

    // MARK: - Transport Controls

    private var transportControls: some View {
        GlassEffectContainer(spacing: 12) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 12) {
                    HStack(spacing: 16) {
                        previousButton
                        playPauseButton
                        nextButton
                    }

                    HStack(spacing: 20) {
                        shuffleButton
                        repeatButton
                    }
                }
            } else {
                HStack(spacing: 12) {
                    shuffleButton
                    previousButton
                    playPauseButton
                    nextButton
                    repeatButton
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var shuffleButton: some View {
        Button {
            coordinator.toggleShuffle()
        } label: {
            Image(systemName: "shuffle")
                .font(.body.weight(.semibold))
                .foregroundStyle(coordinator.isShuffled ? AppColors.brandAccent : .white)
                .frame(
                    width: AppMetrics.minTouchTarget,
                    height: AppMetrics.minTouchTarget
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .musivibeGlass(.interactiveClear, in: Circle())
        .accessibilityLabel(LocalizedStringKey("player.shuffle"))
        .accessibilityAddTraits(coordinator.isShuffled ? .isSelected : [])
    }

    private var previousButton: some View {
        Button {
            coordinator.skipToPrevious()
        } label: {
            Image(systemName: "backward.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(
                    coordinator.hasActiveSession ? .white : Self.secondaryLabelColor
                )
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!coordinator.hasActiveSession)
        .musivibeGlass(.interactiveClear, in: Circle())
        .accessibilityLabel(LocalizedStringKey("player.previous"))
    }

    private var playPauseButton: some View {
        Button {
            coordinator.togglePlayPause()
        } label: {
            Group {
                if coordinator.isLoading {
                    ProgressView()
                        .tint(.white)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: coordinator.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 64, height: 64)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .musivibeGlass(.interactiveClear, in: Circle())
        .accessibilityLabel(playPauseAccessibilityKey)
    }

    private var nextButton: some View {
        Button {
            coordinator.skipToNext()
        } label: {
            Image(systemName: "forward.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(
                    coordinator.queue.hasNext ? .white : Self.secondaryLabelColor
                )
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!coordinator.queue.hasNext)
        .musivibeGlass(.interactiveClear, in: Circle())
        .accessibilityLabel(LocalizedStringKey("player.next"))
    }

    private var repeatButton: some View {
        Button {
            coordinator.cycleRepeatMode()
        } label: {
            Image(systemName: repeatSymbolName)
                .font(.body.weight(.semibold))
                .foregroundStyle(
                    coordinator.repeatMode == .off ? .white : AppColors.brandAccent
                )
                .frame(
                    width: AppMetrics.minTouchTarget,
                    height: AppMetrics.minTouchTarget
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .musivibeGlass(.interactiveClear, in: Circle())
        .accessibilityLabel(repeatAccessibilityKey)
        .accessibilityAddTraits(coordinator.repeatMode == .off ? [] : .isSelected)
    }

    // MARK: - Video Mode & Up Next Footer

    private var footerActionsSection: some View {
        GlassEffectContainer(spacing: 12) {
            VStack(spacing: 12) {
                if coordinator.isYouTubeSourceActive {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(spacing: 10) {
                            videoModeToggleButton
                            floatingVideoToggleButton
                        }
                    } else {
                        HStack(spacing: 10) {
                            videoModeToggleButton
                            floatingVideoToggleButton
                        }
                    }
                }

                upNextFooterButton
            }
        }
    }

    private var videoModeToggleButton: some View {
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
            .font(AppTypography.rowSubtitle.weight(.semibold))
            .foregroundStyle(coordinator.isVideoVisible ? AppColors.brandAccent : .white)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .frame(
                minWidth: AppMetrics.minTouchTarget,
                minHeight: AppMetrics.minTouchTarget
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .musivibeGlass(.interactiveClear, in: Capsule())
        .accessibilityAddTraits(coordinator.isVideoVisible ? .isSelected : [])
    }

    private var floatingVideoToggleButton: some View {
        Button {
            withAnimation(AppMotion.standardSpring(reduceMotion: reduceMotion)) {
                coordinator.toggleFloatingVideo()
            }
        } label: {
            Label(
                LocalizedStringKey("player.video.mini_window"),
                systemImage: coordinator.isFloatingVideoEnabled ? "pip.fill" : "pip"
            )
            .font(AppTypography.rowSubtitle.weight(.semibold))
            .foregroundStyle(coordinator.isFloatingVideoEnabled ? AppColors.brandAccent : .white)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .frame(
                minWidth: AppMetrics.minTouchTarget,
                minHeight: AppMetrics.minTouchTarget
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .musivibeGlass(.interactiveClear, in: Capsule())
        .accessibilityAddTraits(coordinator.isFloatingVideoEnabled ? .isSelected : [])
    }

    private var upNextFooterButton: some View {
        Button {
            activeSheet = .upNext
        } label: {
            Label(
                LocalizedStringKey("player.up_next.title"),
                systemImage: "list.bullet"
            )
            .font(AppTypography.rowSubtitle.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .frame(
                minWidth: AppMetrics.minTouchTarget,
                minHeight: AppMetrics.minTouchTarget
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .musivibeGlass(.interactiveClear, in: Capsule())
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
