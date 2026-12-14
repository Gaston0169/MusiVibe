import Foundation

/// Typed errors produced by playback engines and the playback coordinator.
enum PlaybackError: Error, Equatable, Sendable {
    case notEmbeddable(videoID: String)
    case mediaUnavailable
    case invalidSource
    case networkUnavailable
    case playbackFailed(String)

    /// Localization key in `Localizable.xcstrings` describing the error.
    var messageKey: String {
        switch self {
        case .notEmbeddable:
            return "player.error.not_embeddable"
        case .mediaUnavailable:
            return "player.error.media_unavailable"
        case .invalidSource:
            return "player.error.invalid_source"
        case .networkUnavailable:
            return "player.error.network_unavailable"
        case .playbackFailed:
            return "player.error.playback_failed"
        }
    }
}

/// High-level playback lifecycle state for the active track.
enum PlaybackState: Equatable, Sendable {
    case idle
    case loading
    case playing
    case paused
    case failed(PlaybackError)
}

/// Repeat behavior applied when advancing past the end of a track or queue.
enum RepeatMode: String, CaseIterable, Equatable, Sendable {
    case off
    case all
    case one

    /// Cycles repeat modes in Apple Music order: `.off` -> `.all` -> `.one` -> `.off`.
    func next() -> RepeatMode {
        switch self {
        case .off:
            return .all
        case .all:
            return .one
        case .one:
            return .off
        }
    }
}

/// Events emitted asynchronously by a concrete `PlaybackEngine`.
enum PlaybackEngineEvent: Equatable, Sendable {
    case stateChanged(PlaybackState)
    case progress(currentTime: TimeInterval, duration: TimeInterval?)
    case trackEnded
    case pictureInPictureChanged(Bool)
}

/// Main-actor contract implemented by every audio/video playback engine.
@MainActor
protocol PlaybackEngine: AnyObject {
    var events: AsyncStream<PlaybackEngineEvent> { get }
    func load(_ track: Track, autoPlay: Bool)
    func play()
    func pause()
    func seek(to time: TimeInterval)
    func stop()
}

/// Normalized audio route change reasons reported by `AudioSessionManager`.
enum PlaybackRouteReason: Equatable, Sendable {
    case oldDeviceUnavailable
    case newDeviceAvailable
    case other
}

/// Normalized audio session lifecycle events reported by `AudioSessionManager`.
enum AudioSessionEvent: Equatable, Sendable {
    case interruptionBegan
    case interruptionEnded(shouldResume: Bool)
    case routeChanged(PlaybackRouteReason)
    case mediaServicesWereReset
}

/// Strategy used by `NowPlayingController` to coordinate system media controls.
enum NowPlayingMode: Equatable, Sendable {
    case fullControl
    case coordinatedWebView
}

/// Metadata snapshot pushed to `MPNowPlayingInfoCenter`.
struct NowPlayingSnapshot: Equatable, Sendable {
    let title: String
    let artistName: String
    let duration: TimeInterval?
    let elapsedTime: TimeInterval
    let playbackRate: Double
    let artworkURL: URL?

    init(
        title: String,
        artistName: String,
        duration: TimeInterval? = nil,
        elapsedTime: TimeInterval,
        playbackRate: Double,
        artworkURL: URL? = nil
    ) {
        self.title = title
        self.artistName = artistName
        self.duration = duration
        self.elapsedTime = elapsedTime
        self.playbackRate = playbackRate
        self.artworkURL = artworkURL
    }
}

/// Remote control actions received from Lock Screen, Control Center, or headphones.
enum RemotePlaybackCommand: Equatable, Sendable {
    case play
    case pause
    case togglePlayPause
    case nextTrack
    case previousTrack
    case changePlaybackPosition(TimeInterval)
}

/// Non-blocking inline notice displayed by the player UI (e.g. non-embeddable fallback).
struct PlaybackNotice: Equatable, Sendable {
    let messageKey: String
    let fallbackYouTubeURL: URL?
    let failedTrackTitle: String?

    init(
        messageKey: String,
        fallbackYouTubeURL: URL? = nil,
        failedTrackTitle: String? = nil
    ) {
        self.messageKey = messageKey
        self.fallbackYouTubeURL = fallbackYouTubeURL
        self.failedTrackTitle = failedTrackTitle
    }
}
