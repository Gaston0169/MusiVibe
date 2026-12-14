import AVFoundation
import CoreFoundation
import Foundation

/// Main-actor contract for managing the app's `AVAudioSession` lifecycle and system audio events.
@MainActor
protocol AudioSessionManaging: AnyObject {
    var events: AsyncStream<AudioSessionEvent> { get }
    var isActive: Bool { get }
    func activateForPlayback() throws
    func deactivate()
}

/// Testable boundary around `AVAudioSession.sharedInstance()` configuration and activation.
@MainActor
protocol AudioSessionActivating: AnyObject {
    func configurePlaybackCategory() throws
    func setSessionActive(_ active: Bool, notifyOthers: Bool) throws
}

/// Default `AVAudioSession` adapter configured for dedicated long-form music playback.
@MainActor
final class SystemAudioSessionAdapter: AudioSessionActivating {
    func configurePlaybackCategory() throws {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playback,
                mode: .default,
                policy: .longFormAudio,
                options: []
            )
        } catch {
            try session.setCategory(.playback, mode: .default, options: [])
        }
    }

    func setSessionActive(_ active: Bool, notifyOthers: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        if active {
            try session.setActive(true)
        } else {
            let options: AVAudioSession.SetActiveOptions = notifyOthers ? [.notifyOthersOnDeactivation] : []
            try session.setActive(false, options: options)
        }
    }
}

/// Non-isolated `NSObject` observer bridging `NotificationCenter` audio callbacks into an `AsyncStream`.
private final class AudioSessionNotificationProxy: NSObject {
    private let notificationCenter: NotificationCenter
    private let continuation: AsyncStream<AudioSessionEvent>.Continuation

    init(
        notificationCenter: NotificationCenter,
        continuation: AsyncStream<AudioSessionEvent>.Continuation
    ) {
        self.notificationCenter = notificationCenter
        self.continuation = continuation
        super.init()

        notificationCenter.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(handleRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: nil
        )
        notificationCenter.addObserver(
            self,
            selector: #selector(handleMediaServicesReset(_:)),
            name: AVAudioSession.mediaServicesWereResetNotification,
            object: nil
        )
    }

    deinit {
        notificationCenter.removeObserver(self)
    }

    @objc private func handleInterruption(_ notification: Notification) {
        if let event = AudioSessionManager.parseInterruption(notification.userInfo) {
            continuation.yield(event)
        }
    }

    @objc private func handleRouteChange(_ notification: Notification) {
        if let event = AudioSessionManager.parseRouteChange(notification.userInfo) {
            continuation.yield(event)
        }
    }

    @objc private func handleMediaServicesReset(_ notification: Notification) {
        continuation.yield(.mediaServicesWereReset)
    }
}

/// Manages `.playback` audio session activation, interruption events, and route changes.
@MainActor
final class AudioSessionManager: AudioSessionManaging {
    let events: AsyncStream<AudioSessionEvent>
    private let continuation: AsyncStream<AudioSessionEvent>.Continuation
    private let adapter: any AudioSessionActivating
    private let notificationProxy: AudioSessionNotificationProxy

    private(set) var isActive: Bool = false

    init(
        adapter: any AudioSessionActivating = SystemAudioSessionAdapter(),
        notificationCenter: NotificationCenter = .default
    ) {
        let (stream, continuation) = AsyncStream.makeStream(of: AudioSessionEvent.self)
        self.events = stream
        self.continuation = continuation
        self.adapter = adapter
        self.notificationProxy = AudioSessionNotificationProxy(
            notificationCenter: notificationCenter,
            continuation: continuation
        )
    }

    deinit {
        continuation.finish()
    }

    func activateForPlayback() throws {
        try adapter.configurePlaybackCategory()
        try adapter.setSessionActive(true, notifyOthers: false)
        isActive = true
    }

    func deactivate() {
        guard isActive else { return }
        try? adapter.setSessionActive(false, notifyOthers: true)
        isActive = false
    }

    nonisolated static func parseInterruption(_ userInfo: [AnyHashable: Any]?) -> AudioSessionEvent? {
        guard let userInfo,
              let rawType = uintValue(from: userInfo[AVAudioSessionInterruptionTypeKey]),
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
            return nil
        }

        switch type {
        case .began:
            return .interruptionBegan
        case .ended:
            let rawOptions = uintValue(from: userInfo[AVAudioSessionInterruptionOptionKey]) ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            return .interruptionEnded(shouldResume: options.contains(.shouldResume))
        @unknown default:
            return nil
        }
    }

    nonisolated static func parseRouteChange(_ userInfo: [AnyHashable: Any]?) -> AudioSessionEvent? {
        guard let userInfo,
              let rawReason = uintValue(from: userInfo[AVAudioSessionRouteChangeReasonKey]),
              let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else {
            return nil
        }

        switch reason {
        case .oldDeviceUnavailable:
            return .routeChanged(.oldDeviceUnavailable)
        case .newDeviceAvailable:
            return .routeChanged(.newDeviceAvailable)
        default:
            return .routeChanged(.other)
        }
    }

    private nonisolated static func uintValue(from raw: Any?) -> UInt? {
        guard let raw else { return nil }
        if type(of: raw) == Bool.self {
            return nil
        }
        if let number = raw as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            return UInt(exactly: number)
        }
        if let value = raw as? UInt {
            return value
        }
        if let value = raw as? Int, value >= 0 {
            return UInt(value)
        }
        return nil
    }
}
