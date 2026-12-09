import Foundation
import Observation
import SwiftData
import Synchronization
import Testing
@testable import MusiVibe

@Suite("LibraryViewModelTests")
@MainActor
struct LibraryViewModelTests {
    private struct TestHarness {
        let container: ModelContainer
        let clock: TestClock
        let repository: SwiftDataLibraryRepository
        let viewModel: LibraryViewModel
    }

    private func makeHarness(
        initialDate: Date = Date(timeIntervalSince1970: 1_733_800_000)
    ) throws -> TestHarness {
        let container = try ModelContainerFactory.makeInMemory()
        let clock = TestClock(initialDate: initialDate)
        let repository = SwiftDataLibraryRepository(
            modelContext: container.mainContext,
            timeProvider: clock
        )
        let viewModel = LibraryViewModel(repository: repository)
        return TestHarness(
            container: container,
            clock: clock,
            repository: repository,
            viewModel: viewModel
        )
    }

    private func makeTrack(
        id: String,
        title: String? = nil,
        artistName: String = "MusiVibe Artist",
        artworkURL: URL? = nil,
        durationSeconds: TimeInterval? = 210
    ) -> Track {
        Track(
            id: id,
            title: title ?? "Track \(id)",
            artistName: artistName,
            artworkURL: artworkURL,
            durationSeconds: durationSeconds,
            source: .youTube(videoID: id)
        )
    }

    @Test func loadPopulatesFavoritesPlaylistsAndHistory() throws {
        let harness = try makeHarness()
        let favA = makeTrack(id: "fav-1", title: "Sunset Drive")
        let favB = makeTrack(id: "fav-2", title: "Midnight Echo")
        let histA = makeTrack(id: "hist-1", title: "Morning Coffee")
        let histB = makeTrack(id: "hist-2", title: "Late Night Jazz")

        try harness.repository.toggleFavorite(favA)
        harness.clock.advance(by: 10)
        try harness.repository.toggleFavorite(favB)

        harness.clock.advance(by: 10)
        let firstPlaylist = try harness.repository.createPlaylist(name: "Chill")
        harness.clock.advance(by: 10)
        let secondPlaylist = try harness.repository.createPlaylist(name: "Workout")
        try harness.repository.addTrack(favA, toPlaylist: secondPlaylist.id)

        harness.clock.advance(by: 10)
        try harness.repository.recordPlay(histA)
        harness.clock.advance(by: 10)
        try harness.repository.recordPlay(histB)

        #expect(harness.viewModel.favorites.isEmpty)
        #expect(harness.viewModel.playlists.isEmpty)
        #expect(harness.viewModel.listeningHistory.isEmpty)

        harness.viewModel.load()

        #expect(harness.viewModel.favorites.map(\.id) == [favB.id, favA.id])
        #expect(harness.viewModel.favoriteTrackIDs == [favA.id, favB.id])
        #expect(harness.viewModel.playlists.map(\.id) == [secondPlaylist.id, firstPlaylist.id])
        #expect(harness.viewModel.playlists.first?.trackCount == 1)
        #expect(harness.viewModel.listeningHistory.map(\.track.id) == [histB.id, histA.id])
        #expect(harness.viewModel.errorMessageKey == nil)
    }

    @Test func filterTextFiltersPlaylistsFavoritesAndHistoryCaseAndDiacriticInsensitively() throws {
        let harness = try makeHarness()
        let energyTrack = makeTrack(
            id: "fav-energy",
            title: "Énergie Solaire",
            artistName: "DJ Lumière"
        )
        let artistMatchTrack = makeTrack(
            id: "fav-artist-match",
            title: "Pluie Calme",
            artistName: "Collectif Énergétique"
        )
        let chillTrack = makeTrack(
            id: "fav-chill",
            title: "Nuit Douce",
            artistName: "Lune"
        )
        let historyEnergy = makeTrack(
            id: "hist-energy",
            title: "Énergie Live",
            artistName: "Orchestre"
        )
        let historyQuiet = makeTrack(
            id: "hist-quiet",
            title: "Brise",
            artistName: "Océan"
        )

        try harness.repository.createPlaylist(name: "Chill Nuit")
        harness.clock.advance(by: 10)
        try harness.repository.createPlaylist(name: "Énergie Matinale")

        try harness.repository.toggleFavorite(energyTrack)
        harness.clock.advance(by: 10)
        try harness.repository.toggleFavorite(artistMatchTrack)
        harness.clock.advance(by: 10)
        try harness.repository.toggleFavorite(chillTrack)

        try harness.repository.recordPlay(historyQuiet)
        harness.clock.advance(by: 10)
        try harness.repository.recordPlay(historyEnergy)

        harness.viewModel.load()

        #expect(harness.viewModel.isFiltering == false)
        #expect(harness.viewModel.filteredPlaylists.count == 2)
        #expect(harness.viewModel.filteredFavorites.count == 3)
        #expect(harness.viewModel.filteredHistory.count == 2)

        harness.viewModel.filterText = "   \t\n  "
        #expect(harness.viewModel.normalizedFilter.isEmpty)
        #expect(harness.viewModel.isFiltering == false)
        #expect(harness.viewModel.filteredPlaylists.count == 2)

        harness.viewModel.filterText = "  ener  "
        #expect(harness.viewModel.normalizedFilter == "ener")
        #expect(harness.viewModel.isFiltering == true)
        #expect(harness.viewModel.filteredPlaylists.map(\.name) == ["Énergie Matinale"])
        #expect(
            harness.viewModel.filteredFavorites.map(\.id)
                == [artistMatchTrack.id, energyTrack.id]
        )
        #expect(harness.viewModel.filteredHistory.map(\.track.id) == [historyEnergy.id])

        harness.viewModel.filterText = "no-such-match-xyz"
        #expect(harness.viewModel.isFiltering == true)
        #expect(harness.viewModel.filteredPlaylists.isEmpty)
        #expect(harness.viewModel.filteredFavorites.isEmpty)
        #expect(harness.viewModel.filteredHistory.isEmpty)
    }

    @Test func createRenameAndDeletePlaylistUpdatesStateAndRejectsBlankNames() throws {
        let harness = try makeHarness()

        #expect(harness.viewModel.createPlaylist(name: "   \n\t  ") == nil)
        #expect(harness.viewModel.errorMessageKey == "playlist.error.invalid_name")
        #expect(harness.viewModel.playlists.isEmpty)

        harness.viewModel.dismissError()
        #expect(harness.viewModel.errorMessageKey == nil)

        let created = try #require(
            harness.viewModel.createPlaylist(name: "  Focus   Session  ")
        )
        #expect(created.name == "Focus Session")
        #expect(harness.viewModel.playlists.map(\.id) == [created.id])
        #expect(harness.viewModel.errorMessageKey == nil)

        #expect(harness.viewModel.renamePlaylist(id: created.id, newName: "   ") == false)
        #expect(harness.viewModel.errorMessageKey == "playlist.error.invalid_name")
        #expect(harness.viewModel.playlists.first?.name == "Focus Session")

        harness.clock.advance(by: 60)
        #expect(harness.viewModel.renamePlaylist(id: created.id, newName: "Deep Focus") == true)
        #expect(harness.viewModel.errorMessageKey == nil)
        #expect(harness.viewModel.playlists.first?.name == "Deep Focus")
        #expect(harness.viewModel.playlistDetail(id: created.id)?.name == "Deep Focus")

        #expect(harness.viewModel.renamePlaylist(id: UUID(), newName: "Ghost") == false)
        #expect(harness.viewModel.errorMessageKey == "playlist.error.operation_failed")

        harness.viewModel.deletePlaylist(id: created.id)
        #expect(harness.viewModel.errorMessageKey == nil)
        #expect(harness.viewModel.playlists.isEmpty)
        #expect(harness.viewModel.playlistDetail(id: created.id) == nil)
    }

    @Test func toggleFavoriteUpdatesFavoritesListAndFavoriteTrackIDsSet() throws {
        let harness = try makeHarness()
        let trackA = makeTrack(id: "A", title: "Alpha")
        let trackB = makeTrack(id: "B", title: "Beta")

        #expect(harness.viewModel.favorites.isEmpty)
        #expect(harness.viewModel.favoriteTrackIDs.isEmpty)

        #expect(harness.viewModel.toggleFavorite(trackA) == true)
        #expect(harness.viewModel.favorites.map(\.id) == ["A"])
        #expect(harness.viewModel.favoriteTrackIDs == ["A"])

        harness.clock.advance(by: 15)
        #expect(harness.viewModel.toggleFavorite(trackB) == true)
        #expect(harness.viewModel.favorites.map(\.id) == ["B", "A"])
        #expect(harness.viewModel.favoriteTrackIDs == ["A", "B"])

        #expect(harness.viewModel.toggleFavorite(trackA) == false)
        #expect(harness.viewModel.favorites.map(\.id) == ["B"])
        #expect(harness.viewModel.favoriteTrackIDs == ["B"])
        #expect(harness.viewModel.errorMessageKey == nil)
    }

    @Test func addMoveAndRemoveTrackInPlaylistUpdatesSummaryCountAndDetailOrder() throws {
        let harness = try makeHarness()
        let coverURL = try #require(
            URL(string: "https://i.ytimg.com/vi/trackA123/hqdefault.jpg")
        )
        let trackA = makeTrack(id: "A", artworkURL: coverURL)
        let trackB = makeTrack(id: "B")
        let trackC = makeTrack(id: "C")

        let playlist = try #require(harness.viewModel.createPlaylist(name: "Roadtrip"))

        #expect(harness.viewModel.addTrack(trackA, toPlaylist: playlist.id) == true)
        #expect(harness.viewModel.addTrack(trackB, toPlaylist: playlist.id) == true)
        #expect(harness.viewModel.addTrack(trackC, toPlaylist: playlist.id) == true)
        #expect(harness.viewModel.addTrack(trackB, toPlaylist: playlist.id) == false)

        #expect(harness.viewModel.playlists.first?.trackCount == 3)
        #expect(harness.viewModel.playlists.first?.coverArtworkURL == coverURL)
        #expect(harness.viewModel.containsTrack(trackID: "A", inPlaylist: playlist.id) == true)
        #expect(harness.viewModel.containsTrack(trackID: "Z", inPlaylist: playlist.id) == false)
        #expect(
            harness.viewModel.playlistDetail(id: playlist.id)?.tracks.map(\.id)
                == ["A", "B", "C"]
        )

        harness.clock.advance(by: 10)
        harness.viewModel.moveTracks(
            inPlaylist: playlist.id,
            fromOffsets: IndexSet(integer: 2),
            toOffset: 0
        )
        #expect(
            harness.viewModel.playlistDetail(id: playlist.id)?.tracks.map(\.id)
                == ["C", "A", "B"]
        )

        harness.clock.advance(by: 10)
        harness.viewModel.removeTrack(trackID: "A", fromPlaylist: playlist.id)
        #expect(harness.viewModel.playlists.first?.trackCount == 2)
        #expect(harness.viewModel.containsTrack(trackID: "A", inPlaylist: playlist.id) == false)
        #expect(
            harness.viewModel.playlistDetail(id: playlist.id)?.tracks.map(\.id)
                == ["C", "B"]
        )
        #expect(harness.viewModel.errorMessageKey == nil)
    }

    @Test func clearListeningHistoryEmptiesHistoryList() throws {
        let harness = try makeHarness()
        try harness.repository.recordPlay(makeTrack(id: "H1", title: "First"))
        harness.clock.advance(by: 30)
        try harness.repository.recordPlay(makeTrack(id: "H2", title: "Second"))

        harness.viewModel.load()
        #expect(harness.viewModel.listeningHistory.count == 2)

        harness.viewModel.clearListeningHistory()

        #expect(harness.viewModel.listeningHistory.isEmpty)
        #expect(harness.viewModel.filteredHistory.isEmpty)
        #expect(try harness.repository.fetchListeningHistory().isEmpty)
        #expect(harness.viewModel.errorMessageKey == nil)
    }

    @MainActor
    @Test func moveTracksInvalidatesPlaylistDetailObservationWithoutClockAdvance() throws {
        let harness = try makeHarness()
        let playlist = try #require(harness.viewModel.createPlaylist(name: "Observation Mix"))
        #expect(harness.viewModel.addTrack(makeTrack(id: "A"), toPlaylist: playlist.id) == true)
        #expect(harness.viewModel.addTrack(makeTrack(id: "B"), toPlaylist: playlist.id) == true)
        #expect(harness.viewModel.addTrack(makeTrack(id: "C"), toPlaylist: playlist.id) == true)

        let observationFlag = ObservationFlag()
        let initialOrder = withObservationTracking {
            harness.viewModel.playlistDetail(id: playlist.id)?.tracks.map(\.id)
        } onChange: {
            observationFlag.markTriggered()
        }

        #expect(initialOrder == ["A", "B", "C"])
        #expect(observationFlag.isTriggered == false)

        // Intentionally do not advance TestClock so summary metadata (`updatedAt`, `trackCount`, `coverArtworkURL`) stays equal.
        harness.viewModel.moveTracks(
            inPlaylist: playlist.id,
            fromOffsets: IndexSet(integer: 2),
            toOffset: 0
        )

        #expect(observationFlag.isTriggered == true)
        #expect(
            harness.viewModel.playlistDetail(id: playlist.id)?.tracks.map(\.id)
                == ["C", "A", "B"]
        )
    }
}

private final class ObservationFlag: Sendable {
    private let triggered = Mutex(false)

    func markTriggered() {
        triggered.withLock { $0 = true }
    }

    var isTriggered: Bool {
        triggered.withLock { $0 }
    }
}
