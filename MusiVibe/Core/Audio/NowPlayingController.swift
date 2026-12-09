import Foundation
import MediaPlayer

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
    func setNowPlayingInfo(_ info: [String: Any]?)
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

/// System implementation driving `MPNowPlayingInfoCenter.default()` and `MPRemoteCommandCenter.shared()`.
@MainActor
final class SystemNowPlayingPlatformAdapter: NowPlayingPlatformAdapter {
    private var registeredTokens: RegisteredCommandTokens?

    func setNowPlayingInfo(_ info: [String: Any]?) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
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
        registeredTokens = Self.registerTargets(on: commandCenter, onCommand: onCommand)

        commandCenter.playCommand.isEnabled = true
        commandCenter.pauseCommand.isEnabled = true
        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.nextTrackCommand.isEnabled = hasNext
        commandCenter.previousTrackCommand.isEnabled = hasPrevious
        commandCenter.changePlaybackPositionCommand.isEnabled = allowPositionScrubbing
    }

    func tearDownRemoteCommands() {
        removeRegisteredTargets()

        let commandCenter = MPRemoteCommandCenter.shared()
        commandCenter.playCommand.isEnabled = false
        commandCenter.pauseCommand.isEnabled = false
        commandCenter.togglePlayPauseCommand.isEnabled = false
        commandCenter.nextTrackCommand.isEnabled = false
        commandCenter.previousTrackCommand.isEnabled = false
        commandCenter.changePlaybackPositionCommand.isEnabled = false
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

/// Coordinates Now Playing metadata updates and system remote playback commands.
@MainActor
final class NowPlayingController: NowPlayingControlling {
    let commands: AsyncStream<RemotePlaybackCommand>
    private let continuation: AsyncStream<RemotePlaybackCommand>.Continuation
    private let adapter: any NowPlayingPlatformAdapter

    private(set) var isActive: Bool = false
    private(set) var mode: NowPlayingMode = .fullControl
    private(set) var hasNext: Bool = false
    private(set) var hasPrevious: Bool = false
    private(set) var lastSnapshot: NowPlayingSnapshot?

    init(adapter: any NowPlayingPlatformAdapter = SystemNowPlayingPlatformAdapter()) {
        let (stream, continuation) = AsyncStream.makeStream(of: RemotePlaybackCommand.self)
        self.commands = stream
        self.continuation = continuation
        self.adapter = adapter
    }

    deinit {
        continuation.finish()
    }

    func setActive(_ active: Bool, mode: NowPlayingMode) {
        self.isActive = active
        self.mode = mode
        applyRemoteCommandConfiguration()
    }

    func update(with snapshot: NowPlayingSnapshot?) {
        lastSnapshot = snapshot
        guard let snapshot else {
            adapter.setNowPlayingInfo(nil)
            return
        }
        adapter.setNowPlayingInfo(Self.buildNowPlayingInfo(from: snapshot))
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
        adapter.setNowPlayingInfo(nil)
        adapter.tearDownRemoteCommands()
    }

    nonisolated static func buildNowPlayingInfo(from snapshot: NowPlayingSnapshot) -> [String: Any] {
        let elapsed = snapshot.elapsedTime.isFinite ? max(0, snapshot.elapsedTime) : 0
        let rate = snapshot.playbackRate.isFinite ? max(0, snapshot.playbackRate) : 0

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: snapshot.title,
            MPMediaItemPropertyArtist: snapshot.artistName,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: rate
        ]

        if let duration = snapshot.duration, duration.isFinite, duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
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
}
