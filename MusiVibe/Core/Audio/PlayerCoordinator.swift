import Foundation
import Observation
import WebKit

/// Non-isolated RAII container cancelling event-listener tasks automatically on deallocation or teardown.
private final class CancellableTaskBag {
    private var tasks: [Task<Void, Never>] = []

    deinit {
        cancelAll()
    }

    func add(_ task: Task<Void, Never>) {
        tasks.append(task)
    }

    func cancelAll() {
        for task in tasks {
            task.cancel()
        }
        tasks.removeAll()
    }
}

/// Non-isolated RAII holder cancelling a single replaceable task on deallocation.
private final class SingleTaskCanceller {
    private var task: Task<Void, Never>?

    deinit {
        cancel()
    }

    func replace(with newTask: Task<Void, Never>?) {
        task?.cancel()
        task = newTask
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}

/// Single source of truth for MusiVibe audio/video playback, queue orchestration,
/// system session/Now Playing coordination, non-embeddable auto-skip, and history recording.
@MainActor
@Observable
final class PlayerCoordinator {
    private let youTubeEngine: any PlaybackEngine
    private let directAudioEngine: any PlaybackEngine
    private let audioSessionManager: any AudioSessionManaging
    private let nowPlayingController: any NowPlayingControlling
    private let libraryRepository: any LibraryRepositoryProtocol
    private let onListeningHistoryUpdated: (@MainActor () -> Void)?

    private(set) var currentTrack: Track? = nil
    private(set) var playbackState: PlaybackState = .idle
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval? = nil
    private(set) var queue: PlaybackQueueManager = PlaybackQueueManager()
    private(set) var isPictureInPictureActive: Bool = false
    var isPlayerExpanded: Bool = false
    var isVideoVisible: Bool = false
    var isFloatingVideoEnabled: Bool = false
    private(set) var inlineNotice: PlaybackNotice? = nil

    private enum ActiveEngineKind: Equatable {
        case youTube
        case directAudio
    }

    @ObservationIgnored private var activeEngineKind: ActiveEngineKind? = nil
    @ObservationIgnored private var wasPlayingBeforeInterruption: Bool = false
    @ObservationIgnored private var wasPlayingYouTubeBeforeBackground: Bool = false
    @ObservationIgnored private var skippedUnplayableTrackIDs: Set<String> = []
    @ObservationIgnored private var recordedPlaySessionID: UUID? = nil
    @ObservationIgnored private var currentPlaySessionID: UUID? = nil
    @ObservationIgnored private var lastPublishedHasNext: Bool? = nil
    @ObservationIgnored private var lastPublishedHasPrevious: Bool? = nil
    @ObservationIgnored private let taskBag = CancellableTaskBag()
    @ObservationIgnored private let nowPlayingReassertCanceller = SingleTaskCanceller()

    var isPlaying: Bool { playbackState == .playing }
    var isLoading: Bool { playbackState == .loading }
    var upNextTracks: [Track] { queue.upNextTracks }
    var repeatMode: RepeatMode { queue.repeatMode }
    var isShuffled: Bool { queue.isShuffled }
    var hasActiveSession: Bool { currentTrack != nil }
    var isYouTubeSourceActive: Bool {
        guard case .youTube = currentTrack?.source else {
            return false
        }
        return true
    }
    var youTubeWebView: WKWebView? { (youTubeEngine as? YouTubePlayerEngine)?.webView }

    init(
        youTubeEngine: any PlaybackEngine,
        directAudioEngine: any PlaybackEngine,
        audioSessionManager: any AudioSessionManaging,
        nowPlayingController: any NowPlayingControlling,
        libraryRepository: any LibraryRepositoryProtocol,
        onListeningHistoryUpdated: (@MainActor () -> Void)? = nil
    ) {
        self.youTubeEngine = youTubeEngine
        self.directAudioEngine = directAudioEngine
        self.audioSessionManager = audioSessionManager
        self.nowPlayingController = nowPlayingController
        self.libraryRepository = libraryRepository
        self.onListeningHistoryUpdated = onListeningHistoryUpdated

        startEventListeners()
    }

    // MARK: - Playback Controls

    func play(tracks: [Track], startingAt index: Int = 0) {
        skippedUnplayableTrackIDs.removeAll()
        wasPlayingBeforeInterruption = false
        inlineNotice = nil

        if let track = queue.play(tracks: tracks, startingAt: index) {
            startTrack(track, autoPlay: true)
        } else {
            stop()
        }
    }

    func play(_ track: Track) {
        play(tracks: [track], startingAt: 0)
    }

    func playInOrder(tracks: [Track], startingAt index: Int = 0) {
        if queue.isShuffled {
            queue.toggleShuffle()
        }
        play(tracks: tracks, startingAt: index)
    }

    func playShuffled(tracks: [Track], startingAt index: Int? = nil) {
        guard !tracks.isEmpty else {
            stop()
            return
        }
        if !queue.isShuffled {
            queue.toggleShuffle()
        }
        let startIndex = index ?? Int.random(in: tracks.indices)
        play(tracks: tracks, startingAt: startIndex)
    }

    func playOrResume() {
        guard let track = currentTrack else { return }
        try? audioSessionManager.activateForPlayback()

        switch playbackState {
        case .idle, .failed:
            startTrack(track, autoPlay: true)
        case .loading, .playing, .paused:
            if playbackState == .paused,
               let duration,
               duration.isFinite,
               duration > 0,
               currentTime >= max(0, duration - 0.25) {
                currentTime = 0
                activeEngine?.seek(to: 0)
            }
            if let activeEngineKind {
                nowPlayingController.setActive(true, mode: Self.nowPlayingMode(for: activeEngineKind))
                syncNowPlayingQueueAvailability()
                syncNowPlaying()
            }
            activeEngine?.play()
        }
    }

    func pause() {
        wasPlayingBeforeInterruption = false
        wasPlayingYouTubeBeforeBackground = false
        activeEngine?.pause()
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            playOrResume()
        }
    }

    func seek(to time: TimeInterval) {
        guard currentTrack != nil, time.isFinite else { return }
        let clamped = AVPlayerAudioEngine.clampedSeekTime(time, duration: duration)
        currentTime = clamped
        activeEngine?.seek(to: clamped)
        syncNowPlayingQueueAvailability(force: false)
        syncNowPlaying()
    }

    func skipToNext() {
        skippedUnplayableTrackIDs.removeAll()
        inlineNotice = nil

        if let nextTrack = queue.advance(userInitiated: true) {
            startTrack(nextTrack, autoPlay: true)
        } else {
            syncNowPlayingQueueAvailability()
        }
    }

    func skipToPrevious() {
        skippedUnplayableTrackIDs.removeAll()
        inlineNotice = nil

        switch queue.previous(currentTime: currentTime) {
        case .none:
            return
        case .restartCurrent:
            seek(to: 0)
        case .playTrack(let track):
            startTrack(track, autoPlay: true)
        }
    }

    // MARK: - Queue Controls

    func insertNext(_ track: Track) {
        let wasEmpty = (currentTrack == nil)
        queue.insertNext(track)
        if wasEmpty {
            skippedUnplayableTrackIDs.removeAll()
            inlineNotice = nil
            startTrack(track, autoPlay: true)
        } else {
            syncNowPlayingQueueAvailability()
        }
    }

    func appendToQueue(_ track: Track) {
        let wasEmpty = (currentTrack == nil)
        queue.append(track)
        if wasEmpty {
            skippedUnplayableTrackIDs.removeAll()
            inlineNotice = nil
            startTrack(track, autoPlay: true)
        } else {
            syncNowPlayingQueueAvailability()
        }
    }

    func moveUpNext(fromOffsets: IndexSet, toOffset: Int) {
        queue.moveUpNext(fromOffsets: fromOffsets, toOffset: toOffset)
        syncNowPlayingQueueAvailability()
    }

    func removeFromUpNext(at offset: Int) {
        queue.removeFromUpNext(at: offset)
        syncNowPlayingQueueAvailability()
    }

    func jumpToUpNext(at offset: Int) {
        skippedUnplayableTrackIDs.removeAll()
        inlineNotice = nil

        if let track = queue.jumpToUpNext(at: offset) {
            startTrack(track, autoPlay: true)
        }
    }

    func toggleShuffle() {
        queue.toggleShuffle()
        syncNowPlayingQueueAvailability()
    }

    func cycleRepeatMode() {
        queue.cycleRepeatMode()
        syncNowPlayingQueueAvailability()
    }

    func dismissNotice() {
        inlineNotice = nil
    }

    /// Toggles YouTube video visibility inside the player. Hiding video also hides the compact floating window.
    func toggleVideoVisibility() {
        isVideoVisible.toggle()
        if !isVideoVisible {
            isFloatingVideoEnabled = false
        }
    }

    /// Toggles the optional compact floating video window when the player is collapsed.
    func toggleFloatingVideo() {
        isFloatingVideoEnabled.toggle()
        if isFloatingVideoEnabled {
            isVideoVisible = true
        }
    }

    func hideFloatingVideo() {
        isFloatingVideoEnabled = false
    }

    /// Removes a deleted local track from Up Next and stops/advances playback if it was currently playing.
    func handleTrackDeleted(trackID: String) {
        for offset in queue.upNextTracks.indices.reversed()
        where queue.upNextTracks[offset].id == trackID {
            queue.removeFromUpNext(at: offset)
        }

        if currentTrack?.id == trackID {
            if queue.hasNext {
                skipToNext()
            } else {
                stop()
            }
        } else if hasActiveSession {
            syncNowPlayingQueueAvailability()
        }
    }

    func stop() {
        nowPlayingReassertCanceller.cancel()
        activeEngineKind = nil
        youTubeEngine.stop()
        directAudioEngine.stop()
        currentTrack = nil
        playbackState = .idle
        currentTime = 0
        duration = nil
        isPictureInPictureActive = false
        isPlayerExpanded = false
        isFloatingVideoEnabled = false
        wasPlayingBeforeInterruption = false
        wasPlayingYouTubeBeforeBackground = false
        skippedUnplayableTrackIDs.removeAll()
        currentPlaySessionID = nil
        recordedPlaySessionID = nil
        lastPublishedHasNext = nil
        lastPublishedHasPrevious = nil
        inlineNotice = nil
        queue.clear()
        nowPlayingController.clear()
        audioSessionManager.deactivate()
    }

    func tearDown() {
        nowPlayingReassertCanceller.cancel()
        taskBag.cancelAll()
    }

    /// Re-asserts audio session and Now Playing ownership when the scene resigns active (e.g. Lock button or App Switcher).
    func handleSceneWillResignActive() {
        guard hasActiveSession, let activeEngineKind else {
            return
        }
        if activeEngineKind == .youTube, (isPlaying || isLoading), !isPictureInPictureActive {
            wasPlayingYouTubeBeforeBackground = true
        }
        if isPlaying || isLoading {
            try? audioSessionManager.activateForPlayback()
        }
        nowPlayingController.setActive(true, mode: Self.nowPlayingMode(for: activeEngineKind))
        syncNowPlayingQueueAvailability()
        syncNowPlaying()
    }

    /// Re-asserts audio session and MusiVibe Now Playing ownership when moving to background or locking the screen.
    func handleSceneDidEnterBackground() {
        guard hasActiveSession, let activeEngineKind else {
            nowPlayingController.clear()
            return
        }
        if activeEngineKind == .youTube, (isPlaying || isLoading), !isPictureInPictureActive {
            wasPlayingYouTubeBeforeBackground = true
        }
        if isPlaying || isLoading {
            try? audioSessionManager.activateForPlayback()
        }
        nowPlayingController.setActive(true, mode: Self.nowPlayingMode(for: activeEngineKind))
        syncNowPlayingQueueAvailability()
        syncNowPlaying()
    }

    /// Re-syncs audio session, MusiVibe Now Playing ownership, and YouTube playback state upon returning active.
    func handleSceneDidBecomeActive() {
        guard hasActiveSession, let activeEngineKind else {
            return
        }
        if isPlaying || isLoading {
            try? audioSessionManager.activateForPlayback()
        }
        nowPlayingController.setActive(true, mode: Self.nowPlayingMode(for: activeEngineKind))
        syncNowPlayingQueueAvailability()
        syncNowPlaying()
        if activeEngineKind == .youTube {
            (youTubeEngine as? YouTubePlayerEngine)?.syncPlaybackState()
            if wasPlayingYouTubeBeforeBackground {
                wasPlayingYouTubeBeforeBackground = false
                playOrResume()
            }
        }
    }

    // MARK: - Private Routing & Event Handling

    private var activeEngine: (any PlaybackEngine)? {
        guard let activeEngineKind else { return nil }
        return engine(for: activeEngineKind)
    }

    private func engine(for kind: ActiveEngineKind) -> any PlaybackEngine {
        switch kind {
        case .youTube:
            return youTubeEngine
        case .directAudio:
            return directAudioEngine
        }
    }

    private static func engineKind(for source: PlaybackSource) -> ActiveEngineKind {
        switch source {
        case .youTube:
            return .youTube
        case .directAudio:
            return .directAudio
        }
    }

    private static func nowPlayingMode(for kind: ActiveEngineKind) -> NowPlayingMode {
        switch kind {
        case .youTube:
            return .coordinatedWebView
        case .directAudio:
            return .fullControl
        }
    }

    private func startEventListeners() {
        taskBag.add(Task { @MainActor [weak self] in
            guard let stream = self?.youTubeEngine.events else { return }
            for await event in stream {
                guard !Task.isCancelled, let self else { break }
                self.handleEngineEvent(event, from: .youTube)
            }
        })

        taskBag.add(Task { @MainActor [weak self] in
            guard let stream = self?.directAudioEngine.events else { return }
            for await event in stream {
                guard !Task.isCancelled, let self else { break }
                self.handleEngineEvent(event, from: .directAudio)
            }
        })

        taskBag.add(Task { @MainActor [weak self] in
            guard let stream = self?.audioSessionManager.events else { return }
            for await event in stream {
                guard !Task.isCancelled, let self else { break }
                self.handleAudioSessionEvent(event)
            }
        })

        taskBag.add(Task { @MainActor [weak self] in
            guard let stream = self?.nowPlayingController.commands else { return }
            for await command in stream {
                guard !Task.isCancelled, let self else { break }
                self.handleRemoteCommand(command)
            }
        })
    }

    private func startTrack(_ track: Track, autoPlay: Bool) {
        nowPlayingReassertCanceller.cancel()
        let targetKind = Self.engineKind(for: track.source)

        if let previousKind = activeEngineKind, previousKind != targetKind {
            // Update `activeEngineKind` before stopping the previous engine so any `.idle`
            // event emitted by `stop()` is discarded as stale, and clear Now Playing to
            // prevent stale metadata or remote commands across source switches.
            activeEngineKind = targetKind
            engine(for: previousKind).stop()
            nowPlayingController.clear()
        } else {
            activeEngineKind = targetKind
        }

        wasPlayingBeforeInterruption = false
        wasPlayingYouTubeBeforeBackground = false
        currentTrack = track
        currentTime = 0
        duration = track.durationSeconds
        playbackState = .loading
        isPictureInPictureActive = false
        currentPlaySessionID = UUID()
        recordedPlaySessionID = nil

        try? audioSessionManager.activateForPlayback()
        nowPlayingController.setActive(true, mode: Self.nowPlayingMode(for: targetKind))
        syncNowPlayingQueueAvailability()
        syncNowPlaying()

        engine(for: targetKind).load(track, autoPlay: autoPlay)
    }

    private func handleEngineEvent(_ event: PlaybackEngineEvent, from sourceKind: ActiveEngineKind) {
        guard sourceKind == activeEngineKind else {
            return
        }

        switch event {
        case .stateChanged(let newState):
            switch newState {
            case .failed(let error):
                wasPlayingYouTubeBeforeBackground = false
                if case .notEmbeddable(let videoID) = error {
                    handleNotEmbeddable(videoID: videoID)
                } else {
                    playbackState = .failed(error)
                    inlineNotice = PlaybackNotice(
                        messageKey: error.messageKey,
                        fallbackYouTubeURL: nil,
                        failedTrackTitle: currentTrack?.title
                    )
                    syncNowPlaying()
                }

            case .playing:
                playbackState = .playing
                skippedUnplayableTrackIDs.removeAll()
                recordCurrentTrackPlayIfNeeded()
                nowPlayingController.setActive(true, mode: Self.nowPlayingMode(for: sourceKind))
                syncNowPlayingQueueAvailability()
                syncNowPlaying()
                if sourceKind == .youTube {
                    scheduleNowPlayingOwnershipReassertion()
                }

            case .paused, .loading, .idle:
                playbackState = newState
                syncNowPlaying()
            }

        case .progress(let time, let reportedDuration):
            currentTime = time.isFinite ? max(0, time) : 0
            if let reportedDuration, reportedDuration.isFinite, reportedDuration > 0 {
                duration = reportedDuration
            }
            syncNowPlayingQueueAvailability(force: false)
            syncNowPlaying()

        case .trackEnded:
            if let nextTrack = queue.advance(userInitiated: false) {
                startTrack(nextTrack, autoPlay: true)
            } else {
                wasPlayingYouTubeBeforeBackground = false
                playbackState = .paused
                if let duration {
                    currentTime = duration
                }
                syncNowPlaying()
            }

        case .pictureInPictureChanged(let active):
            isPictureInPictureActive = active
            if active {
                wasPlayingYouTubeBeforeBackground = false
            }
        }
    }

    private func handleNotEmbeddable(videoID: String) {
        let failedTrack = currentTrack
        let resolvedVideoID: String
        if !videoID.isEmpty {
            resolvedVideoID = videoID
        } else if case .youTube(let sourceVideoID) = failedTrack?.source {
            resolvedVideoID = sourceVideoID
        } else {
            resolvedVideoID = ""
        }

        let error = PlaybackError.notEmbeddable(videoID: resolvedVideoID)
        inlineNotice = PlaybackNotice(
            messageKey: error.messageKey,
            fallbackYouTubeURL: YouTubeVideoIDValidator.watchURL(for: resolvedVideoID),
            failedTrackTitle: failedTrack?.title
        )

        if let failedID = failedTrack?.id {
            skippedUnplayableTrackIDs.insert(failedID)
        }

        let previousQueue = queue
        var visitedIndices: Set<Int> = []
        if let startIndex = queue.currentIndex {
            visitedIndices.insert(startIndex)
        }

        while let candidate = queue.advance(userInitiated: true) {
            if let index = queue.currentIndex, !visitedIndices.insert(index).inserted {
                break
            }
            if !skippedUnplayableTrackIDs.contains(candidate.id) {
                startTrack(candidate, autoPlay: true)
                return
            }
        }

        queue = previousQueue
        wasPlayingYouTubeBeforeBackground = false
        playbackState = .failed(error)
        syncNowPlaying()
    }

    private func handleAudioSessionEvent(_ event: AudioSessionEvent) {
        switch event {
        case .interruptionBegan:
            wasPlayingBeforeInterruption = isPlaying
            wasPlayingYouTubeBeforeBackground = false
            if isPlaying {
                activeEngine?.pause()
            }

        case .interruptionEnded(let shouldResume):
            let shouldAutoResume = wasPlayingBeforeInterruption && shouldResume
            wasPlayingBeforeInterruption = false
            if shouldAutoResume {
                playOrResume()
            }

        case .routeChanged(.oldDeviceUnavailable):
            wasPlayingBeforeInterruption = false
            wasPlayingYouTubeBeforeBackground = false
            if isPlaying || isLoading {
                activeEngine?.pause()
            }

        case .routeChanged(.newDeviceAvailable), .routeChanged(.other):
            break

        case .mediaServicesWereReset:
            guard hasActiveSession, let activeEngineKind else {
                nowPlayingController.clear()
                return
            }
            if isPlaying || isLoading {
                try? audioSessionManager.activateForPlayback()
            }
            nowPlayingController.setActive(true, mode: Self.nowPlayingMode(for: activeEngineKind))
            syncNowPlayingQueueAvailability()
            syncNowPlaying()
        }
    }

    private func handleRemoteCommand(_ command: RemotePlaybackCommand) {
        switch command {
        case .play:
            playOrResume()
        case .pause:
            pause()
        case .togglePlayPause:
            togglePlayPause()
        case .nextTrack:
            skipToNext()
        case .previousTrack:
            skipToPrevious()
        case .changePlaybackPosition(let time):
            seek(to: time)
        }
    }

    private func recordCurrentTrackPlayIfNeeded() {
        guard let track = currentTrack,
              let sessionID = currentPlaySessionID,
              recordedPlaySessionID != sessionID else {
            return
        }

        recordedPlaySessionID = sessionID
        if (try? libraryRepository.recordPlay(track)) != nil {
            onListeningHistoryUpdated?()
        }
    }

    private func syncNowPlaying() {
        guard let track = currentTrack else {
            nowPlayingController.update(with: nil)
            return
        }

        let snapshot = NowPlayingSnapshot(
            title: track.title,
            artistName: track.artistName,
            duration: duration ?? track.durationSeconds,
            elapsedTime: currentTime,
            playbackRate: isPlaying ? 1.0 : 0.0,
            artworkURL: track.artworkURL
        )
        nowPlayingController.update(with: snapshot)
    }

    private var effectiveHasPrevious: Bool {
        queue.hasPrevious
            || (currentTime.isFinite && currentTime > PlaybackQueueManager.previousTrackRestartThreshold)
    }

    private func syncNowPlayingQueueAvailability(force: Bool = true) {
        let nextAvailable = queue.hasNext
        let previousAvailable = effectiveHasPrevious
        guard force
            || lastPublishedHasNext != nextAvailable
            || lastPublishedHasPrevious != previousAvailable
        else {
            return
        }
        lastPublishedHasNext = nextAvailable
        lastPublishedHasPrevious = previousAvailable
        nowPlayingController.updateQueueAvailability(
            hasNext: nextAvailable,
            hasPrevious: previousAvailable
        )
    }

    /// Re-publishes MusiVibe Now Playing state shortly after WebKit video playback begins
    /// so iOS WebKit's internal HTML5 media session cannot overwrite MusiVibe's Lock Screen card.
    private func scheduleNowPlayingOwnershipReassertion() {
        let sessionID = currentPlaySessionID
        nowPlayingReassertCanceller.replace(with: Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return
            }
            guard let self,
                  !Task.isCancelled,
                  self.hasActiveSession,
                  self.currentPlaySessionID == sessionID,
                  let activeKind = self.activeEngineKind else {
                return
            }
            self.nowPlayingController.setActive(true, mode: Self.nowPlayingMode(for: activeKind))
            self.syncNowPlayingQueueAvailability()
            self.syncNowPlaying()
        })
    }
}
