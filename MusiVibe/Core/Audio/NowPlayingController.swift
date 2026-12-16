import Foundation
import MediaPlayer
import UIKit

/// Main-actor contract coordinating Lock Screen, Control Center, and headphone media controls.
@MainActor
protocol NowPlayingControlling: AnyObject {
    var commands: AsyncStream<RemotePlaybackCommand> { get }
    func setActive(_ active: Bool, mode: NowPlayingMode)
    func update(with snapshot: NowPlayingSnapshot?)
    func updateQueueAvailability(hasNext: Bool, hasPrevious: Bool)
    func clear()
}

/// Testable boundary around `MPNowPlayingInfoCenter` and `MPRemoteCommandCenter`.
@MainActor
protocol NowPlayingPlatformAdapter: AnyObject {
    func setNowPlayingInfo(_ info: [String: Any]?, playbackState: MPNowPlayingPlaybackState)
    func configureRemoteCommands(
        isActive: Bool,
        allowPositionScrubbing: Bool,
        hasNext: Bool,
        hasPrevious: Bool,
        onCommand: @escaping @Sendable (RemotePlaybackCommand) -> Void
    )
    func tearDownRemoteCommands()
}

private struct RegisteredCommandTokens {
    let play: Any
    let pause: Any
    let togglePlayPause: Any
    let nextTrack: Any
    let previousTrack: Any
    let changePlaybackPosition: Any
}

/// Non-isolated RAII canceller for in-flight artwork loads on deallocation.
private final class ArtworkLoadTaskHolder {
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

/// System implementation driving `MPNowPlayingInfoCenter.default()` and `MPRemoteCommandCenter.shared()`.
@MainActor
final class SystemNowPlayingPlatformAdapter: NowPlayingPlatformAdapter {
    private var registeredTokens: RegisteredCommandTokens?

    func setNowPlayingInfo(_ info: [String: Any]?, playbackState: MPNowPlayingPlaybackState) {
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = playbackState
    }

    func configureRemoteCommands(
        isActive: Bool,
        allowPositionScrubbing: Bool,
        hasNext: Bool,
        hasPrevious: Bool,
        onCommand: @escaping @Sendable (RemotePlaybackCommand) -> Void
    ) {
        guard isActive else {
            tearDownRemoteCommands()
            return
        }

        removeRegisteredTargets()

        let commandCenter = MPRemoteCommandCenter.shared()
        disableUnusedCommands(on: commandCenter)
        registeredTokens = Self.registerTargets(on: commandCenter, onCommand: onCommand)
        UIApplication.shared.beginReceivingRemoteControlEvents()

        commandCenter.playCommand.isEnabled = true
        commandCenter.pauseCommand.isEnabled = true
        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.nextTrackCommand.isEnabled = hasNext
        commandCenter.previousTrackCommand.isEnabled = hasPrevious
        commandCenter.changePlaybackPositionCommand.isEnabled = allowPositionScrubbing
    }

    func tearDownRemoteCommands() {
        removeRegisteredTargets()
        UIApplication.shared.endReceivingRemoteControlEvents()

        let commandCenter = MPRemoteCommandCenter.shared()
        commandCenter.playCommand.isEnabled = false
        commandCenter.pauseCommand.isEnabled = false
        commandCenter.togglePlayPauseCommand.isEnabled = false
        commandCenter.nextTrackCommand.isEnabled = false
        commandCenter.previousTrackCommand.isEnabled = false
        commandCenter.changePlaybackPositionCommand.isEnabled = false
        disableUnusedCommands(on: commandCenter)
    }

    private func disableUnusedCommands(on commandCenter: MPRemoteCommandCenter) {
        commandCenter.stopCommand.isEnabled = false
        commandCenter.skipForwardCommand.isEnabled = false
        commandCenter.skipBackwardCommand.isEnabled = false
        commandCenter.seekForwardCommand.isEnabled = false
        commandCenter.seekBackwardCommand.isEnabled = false
        commandCenter.ratingCommand.isEnabled = false
        commandCenter.likeCommand.isEnabled = false
        commandCenter.dislikeCommand.isEnabled = false
        commandCenter.bookmarkCommand.isEnabled = false
        commandCenter.changePlaybackRateCommand.isEnabled = false
        commandCenter.changeRepeatModeCommand.isEnabled = false
        commandCenter.changeShuffleModeCommand.isEnabled = false
    }

    private func removeRegisteredTargets() {
        guard let tokens = registeredTokens else { return }
        let commandCenter = MPRemoteCommandCenter.shared()
        commandCenter.playCommand.removeTarget(tokens.play)
        commandCenter.pauseCommand.removeTarget(tokens.pause)
        commandCenter.togglePlayPauseCommand.removeTarget(tokens.togglePlayPause)
        commandCenter.nextTrackCommand.removeTarget(tokens.nextTrack)
        commandCenter.previousTrackCommand.removeTarget(tokens.previousTrack)
        commandCenter.changePlaybackPositionCommand.removeTarget(tokens.changePlaybackPosition)
        registeredTokens = nil
    }

    /// Creates remote command handler closures in a nonisolated context so MediaPlayer callbacks
    /// running off the main thread never trigger a `@MainActor` executor assertion.
    private nonisolated static func registerTargets(
        on commandCenter: MPRemoteCommandCenter,
        onCommand: @escaping @Sendable (RemotePlaybackCommand) -> Void
    ) -> RegisteredCommandTokens {
        let play = commandCenter.playCommand.addTarget { _ in
            onCommand(.play)
            return .success
        }
        let pause = commandCenter.pauseCommand.addTarget { _ in
            onCommand(.pause)
            return .success
        }
        let togglePlayPause = commandCenter.togglePlayPauseCommand.addTarget { _ in
            onCommand(.togglePlayPause)
            return .success
        }
        let nextTrack = commandCenter.nextTrackCommand.addTarget { _ in
            onCommand(.nextTrack)
            return .success
        }
        let previousTrack = commandCenter.previousTrackCommand.addTarget { _ in
            onCommand(.previousTrack)
            return .success
        }
        let changePlaybackPosition = commandCenter.changePlaybackPositionCommand.addTarget { event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent,
                  positionEvent.positionTime.isFinite,
                  positionEvent.positionTime >= 0 else {
                return .commandFailed
            }
            onCommand(.changePlaybackPosition(positionEvent.positionTime))
            return .success
        }

        return RegisteredCommandTokens(
            play: play,
            pause: pause,
            togglePlayPause: togglePlayPause,
            nextTrack: nextTrack,
            previousTrack: previousTrack,
            changePlaybackPosition: changePlaybackPosition
        )
    }
}

/// Coordinates exclusive MusiVibe Now Playing metadata, artwork, playback state, and system remote commands.
@MainActor
final class NowPlayingController: NowPlayingControlling {
    typealias ArtworkDataLoader = @Sendable (URL) async -> Data?

    let commands: AsyncStream<RemotePlaybackCommand>
    private let continuation: AsyncStream<RemotePlaybackCommand>.Continuation
    private let adapter: any NowPlayingPlatformAdapter
    private let artworkDataLoader: ArtworkDataLoader

    private(set) var isActive: Bool = false
    private(set) var mode: NowPlayingMode = .fullControl
    private(set) var hasNext: Bool = false
    private(set) var hasPrevious: Bool = false
    private(set) var lastSnapshot: NowPlayingSnapshot?

    private var cachedArtworkURL: URL?
    private var cachedArtworkImage: UIImage?
    private var inFlightArtworkURL: URL?
    private var failedArtworkURL: URL?
    private var artworkRequestGeneration: UInt64 = 0
    private let artworkTaskHolder = ArtworkLoadTaskHolder()

    init(
        adapter: any NowPlayingPlatformAdapter = SystemNowPlayingPlatformAdapter(),
        artworkDataLoader: ArtworkDataLoader? = nil
    ) {
        let (stream, continuation) = AsyncStream.makeStream(of: RemotePlaybackCommand.self)
        self.commands = stream
        self.continuation = continuation
        self.adapter = adapter
        self.artworkDataLoader = artworkDataLoader ?? Self.defaultArtworkDataLoader
    }

    deinit {
        continuation.finish()
    }

    func setActive(_ active: Bool, mode: NowPlayingMode) {
        self.isActive = active
        self.mode = mode
        applyRemoteCommandConfiguration()
        if !active {
            artworkRequestGeneration &+= 1
            artworkTaskHolder.cancel()
            inFlightArtworkURL = nil
            failedArtworkURL = nil
        }
    }

    func update(with snapshot: NowPlayingSnapshot?) {
        lastSnapshot = snapshot
        guard let snapshot else {
            resetArtworkState()
            adapter.setNowPlayingInfo(nil, playbackState: .stopped)
            return
        }

        let validatedArtworkURL = ArtworkURLResolver.validatedURL(from: snapshot.artworkURL)
        let currentArtwork = resolvedMediaItemArtwork(for: validatedArtworkURL)
        let playbackState = Self.playbackState(for: snapshot)
        adapter.setNowPlayingInfo(
            Self.buildNowPlayingInfo(from: snapshot, artwork: currentArtwork),
            playbackState: playbackState
        )

        guard let validatedArtworkURL else {
            resetArtworkState()
            return
        }

        if validatedArtworkURL == cachedArtworkURL
            || validatedArtworkURL == inFlightArtworkURL
            || validatedArtworkURL == failedArtworkURL {
            return
        }

        loadArtwork(for: validatedArtworkURL)
    }

    func updateQueueAvailability(hasNext: Bool, hasPrevious: Bool) {
        self.hasNext = hasNext
        self.hasPrevious = hasPrevious
        if isActive {
            applyRemoteCommandConfiguration()
        }
    }

    func clear() {
        isActive = false
        lastSnapshot = nil
        hasNext = false
        hasPrevious = false
        resetArtworkState()
        adapter.setNowPlayingInfo(nil, playbackState: .stopped)
        adapter.tearDownRemoteCommands()
    }

    nonisolated static func playbackState(for snapshot: NowPlayingSnapshot?) -> MPNowPlayingPlaybackState {
        guard let snapshot else {
            return .stopped
        }
        guard snapshot.playbackRate.isFinite, snapshot.playbackRate > 0 else {
            return .paused
        }
        return .playing
    }

    nonisolated static func buildNowPlayingInfo(
        from snapshot: NowPlayingSnapshot,
        artwork: MPMediaItemArtwork? = nil
    ) -> [String: Any] {
        let elapsed = snapshot.elapsedTime.isFinite ? max(0, snapshot.elapsedTime) : 0
        let rate = snapshot.playbackRate.isFinite ? max(0, snapshot.playbackRate) : 0

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: snapshot.title,
            MPMediaItemPropertyArtist: snapshot.artistName,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: rate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]

        if let duration = snapshot.duration, duration.isFinite, duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }

        if let artwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }

        return info
    }

    private var allowPositionScrubbing: Bool {
        switch mode {
        case .fullControl:
            return true
        case .coordinatedWebView:
            return false
        }
    }

    private func applyRemoteCommandConfiguration() {
        guard isActive else {
            adapter.tearDownRemoteCommands()
            return
        }

        let continuation = self.continuation
        adapter.configureRemoteCommands(
            isActive: true,
            allowPositionScrubbing: allowPositionScrubbing,
            hasNext: hasNext,
            hasPrevious: hasPrevious
        ) { command in
            continuation.yield(command)
        }
    }

    private func resolvedMediaItemArtwork(for url: URL?) -> MPMediaItemArtwork? {
        guard let url, url == cachedArtworkURL, let image = cachedArtworkImage else {
            return nil
        }
        return Self.makeMediaItemArtwork(from: image)
    }

    private func resetArtworkState() {
        artworkRequestGeneration &+= 1
        artworkTaskHolder.cancel()
        cachedArtworkURL = nil
        cachedArtworkImage = nil
        inFlightArtworkURL = nil
        failedArtworkURL = nil
    }

    private func loadArtwork(for url: URL) {
        artworkRequestGeneration &+= 1
        let generation = artworkRequestGeneration
        let loader = artworkDataLoader
        cachedArtworkURL = nil
        cachedArtworkImage = nil
        failedArtworkURL = nil
        inFlightArtworkURL = url

        artworkTaskHolder.replace(with: Task { @MainActor [weak self] in
            let data = await loader(url)
            guard let self,
                  !Task.isCancelled,
                  self.artworkRequestGeneration == generation else {
                return
            }

            self.inFlightArtworkURL = nil

            guard let data,
                  let image = UIImage(data: data),
                  let activeSnapshot = self.lastSnapshot,
                  ArtworkURLResolver.validatedURL(from: activeSnapshot.artworkURL) == url else {
                self.failedArtworkURL = url
                return
            }

            self.cachedArtworkURL = url
            self.cachedArtworkImage = image
            let artwork = Self.makeMediaItemArtwork(from: image)
            self.adapter.setNowPlayingInfo(
                Self.buildNowPlayingInfo(from: activeSnapshot, artwork: artwork),
                playbackState: Self.playbackState(for: activeSnapshot)
            )
        })
    }

    private nonisolated static func makeMediaItemArtwork(from image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in
            image
        }
    }

    private nonisolated static func defaultArtworkDataLoader(for url: URL) async -> Data? {
        guard let validated = ArtworkURLResolver.validatedURL(from: url) else {
            return nil
        }
        if validated.isFileURL {
            return try? Data(contentsOf: validated)
        }
        var request = URLRequest(url: validated)
        request.timeoutInterval = 10
        request.cachePolicy = .returnCacheDataElseLoad
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            return data
        } catch {
            return nil
        }
    }
}
