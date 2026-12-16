import Foundation
import SwiftData

/// Main-actor repository contract for MusiVibe's local SwiftData library, playlists, and histories.
@MainActor
protocol LibraryRepositoryProtocol {
    // Favorites
    func fetchFavorites() throws(LibraryError) -> [Track]
    func isFavorite(trackID: String) throws(LibraryError) -> Bool
    @discardableResult
    func toggleFavorite(_ track: Track) throws(LibraryError) -> Bool

    // Local Playlists
    func fetchPlaylists() throws(LibraryError) -> [LocalPlaylistSummary]
    func fetchPlaylistDetail(id: UUID) throws(LibraryError) -> LocalPlaylistDetail
    @discardableResult
    func createPlaylist(name: String) throws(LibraryError) -> LocalPlaylistSummary
    func renamePlaylist(id: UUID, newName: String) throws(LibraryError)
    func deletePlaylist(id: UUID) throws(LibraryError)
    @discardableResult
    func addTrack(_ track: Track, toPlaylist playlistID: UUID) throws(LibraryError) -> Bool
    func removeTrack(trackID: String, fromPlaylist playlistID: UUID) throws(LibraryError)
    func moveTracks(inPlaylist playlistID: UUID, fromOffsets: IndexSet, toOffset: Int) throws(LibraryError)

    // Listening History (capped at 100)
    func fetchListeningHistory() throws(LibraryError) -> [ListeningHistoryItem]
    func recordPlay(_ track: Track) throws(LibraryError)
    func clearListeningHistory() throws(LibraryError)

    // Search History (capped at 20)
    func fetchSearchHistory() throws(LibraryError) -> [SearchHistoryItem]
    func recordSearch(query: String) throws(LibraryError)
    func removeSearchHistoryItem(normalizedQuery: String) throws(LibraryError)
    func clearSearchHistory() throws(LibraryError)

    // Imported Local Audio & Direct HTTPS Audio Streams
    func fetchImportedTracks() throws(LibraryError) -> [Track]
    func saveImportedTracks(_ drafts: [ImportedLocalAudioDraft]) throws(LibraryError)
    @discardableResult
    func addDirectAudioStream(title: String, artistName: String, urlString: String) throws(LibraryError) -> Track
    @discardableResult
    func deleteImportedTrack(trackID: String) throws(LibraryError) -> String?
}

/// SwiftData-backed implementation of `LibraryRepositoryProtocol` keeping all `@Model` entities internal to `Core/Storage`.
@MainActor
final class SwiftDataLibraryRepository: LibraryRepositoryProtocol {
    static let maxListeningHistory = 100
    static let maxSearchHistory = 20

    private let modelContext: ModelContext
    private let timeProvider: any TimeProviding
    private let localAudioStore: any LocalAudioStoring

    init(
        modelContext: ModelContext,
        timeProvider: any TimeProviding = SystemTimeProvider(),
        localAudioStore: any LocalAudioStoring = LocalAudioStore()
    ) {
        self.modelContext = modelContext
        self.timeProvider = timeProvider
        self.localAudioStore = localAudioStore
    }

    // MARK: - Favorites

    func fetchFavorites() throws(LibraryError) -> [Track] {
        let descriptor = FetchDescriptor<FavoriteTrackEntity>(
            sortBy: [
                SortDescriptor(\FavoriteTrackEntity.addedAt, order: .reverse),
                SortDescriptor(\FavoriteTrackEntity.trackID, order: .forward)
            ]
        )
        return try fetch(descriptor).compactMap { $0.toTrack() }
    }

    func isFavorite(trackID: String) throws(LibraryError) -> Bool {
        try fetchFavoriteEntity(trackID: trackID) != nil
    }

    @discardableResult
    func toggleFavorite(_ track: Track) throws(LibraryError) -> Bool {
        if let existing = try fetchFavoriteEntity(trackID: track.id) {
            modelContext.delete(existing)
            try saveContext()
            return false
        }

        let entity = FavoriteTrackEntity(from: track, addedAt: timeProvider.now())
        modelContext.insert(entity)
        try saveContext()
        return true
    }

    // MARK: - Local Playlists

    func fetchPlaylists() throws(LibraryError) -> [LocalPlaylistSummary] {
        let descriptor = FetchDescriptor<LocalPlaylistEntity>(
            sortBy: [
                SortDescriptor(\LocalPlaylistEntity.updatedAt, order: .reverse),
                SortDescriptor(\LocalPlaylistEntity.createdAt, order: .reverse),
                SortDescriptor(\LocalPlaylistEntity.name, order: .forward)
            ]
        )
        return try fetch(descriptor).map { $0.toSummary() }
    }

    func fetchPlaylistDetail(id: UUID) throws(LibraryError) -> LocalPlaylistDetail {
        try fetchPlaylistEntity(id: id).toDetail()
    }

    @discardableResult
    func createPlaylist(name: String) throws(LibraryError) -> LocalPlaylistSummary {
        let sanitizedName = try sanitizePlaylistName(name)
        let now = timeProvider.now()
        let playlist = LocalPlaylistEntity(name: sanitizedName, createdAt: now, updatedAt: now)
        modelContext.insert(playlist)
        try saveContext()
        return playlist.toSummary()
    }

    func renamePlaylist(id: UUID, newName: String) throws(LibraryError) {
        let sanitizedName = try sanitizePlaylistName(newName)
        let playlist = try fetchPlaylistEntity(id: id)
        playlist.name = sanitizedName
        playlist.updatedAt = timeProvider.now()
        try saveContext()
    }

    func deletePlaylist(id: UUID) throws(LibraryError) {
        let playlist = try fetchPlaylistEntity(id: id)
        modelContext.delete(playlist)
        modelContext.processPendingChanges()
        try saveContext()
    }

    @discardableResult
    func addTrack(_ track: Track, toPlaylist playlistID: UUID) throws(LibraryError) -> Bool {
        let playlist = try fetchPlaylistEntity(id: playlistID)
        if playlist.entries.contains(where: { $0.trackID == track.id }) {
            return false
        }

        let now = timeProvider.now()
        let nextOrder = (playlist.orderedEntries.last?.sortOrder ?? -1) + 1
        let entry = PlaylistEntryEntity(
            from: track,
            sortOrder: nextOrder,
            addedAt: now
        )
        modelContext.insert(entry)
        playlist.entries.append(entry)
        playlist.updatedAt = now
        try saveContext()
        return true
    }

    func removeTrack(trackID: String, fromPlaylist playlistID: UUID) throws(LibraryError) {
        let playlist = try fetchPlaylistEntity(id: playlistID)
        let ordered = playlist.orderedEntries
        let matchingEntries = ordered.filter { $0.trackID == trackID }
        guard !matchingEntries.isEmpty else {
            return
        }

        let removedIDs = Set(matchingEntries.map(\.id))
        let remaining = ordered.filter { !removedIDs.contains($0.id) }
        playlist.entries.removeAll { removedIDs.contains($0.id) }

        for entry in matchingEntries {
            entry.playlist = nil
            modelContext.delete(entry)
        }

        for (index, entry) in remaining.enumerated() {
            entry.sortOrder = index
        }

        playlist.updatedAt = timeProvider.now()
        try saveContext()
    }

    func moveTracks(
        inPlaylist playlistID: UUID,
        fromOffsets: IndexSet,
        toOffset: Int
    ) throws(LibraryError) {
        let playlist = try fetchPlaylistEntity(id: playlistID)
        var ordered = playlist.orderedEntries
        let originalIDs = ordered.map(\.id)
        Self.moveElements(&ordered, fromOffsets: fromOffsets, toOffset: toOffset)
        if ordered.map(\.id) == originalIDs {
            return
        }
        for (index, entry) in ordered.enumerated() {
            entry.sortOrder = index
        }
        playlist.updatedAt = timeProvider.now()
        try saveContext()
    }

    // MARK: - Listening History

    func fetchListeningHistory() throws(LibraryError) -> [ListeningHistoryItem] {
        let descriptor = FetchDescriptor<ListeningHistoryEntity>(
            sortBy: [
                SortDescriptor(\ListeningHistoryEntity.lastPlayedAt, order: .reverse),
                SortDescriptor(\ListeningHistoryEntity.trackID, order: .forward)
            ]
        )
        return try fetch(descriptor).compactMap { $0.toHistoryItem() }
    }

    func recordPlay(_ track: Track) throws(LibraryError) {
        let now = timeProvider.now()
        let targetID = track.id
        var lookupDescriptor = FetchDescriptor<ListeningHistoryEntity>(
            predicate: #Predicate<ListeningHistoryEntity> { $0.trackID == targetID }
        )
        lookupDescriptor.fetchLimit = 1

        if let existing = try fetch(lookupDescriptor).first {
            existing.update(from: track, lastPlayedAt: now)
        } else {
            let entity = ListeningHistoryEntity(from: track, lastPlayedAt: now, playCount: 1)
            modelContext.insert(entity)
        }

        modelContext.processPendingChanges()

        let allDescriptor = FetchDescriptor<ListeningHistoryEntity>(
            sortBy: [
                SortDescriptor(\ListeningHistoryEntity.lastPlayedAt, order: .reverse),
                SortDescriptor(\ListeningHistoryEntity.trackID, order: .forward)
            ]
        )
        let allEntries = try fetch(allDescriptor)
        if allEntries.count > Self.maxListeningHistory {
            for overflow in allEntries.dropFirst(Self.maxListeningHistory) {
                modelContext.delete(overflow)
            }
        }

        try saveContext()
    }

    func clearListeningHistory() throws(LibraryError) {
        let entries = try fetch(FetchDescriptor<ListeningHistoryEntity>())
        guard !entries.isEmpty else {
            return
        }
        for entry in entries {
            modelContext.delete(entry)
        }
        try saveContext()
    }

    // MARK: - Search History

    func fetchSearchHistory() throws(LibraryError) -> [SearchHistoryItem] {
        let descriptor = FetchDescriptor<SearchHistoryEntity>(
            sortBy: [
                SortDescriptor(\SearchHistoryEntity.searchedAt, order: .reverse),
                SortDescriptor(\SearchHistoryEntity.normalizedQuery, order: .forward)
            ]
        )
        return try fetch(descriptor).map { $0.toHistoryItem() }
    }

    func recordSearch(query: String) throws(LibraryError) {
        let sanitizedQuery: String
        do {
            sanitizedQuery = try InputSanitizer.sanitizeSearchQuery(query)
        } catch {
            throw .invalidSearchQuery(error)
        }

        let normalized = sanitizedQuery.lowercased()
        let now = timeProvider.now()
        var lookupDescriptor = FetchDescriptor<SearchHistoryEntity>(
            predicate: #Predicate<SearchHistoryEntity> { $0.normalizedQuery == normalized }
        )
        lookupDescriptor.fetchLimit = 1

        if let existing = try fetch(lookupDescriptor).first {
            existing.displayQuery = sanitizedQuery
            existing.searchedAt = now
        } else {
            let entity = SearchHistoryEntity(
                normalizedQuery: normalized,
                displayQuery: sanitizedQuery,
                searchedAt: now
            )
            modelContext.insert(entity)
        }

        modelContext.processPendingChanges()

        let allDescriptor = FetchDescriptor<SearchHistoryEntity>(
            sortBy: [
                SortDescriptor(\SearchHistoryEntity.searchedAt, order: .reverse),
                SortDescriptor(\SearchHistoryEntity.normalizedQuery, order: .forward)
            ]
        )
        let allEntries = try fetch(allDescriptor)
        if allEntries.count > Self.maxSearchHistory {
            for overflow in allEntries.dropFirst(Self.maxSearchHistory) {
                modelContext.delete(overflow)
            }
        }

        try saveContext()
    }

    func removeSearchHistoryItem(normalizedQuery: String) throws(LibraryError) {
        let targetQuery = normalizedQuery.lowercased()
        var descriptor = FetchDescriptor<SearchHistoryEntity>(
            predicate: #Predicate<SearchHistoryEntity> { $0.normalizedQuery == targetQuery }
        )
        descriptor.fetchLimit = 1
        guard let existing = try fetch(descriptor).first else {
            return
        }
        modelContext.delete(existing)
        try saveContext()
    }

    func clearSearchHistory() throws(LibraryError) {
        let entries = try fetch(FetchDescriptor<SearchHistoryEntity>())
        guard !entries.isEmpty else {
            return
        }
        for entry in entries {
            modelContext.delete(entry)
        }
        try saveContext()
    }

    // MARK: - Imported Local Audio & Direct HTTPS Audio Streams

    func fetchImportedTracks() throws(LibraryError) -> [Track] {
        let descriptor = FetchDescriptor<ImportedTrackEntity>(
            sortBy: [
                SortDescriptor(\ImportedTrackEntity.importedAt, order: .reverse),
                SortDescriptor(\ImportedTrackEntity.trackID, order: .forward)
            ]
        )
        return try fetch(descriptor).compactMap { entity in
            entity.toTrack(
                resolvingFileURL: { relativeFileName in
                    localAudioStore.fileURL(forRelativeFileName: relativeFileName)
                },
                resolvingArtworkURL: { artworkRelativeFileName in
                    localAudioStore.artworkFileURL(forRelativeFileName: artworkRelativeFileName)
                }
            )
        }
    }

    func saveImportedTracks(_ drafts: [ImportedLocalAudioDraft]) throws(LibraryError) {
        guard !drafts.isEmpty else {
            return
        }

        let baseTimestamp = timeProvider.now()
        var insertedAny = false
        var seenTrackIDs: Set<String> = []

        for (offset, draft) in drafts.enumerated() {
            let targetID = draft.trackID
            guard !targetID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  seenTrackIDs.insert(targetID).inserted,
                  localAudioStore.fileURL(forRelativeFileName: draft.relativeFileName) != nil
            else {
                continue
            }

            var lookupDescriptor = FetchDescriptor<ImportedTrackEntity>(
                predicate: #Predicate<ImportedTrackEntity> { $0.trackID == targetID }
            )
            lookupDescriptor.fetchLimit = 1
            if try fetch(lookupDescriptor).first != nil {
                continue
            }

            let entity = ImportedTrackEntity(
                from: draft,
                importedAt: baseTimestamp.addingTimeInterval(Double(offset) * 0.001)
            )
            modelContext.insert(entity)
            insertedAny = true
        }

        if insertedAny {
            try saveContext()
        }
    }

    @discardableResult
    func addDirectAudioStream(
        title: String,
        artistName: String,
        urlString: String
    ) throws(LibraryError) -> Track {
        let sanitizedTitle = try sanitizePlaylistName(title)
        let sanitizedArtistCandidate = InputSanitizer.sanitizeLocalFilter(artistName)
        let resolvedArtist = sanitizedArtistCandidate.isEmpty
            ? String(localized: "library.local_audio.unknown_artist")
            : sanitizedArtistCandidate

        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let validatedURL: URL
        do {
            validatedURL = try URLValidator.validate(trimmedURL, policy: .directAudioPublicHTTPS)
        } catch {
            throw .invalidDirectAudioURL(error)
        }

        guard !validatedURL.isFileURL else {
            throw .invalidDirectAudioURL(.insecureScheme(validatedURL.scheme))
        }

        let trackID = "stream:\(UUID().uuidString)"
        let entity = ImportedTrackEntity(
            directStreamTrackID: trackID,
            title: sanitizedTitle,
            artistName: resolvedArtist,
            remoteAudioURL: validatedURL,
            importedAt: timeProvider.now()
        )
        modelContext.insert(entity)
        try saveContext()

        return Track(
            id: trackID,
            title: sanitizedTitle,
            artistName: resolvedArtist,
            artistChannelID: nil,
            artworkURL: nil,
            durationSeconds: nil,
            isEmbeddable: true,
            source: .directAudio(url: validatedURL)
        )
    }

    @discardableResult
    func deleteImportedTrack(trackID: String) throws(LibraryError) -> String? {
        let targetID = trackID
        var descriptor = FetchDescriptor<ImportedTrackEntity>(
            predicate: #Predicate<ImportedTrackEntity> { $0.trackID == targetID }
        )
        descriptor.fetchLimit = 1
        guard let existing = try fetch(descriptor).first else {
            return nil
        }

        let relativeFileName = existing.relativeFileName
        let artworkRelativeFileName = existing.artworkRelativeFileName
        modelContext.delete(existing)
        try saveContext()
        if !relativeFileName.isEmpty {
            localAudioStore.deleteAudioFile(relativeFileName: relativeFileName)
        }
        if let artworkRelativeFileName, !artworkRelativeFileName.isEmpty {
            localAudioStore.deleteArtworkFile(relativeFileName: artworkRelativeFileName)
        }
        return relativeFileName.isEmpty ? nil : relativeFileName
    }

    // MARK: - Pure Ordering Helper

    /// Reorders `elements` using exact `SwiftUI.RangeReplaceableCollection.move(fromOffsets:toOffset:)`
    /// semantics without importing `SwiftUI`, safely guarding invalid or out-of-bounds offsets.
    static func moveElements<Element>(
        _ elements: inout [Element],
        fromOffsets: IndexSet,
        toOffset: Int
    ) {
        guard !elements.isEmpty, !fromOffsets.isEmpty else {
            return
        }

        let validOffsets = Set(fromOffsets.filter { $0 >= 0 && $0 < elements.count })
        guard !validOffsets.isEmpty else {
            return
        }

        let clampedDestination = min(max(toOffset, 0), elements.count)
        var removedBeforeDestination = 0
        var moved: [Element] = []
        moved.reserveCapacity(validOffsets.count)
        var remaining: [Element] = []
        remaining.reserveCapacity(elements.count - validOffsets.count)

        for (index, element) in elements.enumerated() {
            if validOffsets.contains(index) {
                if index < clampedDestination {
                    removedBeforeDestination += 1
                }
                moved.append(element)
            } else {
                remaining.append(element)
            }
        }

        let insertionIndex = min(
            max(clampedDestination - removedBeforeDestination, 0),
            remaining.count
        )
        remaining.insert(contentsOf: moved, at: insertionIndex)
        elements = remaining
    }

    // MARK: - Private Helpers

    private func fetch<T: PersistentModel>(
        _ descriptor: FetchDescriptor<T>
    ) throws(LibraryError) -> [T] {
        do {
            return try modelContext.fetch(descriptor)
        } catch {
            throw .persistenceFailed(error.localizedDescription)
        }
    }

    private func saveContext() throws(LibraryError) {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw .persistenceFailed(error.localizedDescription)
        }
    }

    private func sanitizePlaylistName(_ rawName: String) throws(LibraryError) -> String {
        do {
            return try InputSanitizer.sanitizePlaylistName(rawName)
        } catch {
            throw .invalidPlaylistName(error)
        }
    }

    private func fetchFavoriteEntity(trackID: String) throws(LibraryError) -> FavoriteTrackEntity? {
        let targetID = trackID
        var descriptor = FetchDescriptor<FavoriteTrackEntity>(
            predicate: #Predicate<FavoriteTrackEntity> { $0.trackID == targetID }
        )
        descriptor.fetchLimit = 1
        return try fetch(descriptor).first
    }

    private func fetchPlaylistEntity(id: UUID) throws(LibraryError) -> LocalPlaylistEntity {
        let targetID = id
        var descriptor = FetchDescriptor<LocalPlaylistEntity>(
            predicate: #Predicate<LocalPlaylistEntity> { $0.id == targetID }
        )
        descriptor.fetchLimit = 1
        guard let playlist = try fetch(descriptor).first else {
            throw .playlistNotFound(id)
        }
        return playlist
    }
}
