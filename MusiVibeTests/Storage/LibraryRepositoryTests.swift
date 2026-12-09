import Foundation
import SwiftData
import Testing
@testable import MusiVibe

@Suite("LibraryRepositoryTests")
struct LibraryRepositoryTests {
    @MainActor
    private struct TestHarness {
        let container: ModelContainer
        let context: ModelContext
        let clock: TestClock
        let repository: SwiftDataLibraryRepository
    }

    @MainActor
    private func makeHarness(
        initialDate: Date = Date(timeIntervalSince1970: 1_733_700_000)
    ) throws -> TestHarness {
        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext
        let clock = TestClock(initialDate: initialDate)
        let repository = SwiftDataLibraryRepository(
            modelContext: context,
            timeProvider: clock
        )
        return TestHarness(
            container: container,
            context: context,
            clock: clock,
            repository: repository
        )
    }

    private func makeTrack(
        id: String,
        title: String? = nil,
        artistName: String = "MusiVibe Artist",
        artworkURL: URL? = nil,
        durationSeconds: TimeInterval? = 200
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

    @MainActor
    @Test func toggleFavoriteIsIdempotentAndOrderedMostRecentFirst() throws {
        let harness = try makeHarness()
        let trackA = makeTrack(id: "fav-A")
        let trackB = makeTrack(id: "fav-B")
        let trackC = makeTrack(id: "fav-C")

        #expect(try harness.repository.fetchFavorites().isEmpty)
        #expect(try harness.repository.isFavorite(trackID: trackA.id) == false)

        #expect(try harness.repository.toggleFavorite(trackA) == true)
        #expect(try harness.repository.isFavorite(trackID: trackA.id) == true)

        harness.clock.advance(by: 10)
        #expect(try harness.repository.toggleFavorite(trackB) == true)

        harness.clock.advance(by: 10)
        #expect(try harness.repository.toggleFavorite(trackC) == true)

        let initialOrder = try harness.repository.fetchFavorites()
        #expect(initialOrder.map(\.id) == [trackC.id, trackB.id, trackA.id])

        #expect(try harness.repository.toggleFavorite(trackB) == false)
        #expect(try harness.repository.isFavorite(trackID: trackB.id) == false)
        #expect(try harness.repository.fetchFavorites().map(\.id) == [trackC.id, trackA.id])

        harness.clock.advance(by: 10)
        #expect(try harness.repository.toggleFavorite(trackB) == true)
        #expect(try harness.repository.isFavorite(trackID: trackB.id) == true)
        #expect(try harness.repository.fetchFavorites().map(\.id) == [trackB.id, trackC.id, trackA.id])
    }

    @MainActor
    @Test func createRenameAndDeletePlaylistCascadesEntries() throws {
        let initialDate = Date(timeIntervalSince1970: 1_733_700_000)
        let harness = try makeHarness(initialDate: initialDate)
        let artworkURL = try #require(
            URL(string: "https://i.ytimg.com/vi/playlistCover1/hqdefault.jpg")
        )
        let trackA = makeTrack(id: "pl-A", artworkURL: artworkURL)
        let trackB = makeTrack(id: "pl-B")

        #expect(throws: LibraryError.invalidPlaylistName(.emptyInput)) {
            _ = try harness.repository.createPlaylist(name: "   \n\t  ")
        }

        let created = try harness.repository.createPlaylist(name: "  Mix   Nuit  ")
        #expect(created.name == "Mix Nuit")
        #expect(created.trackCount == 0)
        #expect(created.coverArtworkURL == nil)
        #expect(created.createdAt == initialDate)
        #expect(created.updatedAt == initialDate)

        #expect(try harness.repository.addTrack(trackA, toPlaylist: created.id) == true)
        #expect(try harness.repository.addTrack(trackB, toPlaylist: created.id) == true)

        let summariesBeforeRename = try harness.repository.fetchPlaylists()
        #expect(summariesBeforeRename.count == 1)
        #expect(summariesBeforeRename.first?.trackCount == 2)
        #expect(summariesBeforeRename.first?.coverArtworkURL == artworkURL)

        #expect(throws: LibraryError.invalidPlaylistName(.emptyInput)) {
            try harness.repository.renamePlaylist(id: created.id, newName: "   ")
        }

        harness.clock.advance(by: 120)
        try harness.repository.renamePlaylist(id: created.id, newName: "  Soiree   Chill  ")

        let renamedDetail = try harness.repository.fetchPlaylistDetail(id: created.id)
        #expect(renamedDetail.name == "Soiree Chill")
        #expect(renamedDetail.createdAt == initialDate)
        #expect(renamedDetail.updatedAt == initialDate.addingTimeInterval(120))
        #expect(renamedDetail.tracks.map(\.id) == [trackA.id, trackB.id])

        try harness.repository.deletePlaylist(id: created.id)
        #expect(try harness.repository.fetchPlaylists().isEmpty)
        #expect(throws: LibraryError.playlistNotFound(created.id)) {
            _ = try harness.repository.fetchPlaylistDetail(id: created.id)
        }
        #expect(throws: LibraryError.playlistNotFound(created.id)) {
            try harness.repository.deletePlaylist(id: created.id)
        }

        let orphanedEntries = try harness.context.fetch(FetchDescriptor<PlaylistEntryEntity>())
        #expect(orphanedEntries.isEmpty)
    }

    @MainActor
    @Test func addRemoveAndMoveTracksMaintainsDeterministicSortOrderAndDeduplicates() throws {
        let harness = try makeHarness()
        let playlist = try harness.repository.createPlaylist(name: "Roadtrip")
        let trackA = makeTrack(id: "A")
        let trackB = makeTrack(id: "B")
        let trackC = makeTrack(id: "C")

        #expect(try harness.repository.addTrack(trackA, toPlaylist: playlist.id) == true)
        #expect(try harness.repository.addTrack(trackB, toPlaylist: playlist.id) == true)
        #expect(try harness.repository.addTrack(trackC, toPlaylist: playlist.id) == true)
        #expect(try harness.repository.addTrack(trackB, toPlaylist: playlist.id) == false)

        let initialDetail = try harness.repository.fetchPlaylistDetail(id: playlist.id)
        #expect(initialDetail.tracks.map(\.id) == ["A", "B", "C"])

        harness.clock.advance(by: 15)
        try harness.repository.moveTracks(
            inPlaylist: playlist.id,
            fromOffsets: IndexSet(integer: 2),
            toOffset: 0
        )
        #expect(
            try harness.repository.fetchPlaylistDetail(id: playlist.id).tracks.map(\.id)
                == ["C", "A", "B"]
        )

        harness.clock.advance(by: 15)
        try harness.repository.moveTracks(
            inPlaylist: playlist.id,
            fromOffsets: IndexSet(integer: 0),
            toOffset: 3
        )
        let detailBeforeNoOp = try harness.repository.fetchPlaylistDetail(id: playlist.id)
        #expect(detailBeforeNoOp.tracks.map(\.id) == ["A", "B", "C"])

        harness.clock.advance(by: 15)
        try harness.repository.moveTracks(
            inPlaylist: playlist.id,
            fromOffsets: IndexSet(integer: 1),
            toOffset: 1
        )
        let detailAfterNoOp = try harness.repository.fetchPlaylistDetail(id: playlist.id)
        #expect(detailAfterNoOp.tracks.map(\.id) == ["A", "B", "C"])
        #expect(detailAfterNoOp.updatedAt == detailBeforeNoOp.updatedAt)

        harness.clock.advance(by: 15)
        try harness.repository.removeTrack(trackID: "B", fromPlaylist: playlist.id)
        #expect(
            try harness.repository.fetchPlaylistDetail(id: playlist.id).tracks.map(\.id)
                == ["A", "C"]
        )

        let persistedEntries = try harness.context.fetch(
            FetchDescriptor<PlaylistEntryEntity>(
                sortBy: [SortDescriptor(\PlaylistEntryEntity.sortOrder, order: .forward)]
            )
        )
        #expect(persistedEntries.map(\.trackID) == ["A", "C"])
        #expect(persistedEntries.map(\.sortOrder) == [0, 1])

        let unknownID = UUID()
        #expect(throws: LibraryError.playlistNotFound(unknownID)) {
            _ = try harness.repository.fetchPlaylistDetail(id: unknownID)
        }
        #expect(throws: LibraryError.playlistNotFound(unknownID)) {
            _ = try harness.repository.addTrack(trackA, toPlaylist: unknownID)
        }
        #expect(throws: LibraryError.playlistNotFound(unknownID)) {
            try harness.repository.removeTrack(trackID: "A", fromPlaylist: unknownID)
        }
        #expect(throws: LibraryError.playlistNotFound(unknownID)) {
            try harness.repository.moveTracks(
                inPlaylist: unknownID,
                fromOffsets: IndexSet(integer: 0),
                toOffset: 1
            )
        }
        #expect(throws: LibraryError.playlistNotFound(unknownID)) {
            try harness.repository.renamePlaylist(id: unknownID, newName: "Valid Name")
        }
    }

    @MainActor
    @Test func recordPlayUpsertsPlayCountAndEnforces100ItemCap() throws {
        let initialDate = Date(timeIntervalSince1970: 1_733_700_000)
        let harness = try makeHarness(initialDate: initialDate)
        let firstPlayTrack = makeTrack(id: "T1", title: "Original Title")
        let replayTrack = makeTrack(id: "T1", title: "Updated Title")

        try harness.repository.recordPlay(firstPlayTrack)
        let afterFirstPlay = try harness.repository.fetchListeningHistory()
        #expect(afterFirstPlay.count == 1)
        #expect(afterFirstPlay.first?.track.id == "T1")
        #expect(afterFirstPlay.first?.playCount == 1)
        #expect(afterFirstPlay.first?.lastPlayedAt == initialDate)

        harness.clock.advance(by: 45)
        try harness.repository.recordPlay(replayTrack)
        let afterReplay = try harness.repository.fetchListeningHistory()
        #expect(afterReplay.count == 1)
        #expect(afterReplay.first?.track.id == "T1")
        #expect(afterReplay.first?.track.title == "Updated Title")
        #expect(afterReplay.first?.playCount == 2)
        #expect(afterReplay.first?.lastPlayedAt == initialDate.addingTimeInterval(45))

        try harness.repository.clearListeningHistory()
        #expect(try harness.repository.fetchListeningHistory().isEmpty)

        for index in 1...105 {
            harness.clock.advance(by: 1)
            let formattedIndex = index < 10 ? "00\(index)" : (index < 100 ? "0\(index)" : "\(index)")
            try harness.repository.recordPlay(makeTrack(id: "track-\(formattedIndex)"))
        }

        let cappedHistory = try harness.repository.fetchListeningHistory()
        #expect(cappedHistory.count == SwiftDataLibraryRepository.maxListeningHistory)
        #expect(cappedHistory.first?.track.id == "track-105")
        #expect(cappedHistory.last?.track.id == "track-006")

        let evictedIDs = Set(["track-001", "track-002", "track-003", "track-004", "track-005"])
        #expect(cappedHistory.allSatisfy { !evictedIDs.contains($0.track.id) })

        let storedCount = try harness.context.fetch(FetchDescriptor<ListeningHistoryEntity>()).count
        #expect(storedCount == SwiftDataLibraryRepository.maxListeningHistory)

        try harness.repository.clearListeningHistory()
        #expect(try harness.repository.fetchListeningHistory().isEmpty)
        #expect(try harness.context.fetch(FetchDescriptor<ListeningHistoryEntity>()).isEmpty)
    }

    @MainActor
    @Test func recordSearchNormalizesCaseDeduplicatesAndEnforces20ItemCap() throws {
        let initialDate = Date(timeIntervalSince1970: 1_733_700_000)
        let harness = try makeHarness(initialDate: initialDate)

        #expect(throws: LibraryError.invalidSearchQuery(.inputTooShort(minimum: 2))) {
            try harness.repository.recordSearch(query: "a")
        }
        #expect(throws: LibraryError.invalidSearchQuery(.emptyInput)) {
            try harness.repository.recordSearch(query: "   ")
        }

        try harness.repository.recordSearch(query: "  Daft   Punk  ")
        harness.clock.advance(by: 30)
        try harness.repository.recordSearch(query: "daft punk")

        let deduplicated = try harness.repository.fetchSearchHistory()
        #expect(deduplicated.count == 1)
        #expect(deduplicated.first?.normalizedQuery == "daft punk")
        #expect(deduplicated.first?.displayQuery == "daft punk")
        #expect(deduplicated.first?.searchedAt == initialDate.addingTimeInterval(30))

        try harness.repository.clearSearchHistory()
        #expect(try harness.repository.fetchSearchHistory().isEmpty)

        for index in 1...25 {
            harness.clock.advance(by: 1)
            let suffix = index < 10 ? "0\(index)" : "\(index)"
            try harness.repository.recordSearch(query: "Query \(suffix)")
        }

        let cappedHistory = try harness.repository.fetchSearchHistory()
        #expect(cappedHistory.count == SwiftDataLibraryRepository.maxSearchHistory)
        #expect(cappedHistory.first?.normalizedQuery == "query 25")
        #expect(cappedHistory.first?.displayQuery == "Query 25")
        #expect(cappedHistory.last?.normalizedQuery == "query 06")

        let evictedQueries = Set(["query 01", "query 02", "query 03", "query 04", "query 05"])
        #expect(cappedHistory.allSatisfy { !evictedQueries.contains($0.normalizedQuery) })

        try harness.repository.removeSearchHistoryItem(normalizedQuery: "Query 25")
        let afterRemoval = try harness.repository.fetchSearchHistory()
        #expect(afterRemoval.count == 19)
        #expect(afterRemoval.first?.normalizedQuery == "query 24")

        try harness.repository.clearSearchHistory()
        #expect(try harness.repository.fetchSearchHistory().isEmpty)
        #expect(try harness.context.fetch(FetchDescriptor<SearchHistoryEntity>()).isEmpty)
    }

    @MainActor
    @Test func moveElementsHandlesMultiSelectAndOutOfBoundsSafely() {
        var contiguousUp = ["A", "B", "C", "D", "E"]
        SwiftDataLibraryRepository.moveElements(
            &contiguousUp,
            fromOffsets: IndexSet([3, 4]),
            toOffset: 1
        )
        #expect(contiguousUp == ["A", "D", "E", "B", "C"])

        var contiguousDown = ["A", "B", "C", "D", "E"]
        SwiftDataLibraryRepository.moveElements(
            &contiguousDown,
            fromOffsets: IndexSet([0, 1]),
            toOffset: 4
        )
        #expect(contiguousDown == ["C", "D", "A", "B", "E"])

        var straddling = ["A", "B", "C", "D", "E"]
        SwiftDataLibraryRepository.moveElements(
            &straddling,
            fromOffsets: IndexSet([0, 3]),
            toOffset: 2
        )
        #expect(straddling == ["B", "A", "D", "C", "E"])

        var outOfBounds = ["A", "B", "C"]
        SwiftDataLibraryRepository.moveElements(
            &outOfBounds,
            fromOffsets: IndexSet(integer: 99),
            toOffset: 0
        )
        #expect(outOfBounds == ["A", "B", "C"])

        var clampedHigh = ["A", "B", "C"]
        SwiftDataLibraryRepository.moveElements(
            &clampedHigh,
            fromOffsets: IndexSet(integer: 0),
            toOffset: 99
        )
        #expect(clampedHigh == ["B", "C", "A"])

        var clampedLow = ["A", "B", "C"]
        SwiftDataLibraryRepository.moveElements(
            &clampedLow,
            fromOffsets: IndexSet(integer: 2),
            toOffset: -5
        )
        #expect(clampedLow == ["C", "A", "B"])
    }
}
