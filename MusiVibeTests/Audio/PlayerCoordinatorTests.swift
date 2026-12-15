import Foundation
import SwiftData
import Testing
@testable import MusiVibe

@Suite("PlayerCoordinatorTests")
@MainActor
struct PlayerCoordinatorTests {
    // MARK: - Test Doubles

    @MainActor
    private final class MockPlaybackEngine: PlaybackEngine {
        struct LoadCall: Equatable {
            let track: Track
            let autoPlay: Bool
        }

        let events: AsyncStream<PlaybackEngineEvent>
        private let continuation: AsyncStream<PlaybackEngineEvent>.Continuation

        var loadedTracks: [LoadCall] = []
        var playCalls: Int = 0
        var pauseCalls: Int = 0
        var seekTimes: [TimeInterval] = []
        var stopCalls: Int = 0
        var emitIdleOnStop: Bool = true

        init() {
            let (stream, continuation) = AsyncStream.makeStream(of: PlaybackEngineEvent.self)
            self.events = stream
            self.continuation = continuation
        }

        deinit {
            continuation.finish()
        }

        func load(_ track: Track, autoPlay: Bool) {
            loadedTracks.append(LoadCall(track: track, autoPlay: autoPlay))
        }

        func play() {
            playCalls += 1
        }

        func pause() {
            pauseCalls += 1
        }

        func seek(to time: TimeInterval) {
            seekTimes.append(time)
        }

        func stop() {
            stopCalls += 1
            if emitIdleOnStop {
                continuation.yield(.stateChanged(.idle))
            }
        }

        func emit(_ event: PlaybackEngineEvent) {
            continuation.yield(event)
        }
    }

    @MainActor
    private final class MockAudioSessionManager: AudioSessionManaging {
        let events: AsyncStream<AudioSessionEvent>
        private let continuation: AsyncStream<AudioSessionEvent>.Continuation

        private(set) var isActive: Bool = false
        var activateCalls: Int = 0
        var deactivateCalls: Int = 0

        init() {
            let (stream, continuation) = AsyncStream.makeStream(of: AudioSessionEvent.self)
            self.events = stream
            self.continuation = continuation
        }

        deinit {
            continuation.finish()
        }

        func activateForPlayback() throws {
            activateCalls += 1
            isActive = true
        }

        func deactivate() {
            deactivateCalls += 1
            isActive = false
        }

        func emit(_ event: AudioSessionEvent) {
            continuation.yield(event)
        }
    }

    @MainActor
    private final class MockNowPlayingController: NowPlayingControlling {
        struct ActiveState: Equatable {
            let isActive: Bool
            let mode: NowPlayingMode
        }

        struct QueueAvailability: Equatable {
            let hasNext: Bool
            let hasPrevious: Bool
        }

        let commands: AsyncStream<RemotePlaybackCommand>
        private let continuation: AsyncStream<RemotePlaybackCommand>.Continuation

        var activeStates: [ActiveState] = []
        var snapshots: [NowPlayingSnapshot?] = []
        var availabilityUpdates: [QueueAvailability] = []
        var clearCalls: Int = 0

        var latestSnapshot: NowPlayingSnapshot? {
            snapshots.last ?? nil
        }

        init() {
            let (stream, continuation) = AsyncStream.makeStream(of: RemotePlaybackCommand.self)
            self.commands = stream
            self.continuation = continuation
        }

        deinit {
            continuation.finish()
        }

        func setActive(_ active: Bool, mode: NowPlayingMode) {
            activeStates.append(ActiveState(isActive: active, mode: mode))
        }

        func update(with snapshot: NowPlayingSnapshot?) {
            snapshots.append(snapshot)
        }

        func updateQueueAvailability(hasNext: Bool, hasPrevious: Bool) {
            availabilityUpdates.append(QueueAvailability(hasNext: hasNext, hasPrevious: hasPrevious))
        }

        func clear() {
            clearCalls += 1
        }

        func emit(_ command: RemotePlaybackCommand) {
            continuation.yield(command)
        }
    }

    private struct Harness {
        let coordinator: PlayerCoordinator
        let youTube: MockPlaybackEngine
        let directAudio: MockPlaybackEngine
        let audioSession: MockAudioSessionManager
        let nowPlaying: MockNowPlayingController
        let repository: SwiftDataLibraryRepository
        let modelContainer: ModelContainer
    }

    // MARK: - Helpers

    private func makeHarness(
        onHistoryUpdated: (@MainActor () -> Void)? = nil
    ) throws -> Harness {
        let container = try ModelContainerFactory.makeInMemory()
        let repository = SwiftDataLibraryRepository(modelContext: container.mainContext)
        let youTube = MockPlaybackEngine()
        let directAudio = MockPlaybackEngine()
        let audioSession = MockAudioSessionManager()
        let nowPlaying = MockNowPlayingController()
        let coordinator = PlayerCoordinator(
            youTubeEngine: youTube,
            directAudioEngine: directAudio,
            audioSessionManager: audioSession,
            nowPlayingController: nowPlaying,
            libraryRepository: repository,
            onListeningHistoryUpdated: onHistoryUpdated
        )
        return Harness(
            coordinator: coordinator,
            youTube: youTube,
            directAudio: directAudio,
            audioSession: audioSession,
            nowPlaying: nowPlaying,
            repository: repository,
            modelContainer: container
        )
    }

    private static func makeYouTubeTrack(
        id: String,
        videoID: String,
        title: String? = nil,
        artist: String = "Test Artist",
        duration: TimeInterval? = 180
    ) -> Track {
        Track(
            id: id,
            title: title ?? "Track \(id)",
            artistName: artist,
            durationSeconds: duration,
            source: .youTube(videoID: videoID)
        )
    }

    private static func makeDirectAudioTrack(
        id: String,
        title: String? = nil,
        duration: TimeInterval? = 210
    ) throws -> Track {
        let url = try #require(URL(string: "https://cdn.example.com/\(id).mp3"))
        return Track(
            id: id,
            title: title ?? "Audio \(id)",
            artistName: "Audio Artist",
            durationSeconds: duration,
            source: .directAudio(url: url)
        )
    }

    private func settle(
        maxYields: Int = 200,
        until condition: () -> Bool
    ) async {
        for _ in 0..<maxYields {
            if condition() {
                return
            }
            await Task.yield()
        }
    }

    private func drainMainActor(cycles: Int = 25) async {
        for _ in 0..<cycles {
            await Task.yield()
        }
    }

    // MARK: - 1. Dual-Engine Routing & Stale-Event Isolation

    @Test func dualEngineRoutingSwitchesCleanlyAndIgnoresStaleEvents() async throws {
        let harness = try makeHarness()
        defer { harness.coordinator.tearDown() }

        let ytTrack = Self.makeYouTubeTrack(id: "yt-1", videoID: "abc12345678")
        let audioTrack = try Self.makeDirectAudioTrack(id: "audio-1")

        // Play YouTube track first
        harness.coordinator.play(tracks: [ytTrack, audioTrack], startingAt: 0)
        #expect(harness.coordinator.currentTrack == ytTrack)
        #expect(harness.coordinator.playbackState == .loading)
        #expect(harness.youTube.loadedTracks == [.init(track: ytTrack, autoPlay: true)])
        #expect(harness.directAudio.loadedTracks.isEmpty)
        #expect(harness.audioSession.activateCalls == 1)
        #expect(harness.nowPlaying.activeStates.last == .init(isActive: true, mode: .coordinatedWebView))

        harness.youTube.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }
        #expect(harness.coordinator.isPlaying)

        // Switch to direct audio track: YouTube engine must stop and clear Now Playing first
        harness.coordinator.skipToNext()
        #expect(harness.coordinator.currentTrack == audioTrack)
        #expect(harness.coordinator.playbackState == .loading)
        #expect(harness.youTube.stopCalls == 1)
        #expect(harness.nowPlaying.clearCalls == 1)
        #expect(harness.directAudio.loadedTracks == [.init(track: audioTrack, autoPlay: true)])
        #expect(harness.nowPlaying.activeStates.last == .init(isActive: true, mode: .fullControl))

        // Emit stale events from inactive YouTube engine — all must be ignored
        harness.youTube.emit(.stateChanged(.playing))
        harness.youTube.emit(.stateChanged(.failed(.mediaUnavailable)))
        harness.youTube.emit(.progress(currentTime: 99, duration: 999))
        harness.youTube.emit(.trackEnded)
        await drainMainActor()

        #expect(harness.coordinator.currentTrack == audioTrack)
        #expect(harness.coordinator.playbackState == .loading)
        #expect(harness.coordinator.currentTime == 0)
        #expect(harness.coordinator.inlineNotice == nil)

        // Active directAudio engine events are applied
        harness.directAudio.emit(.stateChanged(.playing))
        harness.directAudio.emit(.progress(currentTime: 15, duration: 240))
        await settle { harness.coordinator.isPlaying && harness.coordinator.currentTime == 15 }
        #expect(harness.coordinator.duration == 240)

        // Switch back to YouTube track: directAudio engine must stop and clear Now Playing first
        harness.coordinator.play(ytTrack)
        #expect(harness.directAudio.stopCalls == 1)
        #expect(harness.nowPlaying.clearCalls == 2)
        #expect(harness.coordinator.currentTrack == ytTrack)
        #expect(harness.nowPlaying.activeStates.last == .init(isActive: true, mode: .coordinatedWebView))

        harness.directAudio.emit(.stateChanged(.failed(.networkUnavailable)))
        await drainMainActor()
        #expect(harness.coordinator.playbackState == .loading)
        #expect(harness.coordinator.inlineNotice == nil)
    }

    // MARK: - 2. Audio Session Interruptions

    @Test func audioSessionInterruptionsPauseAndResumeConditionally() async throws {
        let harness = try makeHarness()
        defer { harness.coordinator.tearDown() }

        let track = Self.makeYouTubeTrack(id: "yt-int", videoID: "int12345678")
        harness.coordinator.play(track)
        harness.youTube.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }

        // Case 1: Playing -> interruptionBegan -> interruptionEnded(shouldResume: true) -> resumes
        harness.audioSession.emit(.interruptionBegan)
        await settle { harness.youTube.pauseCalls == 1 }
        harness.youTube.emit(.stateChanged(.paused))
        await settle { harness.coordinator.playbackState == .paused }

        harness.audioSession.emit(.interruptionEnded(shouldResume: true))
        await settle { harness.youTube.playCalls == 1 }
        #expect(harness.youTube.playCalls == 1)

        // Simulate resumed state
        harness.youTube.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }

        // Case 2: Playing -> interruptionBegan -> interruptionEnded(shouldResume: false) -> stays paused
        harness.audioSession.emit(.interruptionBegan)
        await settle { harness.youTube.pauseCalls == 2 }
        harness.youTube.emit(.stateChanged(.paused))
        await settle { harness.coordinator.playbackState == .paused }

        harness.audioSession.emit(.interruptionEnded(shouldResume: false))
        await drainMainActor()
        #expect(harness.youTube.playCalls == 1)

        // Case 3: Already paused BEFORE interruption -> interruptionEnded(shouldResume: true) -> does NOT resume
        harness.audioSession.emit(.interruptionBegan)
        await drainMainActor()
        #expect(harness.youTube.pauseCalls == 2)

        harness.audioSession.emit(.interruptionEnded(shouldResume: true))
        await drainMainActor()
        #expect(harness.youTube.playCalls == 1)
    }

    // MARK: - 3. Headphone Disconnect & Route Changes

    @Test func routeChangesPauseOnOldDeviceUnavailableAndIgnoreNewDevice() async throws {
        let harness = try makeHarness()
        defer { harness.coordinator.tearDown() }

        let track = try Self.makeDirectAudioTrack(id: "audio-route")
        harness.coordinator.play(track)
        harness.directAudio.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }

        // Connecting headphones keeps playback uninterrupted
        harness.audioSession.emit(.routeChanged(.newDeviceAvailable))
        harness.audioSession.emit(.routeChanged(.other))
        await drainMainActor()
        #expect(harness.directAudio.pauseCalls == 0)

        // Disconnecting headphones pauses immediately
        harness.audioSession.emit(.routeChanged(.oldDeviceUnavailable))
        await settle { harness.directAudio.pauseCalls == 1 }
        #expect(harness.directAudio.pauseCalls == 1)

        // Also pauses if disconnecting while loading
        harness.directAudio.emit(.stateChanged(.loading))
        await settle { harness.coordinator.isLoading }
        harness.audioSession.emit(.routeChanged(.oldDeviceUnavailable))
        await settle { harness.directAudio.pauseCalls == 2 }
        #expect(harness.directAudio.pauseCalls == 2)
    }

    // MARK: - 4. Remote Commands & NowPlaying Sync

    @Test func remoteCommandsDrivePlaybackAndSyncNowPlayingSnapshot() async throws {
        let harness = try makeHarness()
        defer { harness.coordinator.tearDown() }

        let t1 = try Self.makeDirectAudioTrack(id: "audio-1", title: "First Song", duration: 200)
        let t2 = try Self.makeDirectAudioTrack(id: "audio-2", title: "Second Song", duration: 180)
        harness.coordinator.play(tracks: [t1, t2], startingAt: 0)
        harness.directAudio.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }

        // .pause
        harness.nowPlaying.emit(.pause)
        await settle { harness.directAudio.pauseCalls == 1 }
        harness.directAudio.emit(.stateChanged(.paused))
        await settle { harness.coordinator.playbackState == .paused }
        #expect(harness.nowPlaying.latestSnapshot?.playbackRate == 0.0)

        // .play
        harness.nowPlaying.emit(.play)
        await settle { harness.directAudio.playCalls == 1 }
        harness.directAudio.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }
        #expect(harness.nowPlaying.latestSnapshot?.playbackRate == 1.0)

        // .togglePlayPause -> pauses while playing, plays while paused
        harness.nowPlaying.emit(.togglePlayPause)
        await settle { harness.directAudio.pauseCalls == 2 }
        harness.directAudio.emit(.stateChanged(.paused))
        await settle { harness.coordinator.playbackState == .paused }

        harness.nowPlaying.emit(.togglePlayPause)
        await settle { harness.directAudio.playCalls == 2 }
        harness.directAudio.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }

        // .changePlaybackPosition
        harness.nowPlaying.emit(.changePlaybackPosition(42))
        await settle { harness.coordinator.currentTime == 42 }
        #expect(harness.directAudio.seekTimes.last == 42)
        #expect(harness.nowPlaying.latestSnapshot?.elapsedTime == 42)

        // .nextTrack
        harness.nowPlaying.emit(.nextTrack)
        await settle { harness.coordinator.currentTrack == t2 }
        #expect(harness.nowPlaying.latestSnapshot?.title == "Second Song")

        // .previousTrack when currentTime > 3s restarts current track at 0
        harness.directAudio.emit(.progress(currentTime: 10, duration: 180))
        await settle { harness.coordinator.currentTime == 10 }
        harness.nowPlaying.emit(.previousTrack)
        await settle { harness.coordinator.currentTime == 0 }
        #expect(harness.coordinator.currentTrack == t2)
        #expect(harness.directAudio.seekTimes.last == 0)

        // .previousTrack when currentTime <= 3s goes back to t1
        harness.nowPlaying.emit(.previousTrack)
        await settle { harness.coordinator.currentTrack == t1 }
        #expect(harness.coordinator.currentTrack == t1)
    }

    // MARK: - 5. Error 101/150 (.notEmbeddable) Auto-Skip & Notice

    @Test func notEmbeddableAutoSkipsToPlayableTrackAndPreservesYouTubeNotice() async throws {
        let harness = try makeHarness()
        defer { harness.coordinator.tearDown() }

        let badTrack = Self.makeYouTubeTrack(id: "bad-1", videoID: "badVideo001", title: "Blocked Track")
        let goodTrack = Self.makeYouTubeTrack(id: "good-2", videoID: "goodVideo02", title: "Playable Track")

        harness.coordinator.play(tracks: [badTrack, goodTrack], startingAt: 0)
        #expect(harness.coordinator.currentTrack == badTrack)

        harness.youTube.emit(.stateChanged(.failed(.notEmbeddable(videoID: "badVideo001"))))
        await settle { harness.coordinator.currentTrack == goodTrack }

        #expect(harness.youTube.loadedTracks.map(\.track) == [badTrack, goodTrack])
        let notice = try #require(harness.coordinator.inlineNotice)
        let expectedURL = try #require(URL(string: "https://www.youtube.com/watch?v=badVideo001"))
        #expect(notice.messageKey == "player.error.not_embeddable")
        #expect(notice.fallbackYouTubeURL == expectedURL)
        #expect(notice.failedTrackTitle == "Blocked Track")

        // Entering .playing preserves notice until user dismisses or starts another action
        harness.youTube.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }
        #expect(harness.coordinator.inlineNotice == notice)

        harness.coordinator.dismissNotice()
        #expect(harness.coordinator.inlineNotice == nil)
    }

    @Test func nonEmbeddableUnrelatedErrorDoesNotAutoSkip() async throws {
        let harness = try makeHarness()
        defer { harness.coordinator.tearDown() }

        let t1 = Self.makeYouTubeTrack(id: "yt-1", videoID: "vid00000001", title: "Removed Track")
        let t2 = Self.makeYouTubeTrack(id: "yt-2", videoID: "vid00000002", title: "Next Track")

        harness.coordinator.play(tracks: [t1, t2], startingAt: 0)
        harness.youTube.emit(.stateChanged(.failed(.mediaUnavailable)))
        await settle { harness.coordinator.playbackState == .failed(.mediaUnavailable) }

        #expect(harness.coordinator.currentTrack == t1)
        #expect(harness.youTube.loadedTracks.count == 1)
        #expect(harness.coordinator.inlineNotice?.messageKey == "player.error.media_unavailable")
        #expect(harness.coordinator.inlineNotice?.fallbackYouTubeURL == nil)
    }

    // MARK: - 6. Anti-Loop Guard When All Tracks Fail (.off, .all, .one)

    @Test func notEmbeddableAntiLoopGuardStopsCleanlyUnderAllRepeatModes() async throws {
        let bad1 = Self.makeYouTubeTrack(id: "bad-1", videoID: "badVideo001", title: "Bad One")
        let bad2 = Self.makeYouTubeTrack(id: "bad-2", videoID: "badVideo002", title: "Bad Two")

        for mode in RepeatMode.allCases {
            let harness = try makeHarness()
            defer { harness.coordinator.tearDown() }

            while harness.coordinator.repeatMode != mode {
                harness.coordinator.cycleRepeatMode()
            }
            #expect(harness.coordinator.repeatMode == mode)

            harness.coordinator.play(tracks: [bad1, bad2], startingAt: 0)
            #expect(harness.coordinator.currentTrack == bad1)

            // First track fails -> skips to bad2
            harness.youTube.emit(.stateChanged(.failed(.notEmbeddable(videoID: "badVideo001"))))
            await settle { harness.coordinator.currentTrack == bad2 }
            #expect(harness.youTube.loadedTracks.count == 2)

            // Second track fails -> must stop skipping cleanly without looping back to bad1
            harness.youTube.emit(.stateChanged(.failed(.notEmbeddable(videoID: "badVideo002"))))
            await settle {
                harness.coordinator.playbackState == .failed(.notEmbeddable(videoID: "badVideo002"))
            }
            await drainMainActor()

            #expect(harness.coordinator.currentTrack == bad2)
            #expect(harness.youTube.loadedTracks.count == 2)
            #expect(harness.coordinator.playbackState == .failed(.notEmbeddable(videoID: "badVideo002")))
            let expectedFallbackURL = try #require(URL(string: "https://www.youtube.com/watch?v=badVideo002"))
            #expect(harness.coordinator.inlineNotice?.messageKey == "player.error.not_embeddable")
            #expect(harness.coordinator.inlineNotice?.fallbackYouTubeURL == expectedFallbackURL)
        }
    }

    @Test func notEmbeddableAntiLoopGuardHandlesSingleTrackUnderRepeatAll() async throws {
        let harness = try makeHarness()
        defer { harness.coordinator.tearDown() }

        harness.coordinator.cycleRepeatMode()
        #expect(harness.coordinator.repeatMode == .all)

        let onlyBad = Self.makeYouTubeTrack(id: "bad-only", videoID: "badOnly0001", title: "Only Track")
        harness.coordinator.play(onlyBad)

        harness.youTube.emit(.stateChanged(.failed(.notEmbeddable(videoID: "badOnly0001"))))
        await settle {
            harness.coordinator.playbackState == .failed(.notEmbeddable(videoID: "badOnly0001"))
        }
        await drainMainActor()

        let expectedOnlyURL = try #require(URL(string: "https://www.youtube.com/watch?v=badOnly0001"))
        #expect(harness.youTube.loadedTracks.count == 1)
        #expect(harness.coordinator.currentTrack == onlyBad)
        #expect(harness.coordinator.inlineNotice?.fallbackYouTubeURL == expectedOnlyURL)
    }

    // MARK: - 7. Listening History Recording

    @MainActor
    private final class CallbackCounter {
        var count: Int = 0
    }

    @Test func enteringPlayingRecordsListeningHistoryOncePerSession() async throws {
        let counter = CallbackCounter()
        let harness = try makeHarness(onHistoryUpdated: {
            counter.count += 1
        })
        defer { harness.coordinator.tearDown() }

        let t1 = Self.makeYouTubeTrack(id: "hist-1", videoID: "histVid0001", title: "History Song 1")
        let t2 = Self.makeYouTubeTrack(id: "hist-2", videoID: "histVid0002", title: "History Song 2")

        harness.coordinator.play(tracks: [t1, t2], startingAt: 0)
        // Still loading — nothing recorded yet
        #expect(try harness.repository.fetchListeningHistory().isEmpty)
        #expect(counter.count == 0)

        // Enters .playing -> recorded once
        harness.youTube.emit(.stateChanged(.playing))
        await settle { counter.count == 1 }
        var history = try harness.repository.fetchListeningHistory()
        #expect(history.count == 1)
        #expect(history.first?.track.id == t1.id)
        #expect(history.first?.playCount == 1)

        // Progress updates and pause -> resume must NOT double-increment playCount
        harness.youTube.emit(.progress(currentTime: 25, duration: 180))
        harness.youTube.emit(.stateChanged(.paused))
        await settle { harness.coordinator.playbackState == .paused }
        harness.youTube.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }
        await drainMainActor()

        history = try harness.repository.fetchListeningHistory()
        #expect(history.count == 1)
        #expect(history.first?.playCount == 1)
        #expect(counter.count == 1)

        // Advancing to t2 and entering .playing records t2
        harness.coordinator.skipToNext()
        harness.youTube.emit(.stateChanged(.playing))
        await settle { counter.count == 2 }

        history = try harness.repository.fetchListeningHistory()
        #expect(history.count == 2)
        #expect(Set(history.map(\.track.id)) == [t1.id, t2.id])
    }

    // MARK: - 8. trackEnded Repeat Semantics

    @Test func trackEndedRespectsRepeatOffOneAndAll() async throws {
        let t1 = Self.makeYouTubeTrack(id: "rep-1", videoID: "repVid00001", duration: 120)
        let t2 = Self.makeYouTubeTrack(id: "rep-2", videoID: "repVid00002", duration: 150)

        // Repeat .off: advances t1 -> t2, then stops at duration on t2 end
        do {
            let harness = try makeHarness()
            defer { harness.coordinator.tearDown() }

            harness.coordinator.play(tracks: [t1, t2], startingAt: 0)
            harness.youTube.emit(.trackEnded)
            await settle { harness.coordinator.currentTrack == t2 }
            #expect(harness.coordinator.currentTrack == t2)

            harness.youTube.emit(.trackEnded)
            await settle { harness.coordinator.playbackState == .paused }
            #expect(harness.coordinator.currentTrack == t2)
            #expect(harness.coordinator.currentTime == 150)
        }

        // Repeat .one: replays t1 on trackEnded
        do {
            let harness = try makeHarness()
            defer { harness.coordinator.tearDown() }

            harness.coordinator.cycleRepeatMode() // .all
            harness.coordinator.cycleRepeatMode() // .one
            #expect(harness.coordinator.repeatMode == .one)

            harness.coordinator.play(tracks: [t1, t2], startingAt: 0)
            harness.youTube.emit(.trackEnded)
            await settle { harness.youTube.loadedTracks.count == 2 }
            #expect(harness.coordinator.currentTrack == t1)
            #expect(harness.youTube.loadedTracks.map(\.track) == [t1, t1])
        }

        // Repeat .all: wraps from last track back to index 0
        do {
            let harness = try makeHarness()
            defer { harness.coordinator.tearDown() }

            harness.coordinator.cycleRepeatMode() // .all
            #expect(harness.coordinator.repeatMode == .all)

            harness.coordinator.play(tracks: [t1, t2], startingAt: 1)
            #expect(harness.coordinator.currentTrack == t2)

            harness.youTube.emit(.trackEnded)
            await settle { harness.coordinator.currentTrack == t1 }
            #expect(harness.coordinator.currentTrack == t1)
        }
    }

    // MARK: - 9. stop(), Queue Operations & PiP State

    @Test func stopResetsAllStateAndTearsDownSystemIntegrations() async throws {
        let harness = try makeHarness()
        defer { harness.coordinator.tearDown() }

        let t1 = Self.makeYouTubeTrack(id: "stop-1", videoID: "stopVid0001")
        let t2 = Self.makeYouTubeTrack(id: "stop-2", videoID: "stopVid0002")

        harness.coordinator.play(tracks: [t1, t2], startingAt: 0)
        harness.coordinator.isPlayerExpanded = true
        harness.youTube.emit(.stateChanged(.playing))
        harness.youTube.emit(.pictureInPictureChanged(true))
        await settle { harness.coordinator.isPlaying && harness.coordinator.isPictureInPictureActive }

        harness.coordinator.stop()

        #expect(harness.youTube.stopCalls == 1)
        #expect(harness.directAudio.stopCalls == 1)
        #expect(harness.nowPlaying.clearCalls == 1)
        #expect(harness.audioSession.deactivateCalls == 1)
        #expect(harness.coordinator.currentTrack == nil)
        #expect(harness.coordinator.hasActiveSession == false)
        #expect(harness.coordinator.playbackState == .idle)
        #expect(harness.coordinator.currentTime == 0)
        #expect(harness.coordinator.duration == nil)
        #expect(harness.coordinator.isPictureInPictureActive == false)
        #expect(harness.coordinator.isPlayerExpanded == false)
        #expect(harness.coordinator.inlineNotice == nil)
        #expect(harness.coordinator.upNextTracks.isEmpty)
    }

    @Test func queueMutationsUpdateUpNextAndNowPlayingAvailability() async throws {
        let harness = try makeHarness()
        defer { harness.coordinator.tearDown() }

        let t1 = Self.makeYouTubeTrack(id: "q-1", videoID: "queueVid001")
        let t2 = Self.makeYouTubeTrack(id: "q-2", videoID: "queueVid002")
        let t3 = Self.makeYouTubeTrack(id: "q-3", videoID: "queueVid003")

        // insertNext on empty queue starts playback immediately
        harness.coordinator.insertNext(t1)
        #expect(harness.coordinator.currentTrack == t1)
        #expect(harness.youTube.loadedTracks.count == 1)

        harness.coordinator.appendToQueue(t3)
        harness.coordinator.insertNext(t2)
        #expect(harness.coordinator.upNextTracks == [t2, t3])
        #expect(harness.nowPlaying.availabilityUpdates.last == .init(hasNext: true, hasPrevious: false))

        harness.coordinator.moveUpNext(fromOffsets: IndexSet(integer: 1), toOffset: 0)
        #expect(harness.coordinator.upNextTracks == [t3, t2])

        harness.coordinator.removeFromUpNext(at: 0)
        #expect(harness.coordinator.upNextTracks == [t2])

        harness.coordinator.jumpToUpNext(at: 0)
        #expect(harness.coordinator.currentTrack == t2)
        #expect(harness.coordinator.upNextTracks.isEmpty)

        harness.coordinator.toggleShuffle()
        #expect(harness.coordinator.isShuffled == true)
    }

    // MARK: - 10. Scene Lifecycle & Media Services Reset Ownership Recovery

    @Test func sceneLifecycleAndMediaServicesResetPreserveExclusiveNowPlayingOwnership() async throws {
        let harness = try makeHarness()
        defer { harness.coordinator.tearDown() }

        // Backgrounding while idle clears Now Playing cleanly without activating audio session.
        harness.coordinator.handleSceneDidEnterBackground()
        #expect(harness.nowPlaying.clearCalls == 1)
        #expect(harness.audioSession.activateCalls == 0)

        let audioTrack = try Self.makeDirectAudioTrack(id: "bg-audio-1", title: "Background Song")
        harness.coordinator.play(audioTrack)
        harness.directAudio.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }

        let activateBeforeBackground = harness.audioSession.activateCalls
        let activeStatesBeforeBackground = harness.nowPlaying.activeStates.count
        let snapshotsBeforeBackground = harness.nowPlaying.snapshots.count

        harness.coordinator.handleSceneWillResignActive()
        #expect(harness.audioSession.activateCalls == activateBeforeBackground + 1)
        #expect(harness.nowPlaying.activeStates.count == activeStatesBeforeBackground + 1)
        #expect(harness.nowPlaying.snapshots.count == snapshotsBeforeBackground + 1)

        harness.coordinator.handleSceneDidEnterBackground()
        #expect(harness.audioSession.activateCalls == activateBeforeBackground + 2)
        #expect(harness.nowPlaying.activeStates.count == activeStatesBeforeBackground + 2)
        #expect(harness.nowPlaying.activeStates.last == .init(isActive: true, mode: .fullControl))
        #expect(harness.nowPlaying.snapshots.count == snapshotsBeforeBackground + 2)
        #expect(harness.nowPlaying.latestSnapshot?.title == "Background Song")

        harness.coordinator.handleSceneDidBecomeActive()
        #expect(harness.audioSession.activateCalls == activateBeforeBackground + 3)
        #expect(harness.nowPlaying.activeStates.count == activeStatesBeforeBackground + 3)

        // Media services reset while playing re-activates audio session and re-asserts Now Playing.
        let activateBeforeReset = harness.audioSession.activateCalls
        let activeStatesBeforeReset = harness.nowPlaying.activeStates.count
        harness.audioSession.emit(.mediaServicesWereReset)
        await settle { harness.audioSession.activateCalls == activateBeforeReset + 1 }
        #expect(harness.nowPlaying.activeStates.count == activeStatesBeforeReset + 1)
        #expect(harness.nowPlaying.activeStates.last == .init(isActive: true, mode: .fullControl))

        // Locking or backgrounding while a track is still buffering (.loading) must also keep audio session active.
        let bufferingTrack = Self.makeYouTubeTrack(id: "bg-yt-loading", videoID: "loadVid0001")
        harness.coordinator.play(bufferingTrack)
        #expect(harness.coordinator.isLoading == true)
        let activateWhileLoading = harness.audioSession.activateCalls
        harness.coordinator.handleSceneWillResignActive()
        harness.coordinator.handleSceneDidEnterBackground()
        #expect(harness.audioSession.activateCalls == activateWhileLoading + 2)
        #expect(harness.nowPlaying.activeStates.last == .init(isActive: true, mode: .coordinatedWebView))

        // Media services reset after stop keeps Now Playing cleared.
        harness.coordinator.stop()
        let clearAfterStop = harness.nowPlaying.clearCalls
        harness.audioSession.emit(.mediaServicesWereReset)
        await settle { harness.nowPlaying.clearCalls == clearAfterStop + 1 }
        #expect(harness.nowPlaying.clearCalls == clearAfterStop + 1)
    }

    @Test func artworkFirstVideoAndFloatingMiniWindowTogglesBehaveCleanly() throws {
        let harness = try makeHarness()
        defer { harness.coordinator.tearDown() }

        #expect(harness.coordinator.isVideoVisible == false)
        #expect(harness.coordinator.isFloatingVideoEnabled == false)
        #expect(harness.coordinator.isYouTubeSourceActive == false)

        let ytTrack = Self.makeYouTubeTrack(id: "vid-toggle-1", videoID: "toggleVid01")
        harness.coordinator.play(ytTrack)
        #expect(harness.coordinator.isYouTubeSourceActive == true)
        #expect(harness.coordinator.isVideoVisible == false)
        #expect(harness.coordinator.isFloatingVideoEnabled == false)

        // Enabling floating mini window also enables video visibility.
        harness.coordinator.toggleFloatingVideo()
        #expect(harness.coordinator.isFloatingVideoEnabled == true)
        #expect(harness.coordinator.isVideoVisible == true)

        // Hiding floating window keeps playback active and video preference intact.
        harness.coordinator.hideFloatingVideo()
        #expect(harness.coordinator.isFloatingVideoEnabled == false)
        #expect(harness.coordinator.isVideoVisible == true)
        #expect(harness.coordinator.hasActiveSession == true)

        // Re-enabling floating window then turning video off hides both cleanly.
        harness.coordinator.toggleFloatingVideo()
        #expect(harness.coordinator.isFloatingVideoEnabled == true)
        harness.coordinator.toggleVideoVisibility()
        #expect(harness.coordinator.isVideoVisible == false)
        #expect(harness.coordinator.isFloatingVideoEnabled == false)

        // Switching to direct audio reports `isYouTubeSourceActive == false`.
        let directTrack = try Self.makeDirectAudioTrack(id: "direct-toggle-1")
        harness.coordinator.play(directTrack)
        #expect(harness.coordinator.isYouTubeSourceActive == false)

        // Stopping resets floating window state.
        harness.coordinator.toggleFloatingVideo()
        harness.coordinator.stop()
        #expect(harness.coordinator.isFloatingVideoEnabled == false)
    }

    @Test func playOrResumeRestartsFromZeroAtTrackEndAndUpdatesPreviousCommandAvailability() async throws {
        let harness = try makeHarness()
        defer { harness.coordinator.tearDown() }

        let t1 = try Self.makeDirectAudioTrack(id: "end-replay-1", title: "Finish Me", duration: 120)
        harness.coordinator.play(t1)
        harness.directAudio.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }
        #expect(harness.nowPlaying.availabilityUpdates.last == .init(hasNext: false, hasPrevious: false))

        // Crossing 3 seconds flips Lock Screen `hasPrevious` from false -> true once without spamming.
        let countBeforeThreshold = harness.nowPlaying.availabilityUpdates.count
        harness.directAudio.emit(.progress(currentTime: 2.0, duration: 120))
        await settle { harness.coordinator.currentTime == 2.0 }
        #expect(harness.nowPlaying.availabilityUpdates.count == countBeforeThreshold)

        harness.directAudio.emit(.progress(currentTime: 4.5, duration: 120))
        await settle { harness.coordinator.currentTime == 4.5 }
        #expect(harness.nowPlaying.availabilityUpdates.count == countBeforeThreshold + 1)
        #expect(harness.nowPlaying.availabilityUpdates.last == .init(hasNext: false, hasPrevious: true))

        harness.directAudio.emit(.progress(currentTime: 8.0, duration: 120))
        await settle { harness.coordinator.currentTime == 8.0 }
        #expect(harness.nowPlaying.availabilityUpdates.count == countBeforeThreshold + 1)

        // Track ends cleanly at duration -> paused. Pressing play/resume seeks back to 0 and resumes.
        harness.directAudio.emit(.trackEnded)
        await settle { harness.coordinator.playbackState == .paused && harness.coordinator.currentTime == 120 }

        harness.coordinator.playOrResume()
        #expect(harness.coordinator.currentTime == 0)
        #expect(harness.directAudio.seekTimes.last == 0)
        #expect(harness.directAudio.playCalls == 1)
    }

    @Test func handleTrackDeletedRemovesQueuedOccurrencesAndAdvancesOrStopsActiveTrack() async throws {
        let harness = try makeHarness()
        defer { harness.coordinator.tearDown() }

        let t1 = try Self.makeDirectAudioTrack(id: "del-1", title: "One")
        let t2 = try Self.makeDirectAudioTrack(id: "del-2", title: "Two")
        let t3 = try Self.makeDirectAudioTrack(id: "del-3", title: "Three")

        harness.coordinator.play(tracks: [t1, t2, t3], startingAt: 0)
        #expect(harness.coordinator.currentTrack == t1)
        #expect(harness.coordinator.upNextTracks == [t2, t3])

        // Deleting an upcoming track removes it from Up Next without interrupting current track.
        harness.coordinator.handleTrackDeleted(trackID: t2.id)
        #expect(harness.coordinator.currentTrack == t1)
        #expect(harness.coordinator.upNextTracks == [t3])

        // Deleting the currently playing track advances to the next track cleanly.
        harness.coordinator.handleTrackDeleted(trackID: t1.id)
        #expect(harness.coordinator.currentTrack == t3)
        #expect(harness.coordinator.upNextTracks.isEmpty)

        // Deleting the last remaining active track stops playback cleanly.
        harness.coordinator.handleTrackDeleted(trackID: t3.id)
        #expect(harness.coordinator.hasActiveSession == false)
        #expect(harness.coordinator.playbackState == .idle)
        #expect(harness.nowPlaying.clearCalls >= 1)
    }

    @Test func youTubeAutoResumesOnForegroundReturnOnlyWhenSuspendedOutsideManualPause() async throws {
        let harness = try makeHarness()
        defer { harness.coordinator.tearDown() }

        let ytTrack = Self.makeYouTubeTrack(id: "bg-resume-1", videoID: "resumeVid01")
        harness.coordinator.play(ytTrack)
        harness.youTube.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }

        let playCallsBeforeBackground = harness.youTube.playCalls

        // Backgrounding while playing (non-PiP) and getting suspended by WebKit auto-resumes on foreground return.
        harness.coordinator.handleSceneWillResignActive()
        harness.coordinator.handleSceneDidEnterBackground()
        harness.youTube.emit(.stateChanged(.paused))
        await settle { harness.coordinator.playbackState == .paused }

        harness.coordinator.handleSceneDidBecomeActive()
        #expect(harness.youTube.playCalls == playCallsBeforeBackground + 1)

        // Manual pause before backgrounding stays paused upon returning to foreground.
        harness.youTube.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }
        harness.coordinator.pause()
        harness.youTube.emit(.stateChanged(.paused))
        await settle { harness.coordinator.playbackState == .paused }

        let playCallsAfterManualPause = harness.youTube.playCalls
        harness.coordinator.handleSceneWillResignActive()
        harness.coordinator.handleSceneDidEnterBackground()
        harness.coordinator.handleSceneDidBecomeActive()
        #expect(harness.youTube.playCalls == playCallsAfterManualPause)

        // Route change (headphones unplugged) while backgrounded clears auto-resume so audio does not blast speakers.
        harness.coordinator.playOrResume()
        harness.youTube.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }

        harness.coordinator.handleSceneWillResignActive()
        harness.coordinator.handleSceneDidEnterBackground()
        harness.audioSession.emit(.routeChanged(.oldDeviceUnavailable))
        await settle { harness.youTube.pauseCalls >= 2 }

        let playCallsAfterUnplug = harness.youTube.playCalls
        harness.coordinator.handleSceneDidBecomeActive()
        #expect(harness.youTube.playCalls == playCallsAfterUnplug)

        // Reaching end of queue while backgrounded must NOT auto-replay on foreground return.
        harness.coordinator.playOrResume()
        harness.youTube.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }
        harness.coordinator.handleSceneWillResignActive()
        harness.coordinator.handleSceneDidEnterBackground()
        harness.youTube.emit(.trackEnded)
        await settle { harness.coordinator.playbackState == .paused }
        let playCallsAfterTrackEnd = harness.youTube.playCalls
        harness.coordinator.handleSceneDidBecomeActive()
        #expect(harness.youTube.playCalls == playCallsAfterTrackEnd)

        // Auto-PiP activating after resignActive + pausing inside PiP must NOT auto-resume on foreground return.
        harness.coordinator.play(ytTrack)
        harness.youTube.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }
        harness.coordinator.handleSceneWillResignActive()
        harness.youTube.emit(.pictureInPictureChanged(true))
        await settle { harness.coordinator.isPictureInPictureActive }
        harness.youTube.emit(.stateChanged(.paused))
        await settle { harness.coordinator.playbackState == .paused }
        let playCallsAfterPiPPause = harness.youTube.playCalls
        harness.coordinator.handleSceneDidBecomeActive()
        #expect(harness.youTube.playCalls == playCallsAfterPiPPause)
    }

    // MARK: - 11. Deallocation Without Retain Cycles

    @Test func coordinatorDeallocatesWithoutRetainCycles() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        let repository = SwiftDataLibraryRepository(modelContext: container.mainContext)
        let youTube = MockPlaybackEngine()
        let directAudio = MockPlaybackEngine()
        let audioSession = MockAudioSessionManager()
        let nowPlaying = MockNowPlayingController()

        weak var weakCoordinator: PlayerCoordinator?
        do {
            let coordinator = PlayerCoordinator(
                youTubeEngine: youTube,
                directAudioEngine: directAudio,
                audioSessionManager: audioSession,
                nowPlayingController: nowPlaying,
                libraryRepository: repository
            )
            weakCoordinator = coordinator

            let track = Self.makeYouTubeTrack(id: "deinit-1", videoID: "deinitVid01")
            coordinator.play(track)
            youTube.emit(.stateChanged(.playing))
            await settle { coordinator.isPlaying }
            #expect(coordinator.isPlaying)
        }

        await settle { weakCoordinator == nil }
        #expect(weakCoordinator == nil)
    }
}
