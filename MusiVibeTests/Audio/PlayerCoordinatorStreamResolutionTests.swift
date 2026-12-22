import Foundation
import SwiftData
import Testing
@testable import MusiVibe

@Suite("PlayerCoordinatorStreamResolutionTests")
@MainActor
struct PlayerCoordinatorStreamResolutionTests {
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

        func play() { playCalls += 1 }
        func pause() { pauseCalls += 1 }
        func seek(to time: TimeInterval) { seekTimes.append(time) }
        func stop() {
            stopCalls += 1
            continuation.yield(.stateChanged(.idle))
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

        init() {
            let (stream, continuation) = AsyncStream.makeStream(of: AudioSessionEvent.self)
            self.events = stream
            self.continuation = continuation
        }

        deinit {
            continuation.finish()
        }

        func activateForPlayback() throws { isActive = true }
        func deactivate() { isActive = false }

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

        let commands: AsyncStream<RemotePlaybackCommand>
        private let continuation: AsyncStream<RemotePlaybackCommand>.Continuation
        var activeStates: [ActiveState] = []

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

        func update(with snapshot: NowPlayingSnapshot?) {}
        func updateQueueAvailability(hasNext: Bool, hasPrevious: Bool) {}
        func clear() {}
    }

    private actor MockStreamResolver: YouTubeAudioStreamResolving {
        private var responsesByVideoID: [String: URL?]
        private var gatedContinuations: [String: CheckedContinuation<URL?, Never>] = [:]
        private let gatedVideoIDs: Set<String>
        private(set) var resolvedRequests: [String] = []
        private(set) var invalidatedVideoIDs: [String] = []

        init(
            responsesByVideoID: [String: URL?] = [:],
            gatedVideoIDs: Set<String> = []
        ) {
            self.responsesByVideoID = responsesByVideoID
            self.gatedVideoIDs = gatedVideoIDs
        }

        func resolveAudioStreamURL(for videoID: String) async -> URL? {
            resolvedRequests.append(videoID)
            if gatedVideoIDs.contains(videoID) {
                return await withCheckedContinuation { continuation in
                    gatedContinuations[videoID] = continuation
                }
            }
            return responsesByVideoID[videoID] ?? nil
        }

        func completeGated(videoID: String, with url: URL?) {
            if let continuation = gatedContinuations.removeValue(forKey: videoID) {
                continuation.resume(returning: url)
            }
        }

        func hasWaitingContinuation(for videoID: String) -> Bool {
            gatedContinuations[videoID] != nil
        }

        func invalidateCachedStream(for videoID: String) {
            invalidatedVideoIDs.append(videoID)
        }
    }

    private actor MockResolverHTTPClient: HTTPClientProtocol {
        private var responses: [Result<HTTPResponse, NetworkError>] = []
        private(set) var requestCount: Int = 0

        func enqueue(_ items: Result<HTTPResponse, NetworkError>...) {
            responses.append(contentsOf: items)
        }

        func send(_ request: URLRequest) async throws(NetworkError) -> HTTPResponse {
            requestCount += 1
            guard !responses.isEmpty else {
                throw .invalidResponse
            }
            switch responses.removeFirst() {
            case .success(let response):
                return response
            case .failure(let error):
                throw error
            }
        }
    }

    private struct Harness {
        let coordinator: PlayerCoordinator
        let youTube: MockPlaybackEngine
        let directAudio: MockPlaybackEngine
        let audioSession: MockAudioSessionManager
        let nowPlaying: MockNowPlayingController
        let modelContainer: ModelContainer
    }

    private func makeHarness(resolver: any YouTubeAudioStreamResolving) throws -> Harness {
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
            streamResolver: resolver
        )
        return Harness(
            coordinator: coordinator,
            youTube: youTube,
            directAudio: directAudio,
            audioSession: audioSession,
            nowPlaying: nowPlaying,
            modelContainer: container
        )
    }

    private func settle(maxYields: Int = 200, until condition: () -> Bool) async {
        for _ in 0..<maxYields {
            if condition() {
                return
            }
            await Task.yield()
        }
    }

    @Test func resolvedM4ARoutesYouTubeTrackToAVPlayerWithFullControlNowPlaying() async throws {
        let m4aURL = try #require(URL(string: "https://rr1---sn.googlevideo.com/videoplayback?itag=140"))
        let resolver = MockStreamResolver(responsesByVideoID: ["vidAudio001": m4aURL])
        let harness = try makeHarness(resolver: resolver)
        defer { harness.coordinator.tearDown() }

        let track = Track(
            id: "vidAudio001",
            title: "Lock Screen Groove",
            artistName: "Synth Artist",
            durationSeconds: 200,
            source: .youTube(videoID: "vidAudio001")
        )
        harness.coordinator.play(track)

        await settle { harness.directAudio.loadedTracks.count == 1 }

        #expect(harness.directAudio.loadedTracks.count == 1)
        #expect(harness.directAudio.loadedTracks[0].track.source == .directAudio(url: m4aURL))
        #expect(harness.directAudio.loadedTracks[0].autoPlay == true)
        #expect(harness.youTube.loadedTracks.isEmpty)
        #expect(harness.coordinator.currentTrack == track)
        #expect(harness.coordinator.isYouTubeSourceActive == true)
        #expect(harness.nowPlaying.activeStates.last == .init(isActive: true, mode: .fullControl))
    }

    @Test func failedResolutionFallsBackAutomaticallyToYouTubePlayerEngine() async throws {
        let resolver = MockStreamResolver(responsesByVideoID: ["vidFallback1": nil])
        let harness = try makeHarness(resolver: resolver)
        defer { harness.coordinator.tearDown() }

        let track = Track(
            id: "vidFallback1",
            title: "WebM Only Song",
            artistName: "Artist",
            source: .youTube(videoID: "vidFallback1")
        )
        harness.coordinator.play(track)

        await settle { harness.youTube.loadedTracks.count == 1 }

        #expect(harness.youTube.loadedTracks.count == 1)
        #expect(harness.youTube.loadedTracks[0].track == track)
        #expect(harness.directAudio.loadedTracks.isEmpty)
        #expect(harness.nowPlaying.activeStates.last == .init(isActive: true, mode: .coordinatedWebView))
    }

    @Test func midPlaybackFailureOnResolvedM4AInvalidatesCacheFallsBackToYouTubeAndResumesPosition() async throws {
        let m4aURL = try #require(URL(string: "https://rr1---sn.googlevideo.com/videoplayback?itag=140"))
        let resolver = MockStreamResolver(responsesByVideoID: ["vidExpire01": m4aURL])
        let harness = try makeHarness(resolver: resolver)
        defer { harness.coordinator.tearDown() }

        let track = Track(
            id: "vidExpire01",
            title: "Expiring Stream",
            artistName: "Artist",
            durationSeconds: 240,
            source: .youTube(videoID: "vidExpire01")
        )
        harness.coordinator.play(track)
        await settle { harness.directAudio.loadedTracks.count == 1 }

        harness.directAudio.emit(.stateChanged(.playing))
        harness.directAudio.emit(.progress(currentTime: 42.5, duration: 240))
        await settle { harness.coordinator.currentTime == 42.5 }

        // Simulate mid-playback 403 / stream expiry on AVPlayerAudioEngine.
        harness.directAudio.emit(.stateChanged(.failed(.playbackFailed("HTTP 403"))))
        await settle { harness.youTube.loadedTracks.count == 1 }

        #expect(harness.coordinator.inlineNotice == nil)
        #expect(harness.youTube.loadedTracks[0].track == track)
        #expect(harness.nowPlaying.activeStates.last == .init(isActive: true, mode: .coordinatedWebView))

        // Wait for cache invalidation task.
        for _ in 0..<200 {
            if await resolver.invalidatedVideoIDs == ["vidExpire01"] {
                break
            }
            await Task.yield()
        }
        #expect(await resolver.invalidatedVideoIDs == ["vidExpire01"])

        // Once YouTubePlayerEngine starts playing, PlayerCoordinator seeks to the last known position.
        harness.youTube.emit(.stateChanged(.playing))
        await settle { harness.youTube.seekTimes == [42.5] }
        #expect(harness.youTube.seekTimes == [42.5])
    }

    @Test func enablingVideoVisibilityHandsOffResolvedM4AToYouTubeAndSkipsResolverForNextTracks() async throws {
        let m4aURL = try #require(URL(string: "https://rr1---sn.googlevideo.com/videoplayback?itag=140"))
        let resolver = MockStreamResolver(responsesByVideoID: ["vidHandoff1": m4aURL, "vidVideoMode": m4aURL])
        let harness = try makeHarness(resolver: resolver)
        defer { harness.coordinator.tearDown() }

        let firstTrack = Track(
            id: "vidHandoff1",
            title: "Music Video",
            artistName: "Artist",
            durationSeconds: 180,
            source: .youTube(videoID: "vidHandoff1")
        )
        harness.coordinator.play(firstTrack)
        await settle { harness.directAudio.loadedTracks.count == 1 }

        harness.directAudio.emit(.stateChanged(.playing))
        harness.directAudio.emit(.progress(currentTime: 30, duration: 180))
        await settle { harness.coordinator.currentTime == 30 }

        harness.coordinator.toggleVideoVisibility()
        #expect(harness.coordinator.isVideoVisible == true)
        #expect(harness.youTube.loadedTracks.count == 1)
        #expect(harness.youTube.loadedTracks[0].track == firstTrack)

        harness.youTube.emit(.stateChanged(.playing))
        await settle { harness.youTube.seekTimes == [30] }
        #expect(harness.youTube.seekTimes == [30])

        // While video mode stays active, new YouTube tracks go straight to YouTubePlayerEngine without resolving M4A.
        let secondTrack = Track(
            id: "vidVideoMode",
            title: "Second Video",
            artistName: "Artist",
            source: .youTube(videoID: "vidVideoMode")
        )
        harness.coordinator.play(secondTrack)
        #expect(harness.youTube.loadedTracks.count == 2)
        #expect(harness.directAudio.loadedTracks.count == 1)
        #expect(await resolver.resolvedRequests == ["vidHandoff1"])
    }

    @Test func rapidSkipDiscardsStaleAsyncStreamResolution() async throws {
        let staleURL = try #require(URL(string: "https://rr1---sn.googlevideo.com/videoplayback?id=stale"))
        let freshURL = try #require(URL(string: "https://rr1---sn.googlevideo.com/videoplayback?id=fresh"))
        let resolver = MockStreamResolver(
            responsesByVideoID: ["vidFresh002": freshURL],
            gatedVideoIDs: ["vidStale001"]
        )
        let harness = try makeHarness(resolver: resolver)
        defer { harness.coordinator.tearDown() }

        let staleTrack = Track(
            id: "vidStale001",
            title: "Slow Resolution",
            artistName: "Artist",
            source: .youTube(videoID: "vidStale001")
        )
        let freshTrack = Track(
            id: "vidFresh002",
            title: "Fast Resolution",
            artistName: "Artist",
            source: .youTube(videoID: "vidFresh002")
        )

        harness.coordinator.play(staleTrack)
        for _ in 0..<200 {
            if await resolver.hasWaitingContinuation(for: "vidStale001") {
                break
            }
            await Task.yield()
        }

        // User skips before the first resolution returns.
        harness.coordinator.play(freshTrack)
        await settle { harness.directAudio.loadedTracks.count == 1 }

        // Complete the stale resolution afterwards; it must be ignored.
        await resolver.completeGated(videoID: "vidStale001", with: staleURL)
        for _ in 0..<25 {
            await Task.yield()
        }

        #expect(harness.directAudio.loadedTracks.count == 1)
        #expect(harness.directAudio.loadedTracks[0].track.id == "vidFresh002")
        #expect(harness.directAudio.loadedTracks[0].track.source == .directAudio(url: freshURL))
    }

    @Test func invidiousAudioStreamResolverCaches5MinutesAndInvalidatesOnDemand() async throws {
        let clock = TestClock()
        let baseURL = try InvidiousEndpoint.normalizedBaseURL("https://invidious.f5.si")
        let registry = InvidiousInstanceRegistry(
            seedInstances: [InvidiousInstance(name: "f5", baseURL: baseURL, region: "JP")],
            timeProvider: clock
        )
        let httpClient = MockResolverHTTPClient()

        let watchFixture = #"""
        {
          "videoId": "cacheVid001",
          "liveNow": false,
          "adaptiveFormats": [
            {
              "url": "https://rr3---sn.googlevideo.com/videoplayback?itag=140&v=1",
              "type": "audio/mp4; codecs=\"mp4a.40.2\"",
              "bitrate": "128000",
              "itag": "140"
            }
          ]
        }
        """#
        let refreshedFixture = #"""
        {
          "videoId": "cacheVid001",
          "liveNow": false,
          "adaptiveFormats": [
            {
              "url": "https://rr3---sn.googlevideo.com/videoplayback?itag=140&v=2",
              "type": "audio/mp4; codecs=\"mp4a.40.2\"",
              "bitrate": "128000",
              "itag": "140"
            }
          ]
        }
        """#

        await httpClient.enqueue(
            .success(HTTPResponse(data: Data(watchFixture.utf8), statusCode: 200)),
            .success(HTTPResponse(data: Data(refreshedFixture.utf8), statusCode: 200))
        )

        let resolver = InvidiousAudioStreamResolver(
            httpClient: httpClient,
            instanceRegistry: registry,
            timeProvider: clock
        )

        let first = await resolver.resolveAudioStreamURL(for: "cacheVid001")
        #expect(first?.absoluteString == "https://rr3---sn.googlevideo.com/videoplayback?itag=140&v=1")
        #expect(await httpClient.requestCount == 1)

        // Within 5-minute TTL -> served from cache.
        clock.advance(by: 120)
        let cached = await resolver.resolveAudioStreamURL(for: "cacheVid001")
        #expect(cached == first)
        #expect(await httpClient.requestCount == 1)

        // After invalidation (e.g., mid-stream 403) -> fetches fresh stream URL.
        await resolver.invalidateCachedStream(for: "cacheVid001")
        let refreshed = await resolver.resolveAudioStreamURL(for: "cacheVid001")
        #expect(refreshed?.absoluteString == "https://rr3---sn.googlevideo.com/videoplayback?itag=140&v=2")
        #expect(await httpClient.requestCount == 2)
    }

    @Test func pauseAndBackgroundDuringResolutionRespectAutoPlayAndPreserveFullControlLockScreen() async throws {
        let m4aURL = try #require(URL(string: "https://rr1---sn.googlevideo.com/videoplayback?itag=140"))
        let resolver = MockStreamResolver(gatedVideoIDs: ["vidPause001"])
        let harness = try makeHarness(resolver: resolver)
        defer { harness.coordinator.tearDown() }

        let track = Track(
            id: "vidPause001",
            title: "Paused During Resolve",
            artistName: "Artist",
            source: .youTube(videoID: "vidPause001")
        )
        harness.coordinator.play(track)
        for _ in 0..<200 {
            if await resolver.hasWaitingContinuation(for: "vidPause001") {
                break
            }
            await Task.yield()
        }

        harness.coordinator.handleSceneDidEnterBackground()
        #expect(harness.audioSession.isActive == true)
        #expect(harness.nowPlaying.activeStates.last == .init(isActive: true, mode: .fullControl))

        harness.coordinator.pause()
        #expect(harness.coordinator.playbackState == .paused)

        await resolver.completeGated(videoID: "vidPause001", with: m4aURL)
        await settle { harness.directAudio.loadedTracks.count == 1 }

        #expect(harness.directAudio.loadedTracks[0].autoPlay == false)
    }

    @Test func untrustedOrFileURLFromResolverFallsBackSafelyToYouTubeEngine() async throws {
        let localFileURL = try #require(URL(string: "file:///tmp/hijack.m4a"))
        let insecureURL = try #require(URL(string: "http://rr1---sn.googlevideo.com/videoplayback?itag=140"))
        let resolver = MockStreamResolver(responsesByVideoID: [
            "vidFileHack": localFileURL,
            "vidInsecure": insecureURL
        ])
        let harness = try makeHarness(resolver: resolver)
        defer { harness.coordinator.tearDown() }

        let fileTrack = Track(
            id: "vidFileHack",
            title: "File URL Guard",
            artistName: "Artist",
            source: .youTube(videoID: "vidFileHack")
        )
        harness.coordinator.play(fileTrack)
        await settle { harness.youTube.loadedTracks.count == 1 }

        #expect(harness.directAudio.loadedTracks.isEmpty)
        #expect(harness.youTube.loadedTracks.count == 1)
        #expect(harness.youTube.loadedTracks[0].track == fileTrack)
        #expect(harness.nowPlaying.activeStates.last == .init(isActive: true, mode: .coordinatedWebView))

        let insecureTrack = Track(
            id: "vidInsecure",
            title: "HTTP URL Guard",
            artistName: "Artist",
            source: .youTube(videoID: "vidInsecure")
        )
        harness.coordinator.play(insecureTrack)
        await settle { harness.youTube.loadedTracks.count == 2 }

        #expect(harness.directAudio.loadedTracks.isEmpty)
        #expect(harness.youTube.loadedTracks[1].track == insecureTrack)
    }

    @Test func trackEndedOnResolvedM4AChainsNextYouTubeTrackAutomaticallyOnAVPlayer() async throws {
        let firstURL = try #require(URL(string: "https://rr1---sn.googlevideo.com/videoplayback?itag=140&n=1"))
        let secondURL = try #require(URL(string: "https://rr1---sn.googlevideo.com/videoplayback?itag=140&n=2"))
        let resolver = MockStreamResolver(responsesByVideoID: [
            "vidChain001": firstURL,
            "vidChain002": secondURL
        ])
        let harness = try makeHarness(resolver: resolver)
        defer { harness.coordinator.tearDown() }

        let firstTrack = Track(
            id: "vidChain001",
            title: "Track One",
            artistName: "Artist",
            durationSeconds: 180,
            source: .youTube(videoID: "vidChain001")
        )
        let secondTrack = Track(
            id: "vidChain002",
            title: "Track Two",
            artistName: "Artist",
            durationSeconds: 210,
            source: .youTube(videoID: "vidChain002")
        )

        harness.coordinator.play(tracks: [firstTrack, secondTrack], startingAt: 0)
        await settle { harness.directAudio.loadedTracks.count == 1 }

        harness.directAudio.emit(.stateChanged(.playing))
        await settle { harness.coordinator.isPlaying }

        // Background track end automatically resolves and loads track 2 on AVPlayerAudioEngine.
        harness.directAudio.emit(.trackEnded)
        await settle { harness.directAudio.loadedTracks.count == 2 }

        #expect(harness.coordinator.currentTrack == secondTrack)
        #expect(harness.directAudio.loadedTracks[1].track.source == .directAudio(url: secondURL))
        #expect(harness.directAudio.loadedTracks[1].autoPlay == true)
        #expect(harness.youTube.loadedTracks.isEmpty)
        #expect(harness.nowPlaying.activeStates.last == .init(isActive: true, mode: .fullControl))
    }

    @Test func mediaServicesResetDuringAsyncResolutionPreservesFullControlNowPlaying() async throws {
        let resolver = MockStreamResolver(gatedVideoIDs: ["vidReset001"])
        let harness = try makeHarness(resolver: resolver)
        defer { harness.coordinator.tearDown() }

        let track = Track(
            id: "vidReset001",
            title: "Reset During Resolve",
            artistName: "Artist",
            source: .youTube(videoID: "vidReset001")
        )
        harness.coordinator.play(track)
        for _ in 0..<200 {
            if await resolver.hasWaitingContinuation(for: "vidReset001") {
                break
            }
            await Task.yield()
        }

        let initialCount = harness.nowPlaying.activeStates.count
        harness.audioSession.emit(.mediaServicesWereReset)
        await settle { harness.nowPlaying.activeStates.count > initialCount }

        #expect(harness.audioSession.isActive == true)
        #expect(harness.nowPlaying.activeStates.last == .init(isActive: true, mode: .fullControl))
        await resolver.completeGated(videoID: "vidReset001", with: nil)
    }
}
