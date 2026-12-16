import Foundation
import SwiftData
import Testing
@testable import MusiVibe

@Suite("LocalAudioStoreTests")
struct LocalAudioStoreTests {
    @Test func importAudioFilesCopiesWAVExtractsMetadataAndDeletesCleanly() async throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusiVibe-LocalAudioTests-\(UUID().uuidString)", isDirectory: true)
        let sourceDir = rootDir.appendingPathComponent("Source", isDirectory: true)
        let storeDir = rootDir.appendingPathComponent("ImportedAudio", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: rootDir)
        }

        let wavURL = sourceDir.appendingPathComponent("Midnight Riff.wav", isDirectory: false)
        try makeSilentWAVData(durationSeconds: 1.0).write(to: wavURL)

        let textURL = sourceDir.appendingPathComponent("notes.txt", isDirectory: false)
        try Data("not audio".utf8).write(to: textURL)

        let missingURL = sourceDir.appendingPathComponent("missing.mp3", isDirectory: false)
        let remoteURL = try #require(URL(string: "https://example.com/audio.mp3"))

        let store = LocalAudioStore(
            directoryURL: storeDir,
            defaultArtistName: "Local Audio"
        )

        let drafts = await store.importAudioFiles(from: [wavURL, textURL, missingURL, remoteURL])
        #expect(drafts.count == 1)

        let draft = try #require(drafts.first)
        #expect(draft.trackID.hasPrefix("local:"))
        #expect(draft.title == "Midnight Riff")
        #expect(draft.artistName == "Local Audio")
        #expect(draft.relativeFileName.hasSuffix(".wav"))
        #expect(!draft.relativeFileName.contains("/"))
        #expect(!draft.relativeFileName.contains("\\"))
        #expect(!draft.relativeFileName.contains(".."))

        if let duration = draft.durationSeconds {
            #expect(duration > 0.5 && duration < 1.5)
        } else {
            Issue.record("Expected AVURLAsset to extract positive duration from valid WAV file.")
        }

        let resolvedURL = try #require(store.fileURL(forRelativeFileName: draft.relativeFileName))
        #expect(FileManager.default.fileExists(atPath: resolvedURL.path(percentEncoded: false)))
        #expect(resolvedURL.lastPathComponent == draft.relativeFileName)

        // Strict path traversal & invalid filename rejection
        #expect(store.fileURL(forRelativeFileName: "") == nil)
        #expect(store.fileURL(forRelativeFileName: ".") == nil)
        #expect(store.fileURL(forRelativeFileName: "..") == nil)
        #expect(store.fileURL(forRelativeFileName: "../etc/passwd") == nil)
        #expect(store.fileURL(forRelativeFileName: "nested/track.mp3") == nil)
        #expect(store.fileURL(forRelativeFileName: "nested\\track.mp3") == nil)
        #expect(store.fileURL(forRelativeFileName: "bad..name.mp3") == nil)
        #expect(store.fileURL(forRelativeFileName: "bad\nname.mp3") == nil)

        // Delete file and verify idempotency
        store.deleteAudioFile(relativeFileName: draft.relativeFileName)
        #expect(!FileManager.default.fileExists(atPath: resolvedURL.path(percentEncoded: false)))
        store.deleteAudioFile(relativeFileName: draft.relativeFileName)
        store.deleteAudioFile(relativeFileName: "../etc/passwd")
    }

    @MainActor
    @Test func swiftDataRepositoryRoundTripsAndDeletesImportedTracksWithDiskCleanup() async throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusiVibe-RepoImportTests-\(UUID().uuidString)", isDirectory: true)
        let sourceDir = rootDir.appendingPathComponent("Source", isDirectory: true)
        let storeDir = rootDir.appendingPathComponent("ImportedAudio", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: rootDir)
        }

        let wavA = sourceDir.appendingPathComponent("First Track.wav", isDirectory: false)
        let wavB = sourceDir.appendingPathComponent("Second Track.wav", isDirectory: false)
        try makeSilentWAVData(durationSeconds: 0.5).write(to: wavA)
        try makeSilentWAVData(durationSeconds: 1.0).write(to: wavB)

        let store = LocalAudioStore(directoryURL: storeDir, defaultArtistName: "Local Audio")
        let container = try ModelContainerFactory.makeInMemory()
        let clock = TestClock(initialDate: Date(timeIntervalSince1970: 1_733_900_000))
        let repository = SwiftDataLibraryRepository(
            modelContext: container.mainContext,
            timeProvider: clock,
            localAudioStore: store
        )

        let draftsA = await store.importAudioFiles(from: [wavA])
        let draftA = try #require(draftsA.first)
        try repository.saveImportedTracks([draftA, draftA])

        clock.advance(by: 30)
        let draftsB = await store.importAudioFiles(from: [wavB])
        let draftB = try #require(draftsB.first)
        try repository.saveImportedTracks([draftB])

        let fetched = try repository.fetchImportedTracks()
        #expect(fetched.count == 2)
        #expect(fetched.map(\.id) == [draftB.trackID, draftA.trackID])
        #expect(fetched.first?.title == "Second Track")
        #expect(fetched.last?.title == "First Track")

        let expectedURLB = try #require(store.fileURL(forRelativeFileName: draftB.relativeFileName))
        #expect(fetched.first?.source == .directAudio(url: expectedURLB))
        #expect(FileManager.default.fileExists(atPath: expectedURLB.path(percentEncoded: false)))

        let deletedFileName = try repository.deleteImportedTrack(trackID: draftB.trackID)
        #expect(deletedFileName == draftB.relativeFileName)
        #expect(!FileManager.default.fileExists(atPath: expectedURLB.path(percentEncoded: false)))
        #expect(try repository.fetchImportedTracks().map(\.id) == [draftA.trackID])
        #expect(try repository.deleteImportedTrack(trackID: "local:non-existent") == nil)
    }

    @MainActor
    @Test func libraryViewModelImportsFiltersDeletesAndBuildsLocalAudioListView() async throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusiVibe-VMImportTests-\(UUID().uuidString)", isDirectory: true)
        let sourceDir = rootDir.appendingPathComponent("Source", isDirectory: true)
        let storeDir = rootDir.appendingPathComponent("ImportedAudio", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: rootDir)
        }

        let wavURL = sourceDir.appendingPathComponent("Énergie Acoustique.wav", isDirectory: false)
        try makeSilentWAVData(durationSeconds: 1.0).write(to: wavURL)
        let invalidURL = sourceDir.appendingPathComponent("ignored.pdf", isDirectory: false)
        try Data("pdf".utf8).write(to: invalidURL)

        let store = LocalAudioStore(directoryURL: storeDir, defaultArtistName: "Fichier local")
        let container = try ModelContainerFactory.makeInMemory()
        let repository = SwiftDataLibraryRepository(
            modelContext: container.mainContext,
            localAudioStore: store
        )
        let viewModel = LibraryViewModel(repository: repository, localAudioStore: store)

        // Importing only unsupported files surfaces localized error key
        await viewModel.importAudioFiles(from: [invalidURL])
        #expect(viewModel.importedTracks.isEmpty)
        #expect(viewModel.isImportingAudio == false)
        #expect(viewModel.errorMessageKey == "library.local_audio.import_error")

        // Importing valid WAV succeeds and clears error
        await viewModel.importAudioFiles(from: [wavURL])
        #expect(viewModel.isImportingAudio == false)
        #expect(viewModel.errorMessageKey == nil)
        #expect(viewModel.importedTracks.count == 1)

        let importedTrack = try #require(viewModel.importedTracks.first)
        #expect(importedTrack.title == "Énergie Acoustique")
        #expect(importedTrack.artistName == "Fichier local")
        guard case .directAudio(let storedFileURL) = importedTrack.source else {
            Issue.record("Expected imported track source to be .directAudio")
            return
        }
        #expect(FileManager.default.fileExists(atPath: storedFileURL.path(percentEncoded: false)))

        // Case & diacritic insensitive filtering
        viewModel.filterText = "ener"
        #expect(viewModel.filteredImportedTracks.map(\.id) == [importedTrack.id])

        viewModel.filterText = "non-matching-filter"
        #expect(viewModel.filteredImportedTracks.isEmpty)

        viewModel.filterText = ""

        // Verify LocalAudioListView & LibraryView instantiate cleanly
        let appContainer = AppContainer(
            authorizer: StubLocalAudioAuthorizer(),
            modelContainer: container,
            libraryRepository: repository
        )
        _ = LocalAudioListView(
            viewModel: viewModel,
            playerCoordinator: appContainer.playerCoordinator
        )
        _ = LibraryView(
            viewModel: viewModel,
            playerCoordinator: appContainer.playerCoordinator
        )

        // Deleting removes both entity and disk file
        viewModel.deleteImportedTrack(trackID: importedTrack.id)
        #expect(viewModel.importedTracks.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: storedFileURL.path(percentEncoded: false)))
        #expect(viewModel.errorMessageKey == nil)
    }

    // MARK: - Test WAV Generator

    @Test func storedTrackCodecReconcilesStaleContainerUUIDLocalAudioURL() async throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusiVibeReconcile-\(UUID().uuidString)", isDirectory: true)
        let storeDir = rootDir.appendingPathComponent(LocalAudioStore.directoryName, isDirectory: true)
        let sourceDir = rootDir.appendingPathComponent("Source", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let sourceWAV = sourceDir.appendingPathComponent("Sample.wav")
        try makeSilentWAVData(durationSeconds: 0.25).write(to: sourceWAV)

        let store = LocalAudioStore(directoryURL: storeDir, defaultArtistName: "Local Audio")
        let drafts = await store.importAudioFiles(from: [sourceWAV])
        let draft = try #require(drafts.first)
        let expectedURL = try #require(store.fileURL(forRelativeFileName: draft.relativeFileName))

        let staleURL = try #require(
            URL(string: "file:///var/mobile/Containers/Data/Application/OLD-UUID/Library/Application%20Support/MusiVibe/\(LocalAudioStore.directoryName)/\(draft.relativeFileName)")
        )
        let reconciled = StoredTrackCodec.reconciledLocalAudioURL(staleURL, localAudioStore: store)
        #expect(reconciled == expectedURL)
    }

    @MainActor
    @Test func directHTTPSAudioStreamPersistsInLibraryFavoritesPlaylistsAndRejectsUnsafeURLs() throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusiVibe-DirectStreamTests-\(UUID().uuidString)", isDirectory: true)
        let storeDir = rootDir.appendingPathComponent(LocalAudioStore.directoryName, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let store = LocalAudioStore(directoryURL: storeDir, defaultArtistName: "Local Audio")
        let container = try ModelContainerFactory.makeInMemory()
        let repository = SwiftDataLibraryRepository(
            modelContext: container.mainContext,
            localAudioStore: store
        )
        let viewModel = LibraryViewModel(repository: repository, localAudioStore: store)

        // Reject insecure HTTP, private SSRF host, and local file URL in stream form
        #expect(
            viewModel.addDirectAudioStream(
                title: "Bad HTTP",
                artistName: "Radio",
                urlString: "http://radio.example.com/live.mp3"
            ) == nil
        )
        #expect(viewModel.errorMessageKey == "library.direct_stream.error.invalid_url")

        #expect(
            viewModel.addDirectAudioStream(
                title: "Bad SSRF",
                artistName: "Radio",
                urlString: "https://127.0.0.1/internal.mp3"
            ) == nil
        )
        #expect(viewModel.errorMessageKey == "library.direct_stream.error.invalid_url")

        #expect(
            viewModel.addDirectAudioStream(
                title: "Bad File",
                artistName: "Radio",
                urlString: "file:///etc/passwd"
            ) == nil
        )
        #expect(viewModel.errorMessageKey == "library.direct_stream.error.invalid_url")

        // Valid public HTTPS audio stream persists cleanly across Imported, Favorites, and Playlists
        let added = try #require(
            viewModel.addDirectAudioStream(
                title: "Lo-Fi Radio",
                artistName: "MusiVibe FM",
                urlString: "https://stream.example.org/lofi/live.m4a"
            )
        )
        #expect(viewModel.errorMessageKey == nil)
        #expect(added.id.hasPrefix("stream:"))
        #expect(added.title == "Lo-Fi Radio")
        #expect(added.artistName == "MusiVibe FM")
        #expect(viewModel.importedTracks.map(\.id) == [added.id])

        guard case .directAudio(let streamURL) = added.source else {
            Issue.record("Expected directAudio source for saved HTTPS stream")
            return
        }
        #expect(streamURL.absoluteString == "https://stream.example.org/lofi/live.m4a")

        #expect(viewModel.toggleFavorite(added) == true)
        #expect(try repository.fetchFavorites().map(\.id) == [added.id])

        let playlist = try #require(viewModel.createPlaylist(name: "Background Mix"))
        #expect(viewModel.addTrack(added, toPlaylist: playlist.id) == true)
        #expect(try repository.fetchPlaylistDetail(id: playlist.id).tracks.map(\.id) == [added.id])

        _ = AddDirectAudioStreamSheet(viewModel: viewModel)

        viewModel.deleteImportedTrack(trackID: added.id)
        #expect(viewModel.importedTracks.isEmpty)
        #expect(viewModel.errorMessageKey == nil)
    }

    @Test func storedTrackCodecReconcilesStaleContainerUUIDLocalArtworkURL() throws {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusiVibeArtworkReconcile-\(UUID().uuidString)", isDirectory: true)
        let audioDir = rootDir.appendingPathComponent(LocalAudioStore.directoryName, isDirectory: true)
        let artworkDir = rootDir.appendingPathComponent(LocalAudioStore.artworkDirectoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: artworkDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }

        let artworkFile = artworkDir.appendingPathComponent("cover-123.jpg", isDirectory: false)
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: artworkFile)

        let store = LocalAudioStore(directoryURL: audioDir, defaultArtistName: "Local Audio")
        let expectedURL = try #require(store.artworkFileURL(forRelativeFileName: "cover-123.jpg"))

        let staleURL = try #require(
            URL(string: "file:///var/mobile/Containers/Data/Application/OLD-UUID/Library/Application%20Support/MusiVibe/\(LocalAudioStore.artworkDirectoryName)/cover-123.jpg")
        )
        let reconciled = StoredTrackCodec.reconciledLocalArtworkURL(staleURL, localAudioStore: store)
        #expect(reconciled == expectedURL)
    }

    private func makeSilentWAVData(
        durationSeconds: Double,
        sampleRate: UInt32 = 8_000
    ) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let bytesPerSample = UInt32(bitsPerSample / 8)
        let frameCount = UInt32(max(1, Int((Double(sampleRate) * durationSeconds).rounded())))
        let dataSize = frameCount * UInt32(numChannels) * bytesPerSample
        let byteRate = sampleRate * UInt32(numChannels) * bytesPerSample
        let blockAlign = numChannels * (bitsPerSample / 8)
        let chunkSize = UInt32(36) + dataSize

        var data = Data()
        data.reserveCapacity(Int(44 + dataSize))

        data.append(contentsOf: "RIFF".utf8)
        appendLittleEndian(chunkSize, to: &data)
        data.append(contentsOf: "WAVE".utf8)

        data.append(contentsOf: "fmt ".utf8)
        appendLittleEndian(UInt32(16), to: &data)
        appendLittleEndian(UInt16(1), to: &data)
        appendLittleEndian(numChannels, to: &data)
        appendLittleEndian(sampleRate, to: &data)
        appendLittleEndian(byteRate, to: &data)
        appendLittleEndian(blockAlign, to: &data)
        appendLittleEndian(bitsPerSample, to: &data)

        data.append(contentsOf: "data".utf8)
        appendLittleEndian(dataSize, to: &data)
        data.append(Data(count: Int(dataSize)))
        return data
    }

    private func appendLittleEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { buffer in
            data.append(contentsOf: buffer)
        }
    }
}

private struct StubLocalAudioAuthorizer: APIRequestAuthorizer {
    var isConfigured: Bool { true }

    func authorize(_ request: inout URLRequest) throws(SecurityError) {
        // No-op for local audio view construction tests.
    }
}
