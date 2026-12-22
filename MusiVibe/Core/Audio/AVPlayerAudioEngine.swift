import AVFoundation
import Foundation

/// Non-isolated `NSObject` proxy observing `AVPlayerItem` end-of-track and mid-playback failure notifications.
private final class AVPlayerEndObserverProxy: NSObject {
    private let notificationCenter: NotificationCenter
    private let onEvent: @Sendable (PlaybackEngineEvent) -> Void

    init(
        notificationCenter: NotificationCenter,
        item: AVPlayerItem,
        onEvent: @escaping @Sendable (PlaybackEngineEvent) -> Void
    ) {
        self.notificationCenter = notificationCenter
        self.onEvent = onEvent
        super.init()

        notificationCenter.addObserver(
            self,
            selector: #selector(handleDidPlayToEndTime(_:)),
            name: AVPlayerItem.didPlayToEndTimeNotification,
            object: item
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(handleFailedToPlayToEndTime(_:)),
            name: AVPlayerItem.failedToPlayToEndTimeNotification,
            object: item
        )
    }

    deinit {
        notificationCenter.removeObserver(self)
    }

    func invalidate() {
        notificationCenter.removeObserver(self)
    }

    @objc private func handleDidPlayToEndTime(_ notification: Notification) {
        onEvent(.trackEnded)
    }

    @objc private func handleFailedToPlayToEndTime(_ notification: Notification) {
        let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
        let message = error?.localizedDescription ?? "AVPlayer failed to play to end"
        onEvent(.stateChanged(.failed(.playbackFailed(message))))
    }
}

/// Non-isolated RAII handle removing an `AVPlayer` periodic time observer on invalidation or deinit.
private final class AVPlayerTimeObserverHandle {
    private let player: AVPlayer
    private var token: Any?

    init(player: AVPlayer, token: Any) {
        self.player = player
        self.token = token
    }

    deinit {
        invalidate()
    }

    func invalidate() {
        guard let token else { return }
        self.token = nil
        player.removeTimeObserver(token)
    }
}

/// Native `AVPlayer` playback engine handling validated `.directAudio` track sources.
@MainActor
final class AVPlayerAudioEngine: PlaybackEngine {
    let events: AsyncStream<PlaybackEngineEvent>
    private let continuation: AsyncStream<PlaybackEngineEvent>.Continuation
    private let player: AVPlayer
    private let notificationCenter: NotificationCenter

    private var timeObserverHandle: AVPlayerTimeObserverHandle?
    private var itemStatusObservation: NSKeyValueObservation?
    private var timeControlStatusObservation: NSKeyValueObservation?
    private var endOfTrackProxy: AVPlayerEndObserverProxy?
    private(set) var currentTrackID: String?
    private var pendingAutoPlay: Bool = false
    private var playbackGeneration: UInt64 = 0

    init(
        player: AVPlayer = AVPlayer(),
        notificationCenter: NotificationCenter = .default
    ) {
        let (stream, continuation) = AsyncStream.makeStream(of: PlaybackEngineEvent.self)
        self.events = stream
        self.continuation = continuation
        self.player = player
        self.notificationCenter = notificationCenter
        self.player.automaticallyWaitsToMinimizeStalling = true
        self.player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        self.player.allowsExternalPlayback = true
    }

    deinit {
        continuation.finish()
    }

    func load(_ track: Track, autoPlay: Bool) {
        playbackGeneration &+= 1
        tearDownPlaybackObservers()
        currentTrackID = nil
        pendingAutoPlay = false

        guard case .directAudio(let rawURL) = track.source else {
            player.pause()
            player.replaceCurrentItem(with: nil)
            continuation.yield(.stateChanged(.failed(.invalidSource)))
            return
        }

        guard let validatedURL = try? URLValidator.validate(rawURL, policy: .directAudioPublicHTTPS) else {
            player.pause()
            player.replaceCurrentItem(with: nil)
            continuation.yield(.stateChanged(.failed(.invalidSource)))
            return
        }

        if validatedURL.isFileURL {
            let filePath = validatedURL.path(percentEncoded: false)
            guard FileManager.default.fileExists(atPath: filePath) else {
                player.pause()
                player.replaceCurrentItem(with: nil)
                continuation.yield(.stateChanged(.failed(.mediaUnavailable)))
                return
            }
        }

        currentTrackID = track.id
        pendingAutoPlay = autoPlay
        continuation.yield(.stateChanged(.loading))

        let item = AVPlayerItem(url: validatedURL)
        let generation = playbackGeneration

        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            let status = observedItem.status
            let errorDescription = observedItem.error?.localizedDescription
            Task { @MainActor [weak self] in
                self?.handleItemStatusChange(
                    status,
                    errorDescription: errorDescription,
                    generation: generation
                )
            }
        }

        timeControlStatusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] observedPlayer, _ in
            let controlStatus = observedPlayer.timeControlStatus
            Task { @MainActor [weak self] in
                self?.handleTimeControlStatusChange(controlStatus, generation: generation)
            }
        }

        endOfTrackProxy = AVPlayerEndObserverProxy(
            notificationCenter: notificationCenter,
            item: item
        ) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleItemTerminalEvent(event, generation: generation)
            }
        }

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        let token = player.addPeriodicTimeObserver(
            forInterval: interval,
            queue: .main
        ) { [weak self] time in
            let seconds = CMTimeGetSeconds(time)
            Task { @MainActor [weak self] in
                self?.handlePeriodicTime(seconds: seconds, generation: generation)
            }
        }
        timeObserverHandle = AVPlayerTimeObserverHandle(player: player, token: token)

        // Replace directly without an intermediate `nil` item so iOS keeps the background audio assertion alive across tracks.
        player.replaceCurrentItem(with: item)
        if autoPlay {
            player.play()
        } else {
            player.pause()
        }
    }

    func play() {
        guard player.currentItem != nil else { return }
        pendingAutoPlay = true
        player.play()
    }

    func pause() {
        pendingAutoPlay = false
        player.pause()
    }

    func seek(to time: TimeInterval) {
        guard player.currentItem != nil, time.isFinite else { return }
        let clamped = Self.clampedSeekTime(time, duration: currentDurationSeconds)
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        let generation = playbackGeneration
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            guard finished else { return }
            Task { @MainActor [weak self] in
                self?.handleSeekCompleted(seconds: clamped, generation: generation)
            }
        }
    }

    func stop() {
        playbackGeneration &+= 1
        tearDownPlaybackObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)
        currentTrackID = nil
        pendingAutoPlay = false
        continuation.yield(.stateChanged(.idle))
    }

    /// Clamps a requested seek position to `[0, duration]` (or `>= 0` when duration is unknown/non-positive).
    nonisolated static func clampedSeekTime(_ time: TimeInterval, duration: TimeInterval?) -> TimeInterval {
        guard time.isFinite else { return 0 }
        let nonNegative = max(0, time)
        if let duration, duration.isFinite, duration > 0 {
            return min(nonNegative, duration)
        }
        return nonNegative
    }

    // MARK: - Private Helpers

    private var currentDurationSeconds: TimeInterval? {
        guard let duration = player.currentItem?.duration,
              duration.isNumeric,
              !duration.isIndefinite else {
            return nil
        }
        let seconds = CMTimeGetSeconds(duration)
        guard seconds.isFinite, seconds > 0 else {
            return nil
        }
        return seconds
    }

    private func handleItemStatusChange(
        _ status: AVPlayerItem.Status,
        errorDescription: String?,
        generation: UInt64
    ) {
        guard generation == playbackGeneration else { return }

        switch status {
        case .readyToPlay:
            let currentSeconds = CMTimeGetSeconds(player.currentTime())
            let safeSeconds = (currentSeconds.isFinite && currentSeconds >= 0) ? currentSeconds : 0
            continuation.yield(.progress(currentTime: safeSeconds, duration: currentDurationSeconds))
            if pendingAutoPlay {
                player.play()
            } else {
                continuation.yield(.stateChanged(.paused))
            }
        case .failed:
            pendingAutoPlay = false
            let message = errorDescription ?? "AVPlayer failed to load media"
            continuation.yield(.stateChanged(.failed(.playbackFailed(message))))
        case .unknown:
            break
        @unknown default:
            break
        }
    }

    private func handleTimeControlStatusChange(
        _ status: AVPlayer.TimeControlStatus,
        generation: UInt64
    ) {
        guard generation == playbackGeneration, player.currentItem != nil else { return }

        switch status {
        case .playing:
            continuation.yield(.stateChanged(.playing))
        case .paused:
            if player.currentItem?.status != .failed {
                continuation.yield(.stateChanged(.paused))
            }
        case .waitingToPlayAtSpecifiedRate:
            continuation.yield(.stateChanged(.loading))
        @unknown default:
            break
        }
    }

    private func handlePeriodicTime(seconds: TimeInterval, generation: UInt64) {
        guard generation == playbackGeneration, seconds.isFinite, seconds >= 0 else { return }
        continuation.yield(.progress(currentTime: seconds, duration: currentDurationSeconds))
    }

    private func handleSeekCompleted(seconds: TimeInterval, generation: UInt64) {
        guard generation == playbackGeneration, seconds.isFinite, seconds >= 0 else { return }
        continuation.yield(.progress(currentTime: seconds, duration: currentDurationSeconds))
    }

    private func handleItemTerminalEvent(_ event: PlaybackEngineEvent, generation: UInt64) {
        guard generation == playbackGeneration else { return }
        if case .stateChanged(.failed) = event {
            pendingAutoPlay = false
        }
        continuation.yield(event)
    }

    private func tearDownPlaybackObservers() {
        timeObserverHandle?.invalidate()
        timeObserverHandle = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        timeControlStatusObservation?.invalidate()
        timeControlStatusObservation = nil
        endOfTrackProxy?.invalidate()
        endOfTrackProxy = nil
    }
}
