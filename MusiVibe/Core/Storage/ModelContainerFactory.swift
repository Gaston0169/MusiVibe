import Foundation
import SwiftData

/// Factory creating persistent (Data Protection hardened) and in-memory SwiftData containers.
enum ModelContainerFactory: Sendable {
    static let storeFileName = "MusiVibeLibrary.store"
    private static let storeDirectoryName = "MusiVibe"

    static var schema: Schema {
        Schema([
            FavoriteTrackEntity.self,
            LocalPlaylistEntity.self,
            PlaylistEntryEntity.self,
            ListeningHistoryEntity.self,
            SearchHistoryEntity.self,
            ImportedTrackEntity.self
        ])
    }

    /// Creates a persistent SwiftData container under `Application Support/MusiVibe/` (or `directoryURL`).
    static func makePersistent(directoryURL: URL? = nil) throws -> ModelContainer {
        let fileManager = FileManager.default
        let targetDirectory: URL
        if let directoryURL {
            targetDirectory = directoryURL
        } else {
            guard let applicationSupportURL = fileManager.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first else {
                throw LibraryError.persistenceFailed("Application Support directory is unavailable.")
            }
            targetDirectory = applicationSupportURL.appendingPathComponent(
                storeDirectoryName,
                isDirectory: true
            )
        }

        try fileManager.createDirectory(
            at: targetDirectory,
            withIntermediateDirectories: true
        )

        let protectionAttributes: [FileAttributeKey: Any] = [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
        ]
        try? fileManager.setAttributes(
            protectionAttributes,
            ofItemAtPath: targetDirectory.path(percentEncoded: false)
        )

        let storeURL = targetDirectory.appendingPathComponent(
            storeFileName,
            isDirectory: false
        )
        let configuration = ModelConfiguration(
            schema: schema,
            url: storeURL,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(
            for: schema,
            configurations: [configuration]
        )

        let storePath = storeURL.path(percentEncoded: false)
        try? fileManager.setAttributes(protectionAttributes, ofItemAtPath: storePath)
        for sidecarPath in ["\(storePath)-wal", "\(storePath)-shm"]
        where fileManager.fileExists(atPath: sidecarPath) {
            try? fileManager.setAttributes(protectionAttributes, ofItemAtPath: sidecarPath)
        }

        return container
    }

    /// Creates an in-memory SwiftData container for isolated unit tests and previews.
    static func makeInMemory() throws -> ModelContainer {
        let configuration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        return try ModelContainer(
            for: schema,
            configurations: [configuration]
        )
    }

    /// Creates a persistent container, falling back cleanly to an in-memory container if disk setup fails.
    static func makeLiveWithFallback() -> ModelContainer {
        if let persistentContainer = try? makePersistent() {
            return persistentContainer
        }
        do {
            return try makeInMemory()
        } catch {
            preconditionFailure("Unable to initialize in-memory SwiftData ModelContainer: \(error)")
        }
    }
}
