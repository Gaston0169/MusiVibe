import Foundation
import SwiftData
import Testing
@testable import MusiVibe

@Suite("ModelContainerFactoryTests")
struct ModelContainerFactoryTests {
    @MainActor
    @Test func inMemoryContainerRegistersAllSixSchemaEntities() throws {
        let schema = ModelContainerFactory.schema
        #expect(schema.entities.count == 6)
        let entityNames = Set(schema.entities.map(\.name))
        #expect(
            entityNames == [
                "FavoriteTrackEntity",
                "LocalPlaylistEntity",
                "PlaylistEntryEntity",
                "ListeningHistoryEntity",
                "SearchHistoryEntity",
                "ImportedTrackEntity"
            ]
        )

        let container = try ModelContainerFactory.makeInMemory()
        #expect(container.schema.entities.count == 6)

        let context = container.mainContext
        #expect(try context.fetch(FetchDescriptor<FavoriteTrackEntity>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<LocalPlaylistEntity>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<PlaylistEntryEntity>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<ListeningHistoryEntity>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<SearchHistoryEntity>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<ImportedTrackEntity>()).isEmpty)
    }

    @Test func trackCodecRoundTripsYouTubeAndDirectAudioAndDropsDisallowedArtwork() throws {
        let now = Date(timeIntervalSince1970: 1_733_700_000)
        let later = now.addingTimeInterval(120)
        let validArtworkURL = try #require(
            URL(string: "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg")
        )
        let youTubeTrack = Track(
            id: "dQw4w9WgXcQ",
            title: "Never Gonna Give You Up",
            artistName: "Rick Astley",
            artistChannelID: "UCuAXFkgsw1L7xaCfnd5JJOw",
            artworkURL: validArtworkURL,
            durationSeconds: 213,
            isEmbeddable: true,
            source: .youTube(videoID: "dQw4w9WgXcQ")
        )

        let favoriteEntity = FavoriteTrackEntity(from: youTubeTrack, addedAt: now)
        #expect(favoriteEntity.toTrack() == youTubeTrack)

        let updatedYouTubeTrack = Track(
            id: "dQw4w9WgXcQ",
            title: "Never Gonna Give You Up (Remastered)",
            artistName: "Rick Astley",
            artistChannelID: "UCuAXFkgsw1L7xaCfnd5JJOw",
            artworkURL: validArtworkURL,
            durationSeconds: 214,
            isEmbeddable: true,
            source: .youTube(videoID: "dQw4w9WgXcQ")
        )
        favoriteEntity.update(from: updatedYouTubeTrack, addedAt: later)
        #expect(favoriteEntity.addedAt == later)
        #expect(favoriteEntity.toTrack() == updatedYouTubeTrack)

        let playlistEntry = PlaylistEntryEntity(from: youTubeTrack, sortOrder: 0, addedAt: now)
        #expect(playlistEntry.toTrack() == youTubeTrack)

        let historyEntity = ListeningHistoryEntity(from: youTubeTrack, lastPlayedAt: now)
        let initialHistory = try #require(historyEntity.toHistoryItem())
        #expect(initialHistory.id == youTubeTrack.id)
        #expect(initialHistory.track == youTubeTrack)
        #expect(initialHistory.lastPlayedAt == now)
        #expect(initialHistory.playCount == 1)

        historyEntity.update(from: updatedYouTubeTrack, lastPlayedAt: later)
        let updatedHistory = try #require(historyEntity.toHistoryItem())
        #expect(updatedHistory.track == updatedYouTubeTrack)
        #expect(updatedHistory.lastPlayedAt == later)
        #expect(updatedHistory.playCount == 2)

        let searchEntity = SearchHistoryEntity(
            normalizedQuery: "daft punk",
            displayQuery: "Daft Punk",
            searchedAt: now
        )
        let searchSnapshot = searchEntity.toHistoryItem()
        #expect(searchSnapshot.id == "daft punk")
        #expect(searchSnapshot.displayQuery == "Daft Punk")
        #expect(searchSnapshot.searchedAt == now)

        let directAudioURL = try #require(URL(string: "file:///tmp/sample.m4a"))
        let directTrack = Track(
            id: "local-sample-1",
            title: "Offline Sample",
            artistName: "MusiVibe",
            isEmbeddable: false,
            source: .directAudio(url: directAudioURL)
        )
        let directEntity = FavoriteTrackEntity(from: directTrack, addedAt: now)
        #expect(directEntity.sourceKind == StoredTrackCodec.directAudioSourceKind)
        #expect(directEntity.sourcePayload == "file:///tmp/sample.m4a")
        #expect(directEntity.toTrack() == directTrack)

        let tamperedArtworkEntity = FavoriteTrackEntity(from: youTubeTrack, addedAt: now)
        tamperedArtworkEntity.artworkURLString = "http://evil.example.com/a.jpg"
        let reconstructedWithNilArtwork = try #require(tamperedArtworkEntity.toTrack())
        #expect(reconstructedWithNilArtwork.id == youTubeTrack.id)
        #expect(reconstructedWithNilArtwork.artworkURL == nil)

        let untrustedArtworkURL = try #require(URL(string: "https://evil.example.com/cover.jpg"))
        #expect(StoredTrackCodec.validatedArtworkURLString(from: untrustedArtworkURL) == nil)
        #expect(
            StoredTrackCodec.validatedArtworkURLString(from: validArtworkURL)
                == validArtworkURL.absoluteString
        )

        let unknownSourceEntity = FavoriteTrackEntity(from: youTubeTrack, addedAt: now)
        unknownSourceEntity.sourceKind = "unknown"
        #expect(unknownSourceEntity.toTrack() == nil)

        let disallowedDirectAudio = FavoriteTrackEntity(from: directTrack, addedAt: now)
        disallowedDirectAudio.sourcePayload = "http://evil.example.com/audio.mp3"
        #expect(disallowedDirectAudio.toTrack() == nil)

        let emptyTitleEntity = FavoriteTrackEntity(from: youTubeTrack, addedAt: now)
        emptyTitleEntity.title = "   "
        #expect(emptyTitleEntity.toTrack() == nil)
    }

    @MainActor
    @Test func playlistEntityComputesOrderedDetailAndCoverArtworkSummary() throws {
        let now = Date(timeIntervalSince1970: 1_733_700_000)
        let artworkA = try #require(URL(string: "https://i.ytimg.com/vi/trackA000001/hqdefault.jpg"))
        let artworkB = try #require(URL(string: "https://i.ytimg.com/vi/trackB000002/hqdefault.jpg"))

        let track0 = Track(
            id: "track-0",
            title: "First Track",
            artistName: "Artist A",
            artworkURL: artworkA,
            durationSeconds: 180,
            source: .youTube(videoID: "trackA000001")
        )
        let track1 = Track(
            id: "track-1",
            title: "Second Track",
            artistName: "Artist B",
            artworkURL: artworkB,
            durationSeconds: 205,
            source: .youTube(videoID: "trackB000002")
        )
        let track2 = Track(
            id: "track-2",
            title: "Third Track",
            artistName: "Artist C",
            artworkURL: nil,
            durationSeconds: 150,
            source: .youTube(videoID: "trackC000003")
        )

        let container = try ModelContainerFactory.makeInMemory()
        let context = container.mainContext

        let playlist = LocalPlaylistEntity(
            name: "Night Drive",
            createdAt: now,
            updatedAt: now.addingTimeInterval(60)
        )
        let entry2 = PlaylistEntryEntity(from: track2, sortOrder: 2, addedAt: now)
        let entry0 = PlaylistEntryEntity(from: track0, sortOrder: 0, addedAt: now)
        let entry1 = PlaylistEntryEntity(from: track1, sortOrder: 1, addedAt: now)

        context.insert(playlist)
        context.insert(entry2)
        context.insert(entry0)
        context.insert(entry1)
        playlist.entries.append(contentsOf: [entry2, entry0, entry1])
        try context.save()

        let detail = playlist.toDetail()
        #expect(detail.id == playlist.id)
        #expect(detail.name == "Night Drive")
        #expect(detail.tracks == [track0, track1, track2])

        let summary = playlist.toSummary()
        #expect(summary.id == playlist.id)
        #expect(summary.name == "Night Drive")
        #expect(summary.trackCount == 3)
        #expect(summary.coverArtworkURL == artworkA)
        #expect(summary.createdAt == now)
        #expect(summary.updatedAt == now.addingTimeInterval(60))

        entry0.artworkURLString = "http://evil.example.com/disallowed.jpg"
        #expect(playlist.toDetail().tracks.first?.artworkURL == nil)
        #expect(playlist.toSummary().coverArtworkURL == artworkB)
    }

    @MainActor
    @Test func persistentContainerPersistsEntityAcrossContainerReopen() throws {
        let fileManager = FileManager.default
        let tempDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("MusiVibe-ModelContainerTests-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fileManager.removeItem(at: tempDirectory)
        }

        let now = Date(timeIntervalSince1970: 1_733_700_000)
        let artworkURL = try #require(URL(string: "https://i.ytimg.com/vi/persist1234/hqdefault.jpg"))
        let expectedTrack = Track(
            id: "persist1234",
            title: "Persisted Track",
            artistName: "MusiVibe Artist",
            artistChannelID: "UCpersist1234",
            artworkURL: artworkURL,
            durationSeconds: 245,
            isEmbeddable: true,
            source: .youTube(videoID: "persist1234")
        )

        do {
            let container1 = try ModelContainerFactory.makePersistent(directoryURL: tempDirectory)
            let context1 = container1.mainContext
            context1.insert(FavoriteTrackEntity(from: expectedTrack, addedAt: now))
            try context1.save()
        }

        let expectedStoreURL = tempDirectory.appendingPathComponent(
            ModelContainerFactory.storeFileName,
            isDirectory: false
        )
        #expect(fileManager.fileExists(atPath: expectedStoreURL.path(percentEncoded: false)))

        let container2 = try ModelContainerFactory.makePersistent(directoryURL: tempDirectory)
        let fetched = try container2.mainContext.fetch(FetchDescriptor<FavoriteTrackEntity>())
        #expect(fetched.count == 1)
        #expect(fetched.first?.toTrack() == expectedTrack)
        #expect(fetched.first?.addedAt == now)
    }
}
