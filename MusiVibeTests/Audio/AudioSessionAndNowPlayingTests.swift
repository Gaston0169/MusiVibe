import AVFoundation
import Foundation
import MediaPlayer
import Testing
@testable import MusiVibe

@Suite("AudioSessionAndNowPlayingTests")
@MainActor
struct AudioSessionAndNowPlayingTests {
    // MARK: - Test Doubles

    private enum TestAdapterError: Error, Equatable {
        case categoryFailed
        case activationFailed
    }

    @MainActor
    private final class MockAudioSessionAdapter: AudioSessionActivating {
        struct SetActiveCall: Equatable {
            let active: Bool
            let notifyOthers: Bool
        }

        var categoryCalls: Int = 0
        var setActiveCalls: [SetActiveCall] = []
        var categoryError: Error?
        var setActiveError: Error?

        func configurePlaybackCategory() throws {
            categoryCalls += 1
            if let categoryError {
                throw categoryError
            }
        }

        func setSessionActive(_ active: Bool, notifyOthers: Bool) throws {
            setActiveCalls.append(SetActiveCall(active: active, notifyOthers: notifyOthers))
            if let setActiveError {
                throw setActiveError
            }
        }
    }

    @MainActor
    private final class MockNowPlayingPlatformAdapter: NowPlayingPlatformAdapter {
        struct Configuration: Equatable {
            let isActive: Bool
            let allowPositionScrubbing: Bool
            let hasNext: Bool
            let hasPrevious: Bool
        }

        var latestNowPlayingInfo: [String: Any]?
        var configurations: [Configuration] = []
        var tearDownCalls: Int = 0
        private var currentCommandHandler: (@Sendable (RemotePlaybackCommand) -> Void)?

        func setNowPlayingInfo(_ info: [String: Any]?) {
            latestNowPlayingInfo = info
        }

        func configureRemoteCommands(
            isActive: Bool,
            allowPositionScrubbing: Bool,
            hasNext: Bool,
            hasPrevious: Bool,
            onCommand: @escaping @Sendable (RemotePlaybackCommand) -> Void
        ) {
            configurations.append(
                Configuration(
                    isActive: isActive,
                    allowPositionScrubbing: allowPositionScrubbing,
                    hasNext: hasNext,
                    hasPrevious: hasPrevious
                )
            )
            currentCommandHandler = isActive ? onCommand : nil
        }

        func tearDownRemoteCommands() {
            tearDownCalls += 1
            currentCommandHandler = nil
        }

        func dispatch(_ command: RemotePlaybackCommand) {
            currentCommandHandler?(command)
        }
    }

    // MARK: - AudioSessionManager Parsing

    @Test func parseInterruptionHandlesBeganEndedAndMalformedPayloads() {
        let began = AudioSessionManager.parseInterruption([
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue
        ])
        #expect(began == .interruptionBegan)

        let beganNSNumber = AudioSessionManager.parseInterruption([
            AVAudioSessionInterruptionTypeKey: NSNumber(value: 1)
        ])
        #expect(beganNSNumber == .interruptionBegan)

        let endedShouldResume = AudioSessionManager.parseInterruption([
            AVAudioSessionInterruptionTypeKey: NSNumber(value: 0),
            AVAudioSessionInterruptionOptionKey: NSNumber(value: 1)
        ])
        #expect(endedShouldResume == .interruptionEnded(shouldResume: true))

        let endedNoResumeNSNumber = AudioSessionManager.parseInterruption([
            AVAudioSessionInterruptionTypeKey: NSNumber(value: 0),
            AVAudioSessionInterruptionOptionKey: NSNumber(value: 0)
        ])
        #expect(endedNoResumeNSNumber == .interruptionEnded(shouldResume: false))

        let endedNoResume = AudioSessionManager.parseInterruption([
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
            AVAudioSessionInterruptionOptionKey: UInt(0)
        ])
        #expect(endedNoResume == .interruptionEnded(shouldResume: false))

        let endedMissingOptions = AudioSessionManager.parseInterruption([
            AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue
        ])
        #expect(endedMissingOptions == .interruptionEnded(shouldResume: false))

        #expect(AudioSessionManager.parseInterruption(nil) == nil)
        #expect(AudioSessionManager.parseInterruption([:]) == nil)
        #expect(AudioSessionManager.parseInterruption([AVAudioSessionInterruptionTypeKey: "invalid"]) == nil)
        #expect(AudioSessionManager.parseInterruption([AVAudioSessionInterruptionTypeKey: true]) == nil)
        #expect(AudioSessionManager.parseInterruption([AVAudioSessionInterruptionTypeKey: false]) == nil)
        #expect(AudioSessionManager.parseInterruption([AVAudioSessionInterruptionTypeKey: NSNumber(value: true)]) == nil)
        #expect(AudioSessionManager.parseInterruption([AVAudioSessionInterruptionTypeKey: NSNumber(value: false)]) == nil)
        #expect(AudioSessionManager.parseInterruption([AVAudioSessionInterruptionTypeKey: -1]) == nil)
        #expect(AudioSessionManager.parseInterruption([AVAudioSessionInterruptionTypeKey: UInt(9_999)]) == nil)
    }

    @Test func parseRouteChangeMapsUnavailableNewDeviceOtherAndMalformedPayloads() {
        let oldUnavailable = AudioSessionManager.parseRouteChange([
            AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
        ])
        #expect(oldUnavailable == .routeChanged(.oldDeviceUnavailable))

        let newAvailable = AudioSessionManager.parseRouteChange([
            AVAudioSessionRouteChangeReasonKey: NSNumber(value: 1)
        ])
        #expect(newAvailable == .routeChanged(.newDeviceAvailable))

        let unknownReasonNSNumber = AudioSessionManager.parseRouteChange([
            AVAudioSessionRouteChangeReasonKey: NSNumber(value: 0)
        ])
        #expect(unknownReasonNSNumber == .routeChanged(.other))

        let categoryChange = AudioSessionManager.parseRouteChange([
            AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.categoryChange.rawValue
        ])
        #expect(categoryChange == .routeChanged(.other))

        #expect(AudioSessionManager.parseRouteChange(nil) == nil)
        #expect(AudioSessionManager.parseRouteChange([:]) == nil)
        #expect(AudioSessionManager.parseRouteChange([AVAudioSessionRouteChangeReasonKey: "bad"]) == nil)
        #expect(AudioSessionManager.parseRouteChange([AVAudioSessionRouteChangeReasonKey: true]) == nil)
        #expect(AudioSessionManager.parseRouteChange([AVAudioSessionRouteChangeReasonKey: false]) == nil)
        #expect(AudioSessionManager.parseRouteChange([AVAudioSessionRouteChangeReasonKey: NSNumber(value: true)]) == nil)
        #expect(AudioSessionManager.parseRouteChange([AVAudioSessionRouteChangeReasonKey: NSNumber(value: false)]) == nil)
        #expect(AudioSessionManager.parseRouteChange([AVAudioSessionRouteChangeReasonKey: -1]) == nil)
        #expect(AudioSessionManager.parseRouteChange([AVAudioSessionRouteChangeReasonKey: 1.5]) == nil)
        #expect(
            AudioSessionManager.parseRouteChange([AVAudioSessionRouteChangeReasonKey: UInt(9_999)])
                == .routeChanged(.other)
        )
    }

    // MARK: - AudioSessionManager Lifecycle

    @Test func activateForPlaybackConfiguresPlaybackAndActivatesWithoutNotifyOthers() throws {
        let adapter = MockAudioSessionAdapter()
        let manager = AudioSessionManager(adapter: adapter, notificationCenter: NotificationCenter())

        #expect(manager.isActive == false)

        try manager.activateForPlayback()

        #expect(manager.isActive == true)
        #expect(adapter.categoryCalls == 1)
        #expect(adapter.setActiveCalls == [.init(active: true, notifyOthers: false)])
    }

    @Test func activateForPlaybackKeepsInactiveWhenCategoryOrActivationFails() {
        let failingCategoryAdapter = MockAudioSessionAdapter()
        failingCategoryAdapter.categoryError = TestAdapterError.categoryFailed
        let managerA = AudioSessionManager(adapter: failingCategoryAdapter, notificationCenter: NotificationCenter())

        #expect(throws: TestAdapterError.categoryFailed) {
            try managerA.activateForPlayback()
        }
        #expect(managerA.isActive == false)
        #expect(failingCategoryAdapter.categoryCalls == 1)
        #expect(failingCategoryAdapter.setActiveCalls.isEmpty)

        let failingActiveAdapter = MockAudioSessionAdapter()
        failingActiveAdapter.setActiveError = TestAdapterError.activationFailed
        let managerB = AudioSessionManager(adapter: failingActiveAdapter, notificationCenter: NotificationCenter())

        #expect(throws: TestAdapterError.activationFailed) {
            try managerB.activateForPlayback()
        }
        #expect(managerB.isActive == false)
        #expect(failingActiveAdapter.categoryCalls == 1)
        #expect(failingActiveAdapter.setActiveCalls == [.init(active: true, notifyOthers: false)])
    }

    @Test func deactivateNotifiesOthersOnlyWhenPreviouslyActive() throws {
        let adapter = MockAudioSessionAdapter()
        let manager = AudioSessionManager(adapter: adapter, notificationCenter: NotificationCenter())

        manager.deactivate()
        #expect(adapter.setActiveCalls.isEmpty)
        #expect(manager.isActive == false)

        try manager.activateForPlayback()
        manager.deactivate()

        #expect(manager.isActive == false)
        #expect(adapter.setActiveCalls == [
            .init(active: true, notifyOthers: false),
            .init(active: false, notifyOthers: true)
        ])

        manager.deactivate()
        #expect(adapter.setActiveCalls.count == 2)
    }

    @Test func notificationCenterPostsEmitNormalizedEventsOnStream() async throws {
        let center = NotificationCenter()
        var manager: AudioSessionManager? = AudioSessionManager(
            adapter: MockAudioSessionAdapter(),
            notificationCenter: center
        )
        let stream = try #require(manager?.events)

        center.post(
            name: AVAudioSession.interruptionNotification,
            object: nil,
            userInfo: [
                AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue
            ]
        )
        center.post(
            name: AVAudioSession.interruptionNotification,
            object: nil,
            userInfo: [
                AVAudioSessionInterruptionTypeKey: "ignored-malformed"
            ]
        )
        center.post(
            name: AVAudioSession.interruptionNotification,
            object: nil,
            userInfo: [
                AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
                AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue
            ]
        )
        center.post(
            name: AVAudioSession.interruptionNotification,
            object: nil,
            userInfo: [
                AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue
            ]
        )
        center.post(
            name: AVAudioSession.routeChangeNotification,
            object: nil,
            userInfo: [
                AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            ]
        )
        center.post(
            name: AVAudioSession.routeChangeNotification,
            object: nil,
            userInfo: [
                AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue
            ]
        )

        manager = nil

        // Posting after deallocation should neither crash nor emit additional events.
        center.post(
            name: AVAudioSession.interruptionNotification,
            object: nil,
            userInfo: [
                AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue
            ]
        )

        var received: [AudioSessionEvent] = []
        for await event in stream {
            received.append(event)
        }

        #expect(received == [
            .interruptionBegan,
            .interruptionEnded(shouldResume: true),
            .interruptionEnded(shouldResume: false),
            .routeChanged(.oldDeviceUnavailable),
            .routeChanged(.newDeviceAvailable)
        ])
    }

    // MARK: - NowPlayingController Metadata

    @Test func buildNowPlayingInfoPopulatesValidFieldsAndSanitizesEdges() throws {
        let validSnapshot = NowPlayingSnapshot(
            title: "Midnight City",
            artistName: "M83",
            duration: 243.5,
            elapsedTime: 42.0,
            playbackRate: 1.0
        )

        let validInfo = NowPlayingController.buildNowPlayingInfo(from: validSnapshot)
        #expect(validInfo[MPMediaItemPropertyTitle] as? String == "Midnight City")
        #expect(validInfo[MPMediaItemPropertyArtist] as? String == "M83")
        #expect(validInfo[MPMediaItemPropertyPlaybackDuration] as? TimeInterval == 243.5)
        #expect(validInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? TimeInterval == 42.0)
        #expect(validInfo[MPNowPlayingInfoPropertyPlaybackRate] as? Double == 1.0)

        let edgeSnapshots: [NowPlayingSnapshot] = [
            NowPlayingSnapshot(title: "Live", artistName: "Radio", duration: nil, elapsedTime: -12, playbackRate: -1),
            NowPlayingSnapshot(title: "Zero", artistName: "Artist", duration: 0, elapsedTime: .nan, playbackRate: .nan),
            NowPlayingSnapshot(title: "Neg", artistName: "Artist", duration: -5, elapsedTime: .infinity, playbackRate: .infinity),
            NowPlayingSnapshot(title: "Inf", artistName: "Artist", duration: .infinity, elapsedTime: 5, playbackRate: 1.5)
        ]

        for snapshot in edgeSnapshots {
            let info = NowPlayingController.buildNowPlayingInfo(from: snapshot)
            #expect(info[MPMediaItemPropertyPlaybackDuration] == nil)
            let elapsed = try #require(info[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? TimeInterval)
            let rate = try #require(info[MPNowPlayingInfoPropertyPlaybackRate] as? Double)
            #expect(elapsed.isFinite && elapsed >= 0)
            #expect(rate.isFinite && rate >= 0)
        }
    }

    // MARK: - NowPlayingController Modes, Commands & Cleanup

    @Test func setActiveModesAndQueueAvailabilityConfigureRemoteCommands() {
        let adapter = MockNowPlayingPlatformAdapter()
        let controller = NowPlayingController(adapter: adapter)

        // Updating queue availability while inactive stores values without activating commands.
        controller.updateQueueAvailability(hasNext: true, hasPrevious: false)
        #expect(adapter.configurations.isEmpty)

        controller.setActive(true, mode: .fullControl)
        #expect(adapter.configurations.last == .init(
            isActive: true,
            allowPositionScrubbing: true,
            hasNext: true,
            hasPrevious: false
        ))

        controller.setActive(true, mode: .coordinatedWebView)
        #expect(adapter.configurations.last == .init(
            isActive: true,
            allowPositionScrubbing: false,
            hasNext: true,
            hasPrevious: false
        ))

        controller.updateQueueAvailability(hasNext: false, hasPrevious: true)
        #expect(adapter.configurations.last == .init(
            isActive: true,
            allowPositionScrubbing: false,
            hasNext: false,
            hasPrevious: true
        ))

        #expect(adapter.tearDownCalls == 0)
        let activeConfigCount = adapter.configurations.count
        controller.setActive(false, mode: .fullControl)
        #expect(controller.isActive == false)
        #expect(adapter.tearDownCalls == 1)
        #expect(adapter.configurations.count == activeConfigCount)
    }

    @Test func remoteCommandsEmitAllSixVariantsInOrder() async throws {
        let adapter = MockNowPlayingPlatformAdapter()
        var controller: NowPlayingController? = NowPlayingController(adapter: adapter)
        let stream = try #require(controller?.commands)
        controller?.setActive(true, mode: .fullControl)

        let expected: [RemotePlaybackCommand] = [
            .play,
            .pause,
            .togglePlayPause,
            .nextTrack,
            .previousTrack,
            .changePlaybackPosition(87.25)
        ]

        for command in expected {
            adapter.dispatch(command)
        }

        controller = nil

        var received: [RemotePlaybackCommand] = []
        for await command in stream {
            received.append(command)
        }

        #expect(received == expected)
    }

    @Test func updateAndClearResetMetadataAndTearDownRemoteCommands() {
        let adapter = MockNowPlayingPlatformAdapter()
        let controller = NowPlayingController(adapter: adapter)
        let snapshot = NowPlayingSnapshot(
            title: "Starlight",
            artistName: "Muse",
            duration: 240,
            elapsedTime: 15,
            playbackRate: 1.0
        )

        controller.setActive(true, mode: .fullControl)
        controller.updateQueueAvailability(hasNext: true, hasPrevious: true)
        controller.update(with: snapshot)

        #expect(controller.isActive == true)
        #expect(controller.lastSnapshot == snapshot)
        #expect(adapter.latestNowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "Starlight")

        controller.update(with: nil)
        #expect(controller.lastSnapshot == nil)
        #expect(adapter.latestNowPlayingInfo == nil)

        controller.update(with: snapshot)
        controller.clear()

        #expect(controller.isActive == false)
        #expect(controller.lastSnapshot == nil)
        #expect(controller.hasNext == false)
        #expect(controller.hasPrevious == false)
        #expect(adapter.latestNowPlayingInfo == nil)
        #expect(adapter.tearDownCalls == 1)
    }
}
