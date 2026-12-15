import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import MusiVibe

@Suite("ListeningStatsTests")
struct ListeningStatsTests {
    private static func makeHistoryItem(
        id: String,
        title: String,
        artist: String,
        durationSeconds: TimeInterval? = 180,
        playCount: Int,
        playedAtOffset: TimeInterval
    ) -> ListeningHistoryItem {
        let track = Track(
            id: id,
            title: title,
            artistName: artist,
            artworkURL: URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"),
            durationSeconds: durationSeconds,
            source: .youTube(videoID: id)
        )
        return ListeningHistoryItem(
            track: track,
            lastPlayedAt: Date(timeIntervalSince1970: 1_700_000_000 + playedAtOffset),
            playCount: playCount
        )
    }

    @Test func emptyHistoryProducesEmptySnapshot() {
        let snapshot = ListeningStatsCalculator.build(
            from: [],
            favoritesCount: 2,
            playlistsCount: 1,
            localAudioCount: 3
        )

        #expect(snapshot.isEmpty == true)
        #expect(snapshot.totalPlays == 0)
        #expect(snapshot.uniqueTracksCount == 0)
        #expect(snapshot.uniqueArtistsCount == 0)
        #expect(snapshot.estimatedListeningSeconds == 0)
        #expect(snapshot.favoritesCount == 2)
        #expect(snapshot.playlistsCount == 1)
        #expect(snapshot.localAudioCount == 3)
        #expect(snapshot.topTracks.isEmpty)
        #expect(snapshot.topArtists.isEmpty)
        #expect(snapshot.recentItems.isEmpty)
    }

    @Test func aggregatesTotalPlaysDurationTopTracksTopArtistsAndRecentItems() {
        let items: [ListeningHistoryItem] = [
            Self.makeHistoryItem(
                id: "trackVid001",
                title: "Get Lucky",
                artist: "Daft Punk",
                durationSeconds: 240,
                playCount: 5,
                playedAtOffset: 300
            ),
            Self.makeHistoryItem(
                id: "trackVid002",
                title: "Instant Crush",
                artist: "daft punk",
                durationSeconds: 300,
                playCount: 2,
                playedAtOffset: 200
            ),
            Self.makeHistoryItem(
                id: "trackVid003",
                title: "Blinding Lights",
                artist: "The Weeknd",
                durationSeconds: 200,
                playCount: 6,
                playedAtOffset: 400
            ),
            Self.makeHistoryItem(
                id: "trackVid004",
                title: "No Duration Song",
                artist: "Justice",
                durationSeconds: nil,
                playCount: 1,
                playedAtOffset: 100
            )
        ]

        let snapshot = ListeningStatsCalculator.build(
            from: items,
            favoritesCount: 3,
            playlistsCount: 2,
            localAudioCount: 1,
            topTracksLimit: 2,
            topArtistsLimit: 2,
            recentLimit: 2
        )

        #expect(snapshot.isEmpty == false)
        #expect(snapshot.totalPlays == 14)
        #expect(snapshot.uniqueTracksCount == 4)
        #expect(snapshot.uniqueArtistsCount == 3) // Daft Punk (case-insensitive) + The Weeknd + Justice
        // 5*240 + 2*300 + 6*200 + 1*0 = 1200 + 600 + 1200 = 3000s
        #expect(snapshot.estimatedListeningSeconds == 3_000)

        // Top tracks sorted by playCount descending, capped to 2
        #expect(snapshot.topTracks.map(\.track.id) == ["trackVid003", "trackVid001"])

        // Top artists aggregated case-insensitively: Daft Punk (7) > The Weeknd (6)
        #expect(snapshot.topArtists.count == 2)
        #expect(snapshot.topArtists[0].artistName == "Daft Punk")
        #expect(snapshot.topArtists[0].totalPlays == 7)
        #expect(snapshot.topArtists[0].uniqueTrackCount == 2)
        #expect(snapshot.topArtists[1].artistName == "The Weeknd")
        #expect(snapshot.topArtists[1].totalPlays == 6)

        // Recent items sorted by playedAt descending, capped to 2
        #expect(snapshot.recentItems.map(\.track.id) == ["trackVid003", "trackVid001"])
    }

    @Test func formattedDurationHandlesZeroMinutesHoursAndNonFiniteValues() {
        #expect(ListeningStatsCalculator.formattedDuration(0) == "0 min")
        #expect(ListeningStatsCalculator.formattedDuration(-10) == "0 min")
        #expect(ListeningStatsCalculator.formattedDuration(.nan) == "0 min")
        #expect(ListeningStatsCalculator.formattedDuration(.infinity) == "0 min")
        #expect(ListeningStatsCalculator.formattedDuration(45) == "< 1 min")
        #expect(ListeningStatsCalculator.formattedDuration(60) == "1 min")
        #expect(ListeningStatsCalculator.formattedDuration(3_000) == "50 min")
        #expect(ListeningStatsCalculator.formattedDuration(3_600) == "1 h")
        #expect(ListeningStatsCalculator.formattedDuration(5_400) == "1 h 30 min")
    }

    @MainActor
    @Test func homeStatsAndFixedHeaderComponentsConstructCleanly() throws {
        let modelContainer = try ModelContainerFactory.makeInMemory()
        let repository = SwiftDataLibraryRepository(modelContext: modelContainer.mainContext)
        let libraryViewModel = LibraryViewModel(repository: repository)
        let coordinator = PlayerCoordinator(
            youTubeEngine: HomeStatsStubEngine(),
            directAudioEngine: HomeStatsStubEngine(),
            audioSessionManager: HomeStatsStubSession(),
            nowPlayingController: HomeStatsStubNowPlaying(),
            libraryRepository: repository
        )
        defer { coordinator.tearDown() }

        // Empty HomeStatsView
        _ = HomeStatsView(
            libraryViewModel: libraryViewModel,
            playerCoordinator: coordinator,
            onExploreDiscover: {},
            onSearchArtist: { _ in }
        )

        // Populated HomeStatsView
        let track = Track(
            id: "home-view-track-1",
            title: "Midnight City",
            artistName: "M83",
            durationSeconds: 243,
            source: .youTube(videoID: "dX3k_QDnzHE")
        )
        try repository.recordPlay(track)
        libraryViewModel.load()

        _ = HomeStatsView(
            libraryViewModel: libraryViewModel,
            playerCoordinator: coordinator,
            onExploreDiscover: {},
            onSearchArtist: { _ in }
        )

        _ = FixedTopHeaderView(AppTab.home.localizedTitleKey)
        _ = FixedTopHeaderView(AppTab.library.localizedTitleKey) {
            Image(systemName: "plus")
        }
        _ = InlineSearchFieldBar(
            text: .constant("M83"),
            promptKey: LocalizedStringKey("search.prompt")
        )
    }
}

@MainActor
private final class HomeStatsStubEngine: PlaybackEngine {
    let events: AsyncStream<PlaybackEngineEvent>
    private let continuation: AsyncStream<PlaybackEngineEvent>.Continuation

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: PlaybackEngineEvent.self)
        self.events = stream
        self.continuation = continuation
    }

    deinit {
        continuation.finish()
    }

    func load(_ track: Track, autoPlay: Bool) {}
    func play() {}
    func pause() {}
    func seek(to time: TimeInterval) {}
    func stop() {}
}

@MainActor
private final class HomeStatsStubSession: AudioSessionManaging {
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
private final class HomeStatsStubNowPlaying: NowPlayingControlling {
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
