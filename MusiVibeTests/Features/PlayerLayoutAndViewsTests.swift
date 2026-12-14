import CoreGraphics
import Foundation
import SwiftData
import SwiftUI
import Testing
import WebKit
@testable import MusiVibe

@Suite("PlayerLayoutAndViewsTests")
struct PlayerLayoutAndViewsTests {
    // MARK: - PersistentVideoLayout Invariants (YouTube CGU >= 200x200 pt Floor)

    @Test func expandedAndFloatingVideoFramesAlwaysMeetMinimum200ptFloor() {
        let testSizes: [CGSize] = [
            CGSize(width: 375, height: 667), // iPhone SE portrait
            CGSize(width: 393, height: 852), // iPhone 16/17 portrait
            CGSize(width: 430, height: 932), // iPhone Pro Max portrait
            CGSize(width: 852, height: 393), // iPhone landscape
            CGSize(width: 667, height: 375), // iPhone SE landscape
            CGSize(width: 120, height: 120), // Extreme narrow fallback
            CGSize(width: 0, height: 0),     // Zero layout pass
            CGSize(width: -50, height: CGFloat.nan) // Degenerate inputs
        ]

        for size in testSizes {
            let expanded = PersistentVideoLayout.expandedVideoFrame(in: size, safeTop: 0)
            #expect(expanded.width >= AppMetrics.floatingVideoMinSide)
            #expect(expanded.height >= AppMetrics.floatingVideoMinSide)
            #expect(expanded.minX.isFinite && expanded.minX >= 0)
            #expect(expanded.minY == PersistentVideoLayout.expandedHeaderHeight + PersistentVideoLayout.expandedMediaTopSpacing)

            let floatingVideo = PersistentVideoLayout.collapsedFloatingVideoSize(in: size)
            #expect(floatingVideo.width >= AppMetrics.floatingVideoMinSide)
            #expect(floatingVideo.height >= AppMetrics.floatingVideoMinSide)

            let floatingContainer = PersistentVideoLayout.collapsedFloatingContainerSize(in: size)
            #expect(floatingContainer.width == floatingVideo.width)
            #expect(
                floatingContainer.height == PersistentVideoLayout.floatingHeaderHeight + floatingVideo.height
            )
        }
    }

    @Test func floatingOriginClampsInsideSafeBoundsAndSanitizesNonFiniteCoordinates() {
        let containerSize = CGSize(width: 393, height: 852)
        let safeTop: CGFloat = 59
        let safeBottom: CGFloat = 34
        let cardSize = PersistentVideoLayout.collapsedFloatingContainerSize(in: containerSize)

        let minX = PersistentVideoLayout.floatingEdgeInset
        let maxX = containerSize.width - cardSize.width - PersistentVideoLayout.floatingEdgeInset
        let minY = safeTop + PersistentVideoLayout.floatingEdgeInset
        let maxY = containerSize.height - safeBottom - PersistentVideoLayout.collapsedBottomClearance - cardSize.height

        let defaultOrigin = PersistentVideoLayout.defaultFloatingOrigin(
            in: containerSize,
            safeTop: safeTop,
            safeBottom: safeBottom
        )
        #expect(defaultOrigin.x == maxX)
        #expect(defaultOrigin.y == maxY)

        let tooFarTopLeft = PersistentVideoLayout.clampedFloatingOrigin(
            CGPoint(x: -500, y: -500),
            floatingContainerSize: cardSize,
            in: containerSize,
            safeTop: safeTop,
            safeBottom: safeBottom
        )
        #expect(tooFarTopLeft == CGPoint(x: minX, y: minY))

        let tooFarBottomRight = PersistentVideoLayout.clampedFloatingOrigin(
            CGPoint(x: 9_999, y: 9_999),
            floatingContainerSize: cardSize,
            in: containerSize,
            safeTop: safeTop,
            safeBottom: safeBottom
        )
        #expect(tooFarBottomRight == CGPoint(x: maxX, y: maxY))

        let nonFinite = PersistentVideoLayout.clampedFloatingOrigin(
            CGPoint(x: CGFloat.nan, y: CGFloat.infinity),
            floatingContainerSize: cardSize,
            in: containerSize,
            safeTop: safeTop,
            safeBottom: safeBottom
        )
        #expect(nonFinite == CGPoint(x: minX, y: minY))
    }

    // MARK: - PlayerTimeFormatter

    @Test func timeFormatterHandlesStandardLongAndInvalidDurations() {
        #expect(PlayerTimeFormatter.formatElapsed(0) == "0:00")
        #expect(PlayerTimeFormatter.formatElapsed(74) == "1:14")
        #expect(PlayerTimeFormatter.formatElapsed(3_725) == "1:02:05")
        #expect(PlayerTimeFormatter.formatElapsed(-12) == "0:00")
        #expect(PlayerTimeFormatter.formatElapsed(.nan) == "0:00")
        #expect(PlayerTimeFormatter.formatElapsed(.infinity) == "0:00")

        #expect(PlayerTimeFormatter.formatRemaining(currentTime: 74, duration: 222) == "-2:28")
        #expect(PlayerTimeFormatter.formatRemaining(currentTime: 250, duration: 222) == "-0:00")
        #expect(PlayerTimeFormatter.formatRemaining(currentTime: 10, duration: nil) == "--:--")
        #expect(PlayerTimeFormatter.formatRemaining(currentTime: 10, duration: 0) == "--:--")
        #expect(PlayerTimeFormatter.formatRemaining(currentTime: 10, duration: .nan) == "--:--")
        #expect(PlayerTimeFormatter.formatRemaining(currentTime: .nan, duration: 120) == "-2:00")
    }

    // MARK: - Library Playback Triggers (Zero Network)

    @MainActor
    @Test func libraryPlaybackActionsTriggerOrderedShuffledAndQueueOperations() throws {
        let harness = try makePlaybackHarness()
        defer { harness.coordinator.tearDown() }

        let t1 = makeTrack(id: "lib-1", title: "Alpha")
        let t2 = makeTrack(id: "lib-2", title: "Beta")
        let t3 = makeTrack(id: "lib-3", title: "Gamma")
        let t4 = makeTrack(id: "lib-4", title: "Delta")

        let playlist = try #require(harness.libraryViewModel.createPlaylist(name: "Night Vibes"))
        #expect(harness.libraryViewModel.addTrack(t1, toPlaylist: playlist.id) == true)
        #expect(harness.libraryViewModel.addTrack(t2, toPlaylist: playlist.id) == true)
        #expect(harness.libraryViewModel.addTrack(t3, toPlaylist: playlist.id) == true)

        let playlistTracks = try #require(harness.libraryViewModel.playlistDetail(id: playlist.id)?.tracks)
        #expect(playlistTracks == [t1, t2, t3])

        // Play shuffled starts playback with shuffle enabled and preserves every track
        harness.coordinator.playShuffled(tracks: playlistTracks, startingAt: 1)
        #expect(harness.coordinator.hasActiveSession == true)
        #expect(harness.coordinator.isShuffled == true)
        #expect(harness.coordinator.currentTrack == t2)
        #expect(Set(harness.coordinator.queue.activeTracks.map(\.id)) == ["lib-1", "lib-2", "lib-3"])
        #expect(harness.youTubeEngine.loadedTracks.last == t2)

        // Play in order disables shuffle and starts cleanly at index 0
        harness.coordinator.playInOrder(tracks: playlistTracks)
        #expect(harness.coordinator.isShuffled == false)
        #expect(harness.coordinator.currentTrack == t1)
        #expect(harness.coordinator.upNextTracks == [t2, t3])

        // Insert next & append to queue from Library overflow menus
        harness.coordinator.insertNext(t4)
        #expect(harness.coordinator.upNextTracks == [t4, t2, t3])

        let t5 = makeTrack(id: "lib-5", title: "Epsilon")
        harness.coordinator.appendToQueue(t5)
        #expect(harness.coordinator.upNextTracks == [t4, t2, t3, t5])

        // Tapping a track in Favorites starts the queue at the tapped index
        _ = harness.libraryViewModel.toggleFavorite(t1)
        _ = harness.libraryViewModel.toggleFavorite(t3)
        let favorites = harness.libraryViewModel.filteredFavorites
        #expect(favorites.count == 2)

        harness.coordinator.play(tracks: favorites, startingAt: 1)
        #expect(harness.coordinator.currentTrack == favorites[1])
        #expect(harness.coordinator.upNextTracks.isEmpty)

        // playShuffled on empty tracks stops cleanly
        harness.coordinator.playShuffled(tracks: [])
        #expect(harness.coordinator.hasActiveSession == false)
        #expect(harness.coordinator.playbackState == .idle)
    }

    // MARK: - SwiftUI View Construction

    @MainActor
    @Test func milestone5PlayerAndLibraryViewsConstructCleanly() throws {
        let harness = try makePlaybackHarness()
        defer { harness.coordinator.tearDown() }

        let authorizer = SecretsConfigAuthorizer(
            infoDictionary: ["YOUTUBE_API_KEY": "TEST_YOUTUBE_API_KEY_VALUE"],
            bundleIdentifier: "com.musivibe.ios"
        )
        let extractor = ArtworkColorExtractor { _ in
            throw URLError(.notConnectedToInternet)
        }
        let container = AppContainer(
            authorizer: authorizer,
            modelContainer: harness.modelContainer,
            libraryRepository: harness.repository,
            playerCoordinator: harness.coordinator,
            artworkColorExtractor: extractor
        )

        let playlist = try #require(container.libraryViewModel.createPlaylist(name: "Focus"))
        let track = makeTrack(id: "ui-track-1", title: "Glass Horizon")
        _ = container.libraryViewModel.addTrack(track, toPlaylist: playlist.id)
        container.playerCoordinator.play(track)

        _ = AirPlayRoutePickerView()
        _ = SystemVolumeSliderView()
        _ = MiniPlayerAccessoryView(coordinator: container.playerCoordinator, onExpand: {})
        _ = UpNextQueueSheet(
            coordinator: container.playerCoordinator,
            libraryViewModel: container.libraryViewModel
        )
        _ = PersistentWebViewHost(webView: WKWebView(frame: .zero))
        _ = FullScreenPlayerView(
            coordinator: container.playerCoordinator,
            libraryViewModel: container.libraryViewModel,
            palette: .defaultDark,
            videoSlotSize: CGSize(width: 361, height: 203),
            headerHeight: PersistentVideoLayout.expandedHeaderHeight,
            onCollapse: {}
        )
        _ = PersistentPlayerOverlay(
            coordinator: container.playerCoordinator,
            libraryViewModel: container.libraryViewModel,
            colorExtractor: container.artworkColorExtractor
        )

        // Verify artwork-first default, expanded video, and compact floating mini-window modes construct cleanly.
        #expect(container.playerCoordinator.isVideoVisible == false)
        #expect(container.playerCoordinator.isFloatingVideoEnabled == false)

        container.playerCoordinator.isPlayerExpanded = true
        container.playerCoordinator.toggleVideoVisibility()
        _ = FullScreenPlayerView(
            coordinator: container.playerCoordinator,
            libraryViewModel: container.libraryViewModel,
            palette: .defaultDark,
            videoSlotSize: CGSize(width: 361, height: 203),
            headerHeight: PersistentVideoLayout.expandedHeaderHeight,
            onCollapse: {}
        )

        container.playerCoordinator.isPlayerExpanded = false
        container.playerCoordinator.toggleFloatingVideo()
        _ = PersistentPlayerOverlay(
            coordinator: container.playerCoordinator,
            libraryViewModel: container.libraryViewModel,
            colorExtractor: container.artworkColorExtractor
        )

        // Verify direct audio (local file) renders cleanly in the redesigned player with volume and bottom utility bar.
        let localURL = try #require(URL(string: "file:///tmp/local-track.m4a"))
        let localTrack = Track(
            id: "local-ui-track-1",
            title: "Midnight Drive",
            artistName: "Local Audio",
            durationSeconds: 185,
            source: .directAudio(url: localURL)
        )
        container.playerCoordinator.play(localTrack)
        container.playerCoordinator.isPlayerExpanded = true
        _ = FullScreenPlayerView(
            coordinator: container.playerCoordinator,
            libraryViewModel: container.libraryViewModel,
            palette: .defaultDark,
            videoSlotSize: CGSize(width: 361, height: 203),
            headerHeight: PersistentVideoLayout.expandedHeaderHeight,
            onCollapse: {}
        )
        _ = LibraryView(
            viewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator
        )
        _ = FavoritesListView(
            viewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator
        )
        _ = ListeningHistoryView(
            viewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator
        )
        _ = PlaylistDetailView(
            playlistID: playlist.id,
            viewModel: container.libraryViewModel,
            playerCoordinator: container.playerCoordinator
        )
        _ = RootTabView(container: container)
    }

    // MARK: - Helpers

    @MainActor
    private struct PlaybackHarness {
        let modelContainer: ModelContainer
        let repository: SwiftDataLibraryRepository
        let libraryViewModel: LibraryViewModel
        let youTubeEngine: StubPlayerEngine
        let directAudioEngine: StubPlayerEngine
        let coordinator: PlayerCoordinator
    }

    @MainActor
    private func makePlaybackHarness() throws -> PlaybackHarness {
        let modelContainer = try ModelContainerFactory.makeInMemory()
        let repository = SwiftDataLibraryRepository(modelContext: modelContainer.mainContext)
        let libraryViewModel = LibraryViewModel(repository: repository)
        let youTubeEngine = StubPlayerEngine()
        let directAudioEngine = StubPlayerEngine()
        let coordinator = PlayerCoordinator(
            youTubeEngine: youTubeEngine,
            directAudioEngine: directAudioEngine,
            audioSessionManager: StubAudioSessionManager(),
            nowPlayingController: StubNowPlayingController(),
            libraryRepository: repository,
            onListeningHistoryUpdated: { [weak libraryViewModel] in
                libraryViewModel?.load()
            }
        )
        return PlaybackHarness(
            modelContainer: modelContainer,
            repository: repository,
            libraryViewModel: libraryViewModel,
            youTubeEngine: youTubeEngine,
            directAudioEngine: directAudioEngine,
            coordinator: coordinator
        )
    }

    private func makeTrack(id: String, title: String) -> Track {
        Track(
            id: id,
            title: title,
            artistName: "MusiVibe Artist",
            durationSeconds: 215,
            source: .youTube(videoID: id)
        )
    }
}

@MainActor
private final class StubPlayerEngine: PlaybackEngine {
    let events: AsyncStream<PlaybackEngineEvent>
    private let continuation: AsyncStream<PlaybackEngineEvent>.Continuation
    private(set) var loadedTracks: [Track] = []

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: PlaybackEngineEvent.self)
        self.events = stream
        self.continuation = continuation
    }

    deinit {
        continuation.finish()
    }

    func load(_ track: Track, autoPlay: Bool) {
        loadedTracks.append(track)
    }

    func play() {}
    func pause() {}
    func seek(to time: TimeInterval) {}
    func stop() {}
}

@MainActor
private final class StubAudioSessionManager: AudioSessionManaging {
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

    func activateForPlayback() throws {
        isActive = true
    }

    func deactivate() {
        isActive = false
    }
}

@MainActor
private final class StubNowPlayingController: NowPlayingControlling {
    let commands: AsyncStream<RemotePlaybackCommand>
    private let continuation: AsyncStream<RemotePlaybackCommand>.Continuation

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: RemotePlaybackCommand.self)
        self.commands = stream
        self.continuation = continuation
    }

    deinit {
        continuation.finish()
    }

    func setActive(_ active: Bool, mode: NowPlayingMode) {}
    func update(with snapshot: NowPlayingSnapshot?) {}
    func updateQueueAvailability(hasNext: Bool, hasPrevious: Bool) {}
    func clear() {}
}
