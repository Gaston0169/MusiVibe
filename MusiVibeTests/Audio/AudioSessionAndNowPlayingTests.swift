import AVFoundation
import Foundation
import MediaPlayer
import Testing
import UIKit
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
        var latestPlaybackState: MPNowPlayingPlaybackState?
        var configurations: [Configuration] = []
        var tearDownCalls: Int = 0
        private var currentCommandHandler: (@Sendable (RemotePlaybackCommand) -> Void)?

        func setNowPlayingInfo(_ info: [String: Any]?, playbackState: MPNowPlayingPlaybackState) {
            latestNowPlayingInfo = info
            latestPlaybackState = playbackState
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
        center.post(
            name: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            userInfo: nil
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
            .routeChanged(.newDeviceAvailable),
            .mediaServicesWereReset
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
        #expect(validInfo[MPNowPlayingInfoPropertyDefaultPlaybackRate] as? Double == 1.0)
        #expect(validInfo[MPNowPlayingInfoPropertyMediaType] as? UInt == MPNowPlayingInfoMediaType.audio.rawValue)
        #expect(NowPlayingController.playbackState(for: validSnapshot) == .playing)
        #expect(NowPlayingController.playbackState(for: nil) == .stopped)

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
        #expect(adapter.latestPlaybackState == .playing)

        let pausedSnapshot = NowPlayingSnapshot(
            title: "Starlight",
            artistName: "Muse",
            duration: 240,
            elapsedTime: 15,
            playbackRate: 0.0
        )
        controller.update(with: pausedSnapshot)
        #expect(adapter.latestPlaybackState == .paused)

        controller.update(with: nil)
        #expect(controller.lastSnapshot == nil)
        #expect(adapter.latestNowPlayingInfo == nil)
        #expect(adapter.latestPlaybackState == .stopped)

        controller.update(with: snapshot)
        controller.clear()

        #expect(controller.isActive == false)
        #expect(controller.lastSnapshot == nil)
        #expect(controller.hasNext == false)
        #expect(controller.hasPrevious == false)
        #expect(adapter.latestNowPlayingInfo == nil)
        #expect(adapter.latestPlaybackState == .stopped)
        #expect(adapter.tearDownCalls == 1)
    }

    @Test func updateLoadsValidatedArtworkAndRejectsUntrustedArtworkHosts() async throws {
        let adapter = MockNowPlayingPlatformAdapter()
        let pngData = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { context in
            UIColor.systemPink.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        let requestedURLs = ArtworkURLRecorder()
        let controller = NowPlayingController(
            adapter: adapter,
            artworkDataLoader: { url in
                await requestedURLs.record(url)
                return pngData
            }
        )

        let untrustedURL = try #require(URL(string: "https://evil.example.com/cover.jpg"))
        controller.update(with: NowPlayingSnapshot(
            title: "Untrusted",
            artistName: "Artist",
            duration: 120,
            elapsedTime: 0,
            playbackRate: 1.0,
            artworkURL: untrustedURL
        ))
        try? await Task.sleep(for: .milliseconds(20))
        #expect(await requestedURLs.urls.isEmpty)
        #expect(adapter.latestNowPlayingInfo?[MPMediaItemPropertyArtwork] == nil)

        let trustedURL = try #require(URL(string: "https://i.ytimg.com/vi/abc12345678/hqdefault.jpg"))
        controller.update(with: NowPlayingSnapshot(
            title: "Trusted",
            artistName: "Artist",
            duration: 120,
            elapsedTime: 5,
            playbackRate: 1.0,
            artworkURL: trustedURL
        ))

        for _ in 0..<200 {
            if adapter.latestNowPlayingInfo?[MPMediaItemPropertyArtwork] != nil {
                break
            }
            try? await Task.sleep(for: .milliseconds(5))
        }

        #expect(await requestedURLs.urls == [trustedURL])
        #expect(adapter.latestNowPlayingInfo?[MPMediaItemPropertyArtwork] is MPMediaItemArtwork)
        #expect(adapter.latestPlaybackState == .playing)

        controller.clear()
        #expect(adapter.latestNowPlayingInfo == nil)
        #expect(adapter.latestPlaybackState == .stopped)
    }

    @Test func repeatedProgressUpdatesCoalesceInFlightArtworkAndAvoidRetryStormOnFailure() async throws {
        let adapter = MockNowPlayingPlatformAdapter()
        let pngData = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        let gatedLoader = GatedArtworkLoader()
        let controller = NowPlayingController(
            adapter: adapter,
            artworkDataLoader: { url in
                await gatedLoader.load(url)
            }
        )

        let slowURL = try #require(URL(string: "https://i.ytimg.com/vi/slowVid0001/hqdefault.jpg"))
        await gatedLoader.setResponse(pngData, for: slowURL)
        await gatedLoader.gate(slowURL)

        controller.update(with: NowPlayingSnapshot(
            title: "Slow Cover",
            artistName: "Artist",
            duration: 200,
            elapsedTime: 1,
            playbackRate: 1.0,
            artworkURL: slowURL
        ))
        await gatedLoader.waitUntilStarted(slowURL)

        // Rapid progress updates with the same artworkURL must NOT cancel or restart the in-flight fetch.
        for elapsed in [2.0, 2.5, 3.0, 3.5] {
            controller.update(with: NowPlayingSnapshot(
                title: "Slow Cover",
                artistName: "Artist",
                duration: 200,
                elapsedTime: elapsed,
                playbackRate: 1.0,
                artworkURL: slowURL
            ))
        }
        #expect(await gatedLoader.callCount(for: slowURL) == 1)

        await gatedLoader.release(slowURL)
        for _ in 0..<200 {
            if adapter.latestNowPlayingInfo?[MPMediaItemPropertyArtwork] != nil {
                break
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(adapter.latestNowPlayingInfo?[MPMediaItemPropertyArtwork] is MPMediaItemArtwork)
        #expect(await gatedLoader.callCount(for: slowURL) == 1)

        // Failed artwork load must not trigger repeated network calls on subsequent progress updates.
        let failingURL = try #require(URL(string: "https://i.ytimg.com/vi/failVid0001/hqdefault.jpg"))
        await gatedLoader.setResponse(nil, for: failingURL)
        controller.update(with: NowPlayingSnapshot(
            title: "Broken Cover",
            artistName: "Artist",
            duration: 180,
            elapsedTime: 0,
            playbackRate: 1.0,
            artworkURL: failingURL
        ))
        for _ in 0..<200 {
            if await gatedLoader.completedCount(for: failingURL) == 1 {
                break
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        try? await Task.sleep(for: .milliseconds(15))
        #expect(await gatedLoader.callCount(for: failingURL) == 1)

        for elapsed in [1.0, 2.0, 3.0] {
            controller.update(with: NowPlayingSnapshot(
                title: "Broken Cover",
                artistName: "Artist",
                duration: 180,
                elapsedTime: elapsed,
                playbackRate: 1.0,
                artworkURL: failingURL
            ))
        }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(await gatedLoader.callCount(for: failingURL) == 1)
        #expect(adapter.latestNowPlayingInfo?[MPMediaItemPropertyArtwork] == nil)
    }

    private actor ArtworkURLRecorder {
        private(set) var urls: [URL] = []

        func record(_ url: URL) {
            urls.append(url)
        }
    }

    private actor GatedArtworkLoader {
        private var responses: [URL: Data] = [:]
        private var calls: [URL: Int] = [:]
        private var completed: [URL: Int] = [:]
        private var gated: Set<URL> = []
        private var started: Set<URL> = []
        private var startWaiters: [URL: CheckedContinuation<Void, Never>] = [:]
        private var releaseWaiters: [URL: CheckedContinuation<Void, Never>] = [:]

        func setResponse(_ data: Data?, for url: URL) {
            responses[url] = data
        }

        func gate(_ url: URL) {
            started.remove(url)
            gated.insert(url)
        }

        func waitUntilStarted(_ url: URL) async {
            if started.contains(url) {
                return
            }
            await withCheckedContinuation { continuation in
                startWaiters[url] = continuation
            }
        }

        func release(_ url: URL) {
            gated.remove(url)
            if let waiter = releaseWaiters.removeValue(forKey: url) {
                waiter.resume()
            }
        }

        func callCount(for url: URL) -> Int {
            calls[url, default: 0]
        }

        func completedCount(for url: URL) -> Int {
            completed[url, default: 0]
        }

        func load(_ url: URL) async -> Data? {
            calls[url, default: 0] += 1
            if gated.contains(url) {
                started.insert(url)
                if let waiter = startWaiters.removeValue(forKey: url) {
                    waiter.resume()
                }
                await withCheckedContinuation { continuation in
                    releaseWaiters[url] = continuation
                }
            }
            completed[url, default: 0] += 1
            return responses[url]
        }
    }
}
