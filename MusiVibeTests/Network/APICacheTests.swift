import CryptoKit
import Foundation
import Testing
@testable import MusiVibe

@Suite("APICacheTests")
struct APICacheTests {
    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MusiVibe-APICacheTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func expectedSHA256FileURL(in directory: URL, forKey key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.map { byte in
            let component = String(byte, radix: 16, uppercase: false)
            return byte < 16 ? "0\(component)" : component
        }.joined()
        return directory.appendingPathComponent("\(hex).json", isDirectory: false)
    }

    @Test func persistsAcrossInstancesViaSHA256DiskStorage() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let clock = TestClock()
        let cache1 = APICache(directoryURL: directory, maxMemoryEntries: 10, timeProvider: clock)

        let traversalKey = "../../etc/passwd?scope=tracks/../../secret"
        let sampleTrack = Track(
            id: "dQw4w9WgXcQ",
            title: "Never Gonna Give You Up",
            artistName: "Rick Astley",
            artistChannelID: "UCuAXFkgsw1L7xaCfnd5JJOw",
            artworkURL: URL(string: "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"),
            durationSeconds: 213,
            isEmbeddable: true,
            source: .youTube(videoID: "dQw4w9WgXcQ")
        )

        await cache1.insert(sampleTrack, forKey: traversalKey, ttl: 300)

        let expectedFileURL = expectedSHA256FileURL(in: directory, forKey: traversalKey)
        #expect(FileManager.default.fileExists(atPath: expectedFileURL.path(percentEncoded: false)))

        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        #expect(files.first?.lastPathComponent == expectedFileURL.lastPathComponent)
        #expect(files.first?.deletingPathExtension().lastPathComponent.count == 64)

        let cache2 = APICache(directoryURL: directory, maxMemoryEntries: 10, timeProvider: clock)
        let loaded = await cache2.value(forKey: traversalKey, as: Track.self)
        #expect(loaded == sampleTrack)
    }

    @Test func respectsTTLExpirationAndPurgeExpired() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let clock = TestClock()
        let cache = APICache(directoryURL: directory, maxMemoryEntries: 10, timeProvider: clock)

        await cache.insert("short-value", forKey: "short", ttl: 10)
        await cache.insert("unloaded-short", forKey: "expired-unloaded", ttl: 10)
        await cache.insert("long-value", forKey: "long", ttl: 100)

        clock.advance(by: 9)
        #expect(await cache.value(forKey: "short", as: String.self) == "short-value")
        #expect(await cache.value(forKey: "long", as: String.self) == "long-value")

        clock.advance(by: 2)
        #expect(await cache.value(forKey: "short", as: String.self) == nil)

        let filesBeforePurge = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(filesBeforePurge.count == 2)

        await cache.purgeExpired()

        let filesAfterPurge = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(filesAfterPurge.count == 1)
        #expect(filesAfterPurge.first?.lastPathComponent == expectedSHA256FileURL(in: directory, forKey: "long").lastPathComponent)

        #expect(await cache.value(forKey: "expired-unloaded", as: String.self) == nil)
        #expect(await cache.value(forKey: "long", as: String.self) == "long-value")

        let freshCache = APICache(directoryURL: directory, maxMemoryEntries: 10, timeProvider: clock)
        #expect(await freshCache.value(forKey: "expired-unloaded", as: String.self) == nil)
        #expect(await freshCache.value(forKey: "long", as: String.self) == "long-value")
    }

    @Test func memoryLRUEvictsLeastRecentlyAccessedEntry() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let clock = TestClock()
        let cache = APICache(directoryURL: directory, maxMemoryEntries: 2, timeProvider: clock)

        await cache.insert("value-A", forKey: "key-A", ttl: 600)
        await cache.insert("value-B", forKey: "key-B", ttl: 600)

        // Reading key-A refreshes it as MRU, leaving key-B as LRU.
        #expect(await cache.value(forKey: "key-A", as: String.self) == "value-A")

        // Inserting key-C exceeds capacity (2), so key-B must be evicted from memory.
        await cache.insert("value-C", forKey: "key-C", ttl: 600)

        let diskFiles = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(diskFiles.count == 3)

        // Remove all disk files directly so only the in-memory cache can satisfy reads.
        for fileURL in diskFiles {
            try FileManager.default.removeItem(at: fileURL)
        }

        #expect(await cache.value(forKey: "key-A", as: String.self) == "value-A")
        #expect(await cache.value(forKey: "key-B", as: String.self) == nil)
        #expect(await cache.value(forKey: "key-C", as: String.self) == "value-C")
    }

    @Test func corruptedDiskFileReturnsNilAndSelfHeals() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let clock = TestClock()
        let cache1 = APICache(directoryURL: directory, maxMemoryEntries: 10, timeProvider: clock)
        await cache1.insert("valid", forKey: "corrupt-key", ttl: 300)

        let diskFile = expectedSHA256FileURL(in: directory, forKey: "corrupt-key")
        #expect(FileManager.default.fileExists(atPath: diskFile.path(percentEncoded: false)))

        try Data("{\"truncated\":".utf8).write(to: diskFile, options: [.atomic])

        let cache2 = APICache(directoryURL: directory, maxMemoryEntries: 10, timeProvider: clock)
        let loaded = await cache2.value(forKey: "corrupt-key", as: String.self)
        #expect(loaded == nil)
        #expect(!FileManager.default.fileExists(atPath: diskFile.path(percentEncoded: false)))
    }

    @Test func nonPositiveTTLIsNotCached() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let clock = TestClock()
        let cache = APICache(directoryURL: directory, maxMemoryEntries: 10, timeProvider: clock)

        await cache.insert("zero", forKey: "ttl-zero", ttl: 0)
        await cache.insert("negative", forKey: "ttl-negative", ttl: -5)
        await cache.insert("nan", forKey: "ttl-nan", ttl: .nan)
        await cache.insert("infinity", forKey: "ttl-infinity", ttl: .infinity)

        #expect(await cache.value(forKey: "ttl-zero", as: String.self) == nil)
        #expect(await cache.value(forKey: "ttl-negative", as: String.self) == nil)
        #expect(await cache.value(forKey: "ttl-nan", as: String.self) == nil)
        #expect(await cache.value(forKey: "ttl-infinity", as: String.self) == nil)

        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(files.isEmpty)
    }

    @Test func removeValueAndRemoveAllClearMemoryAndDisk() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let clock = TestClock()
        let cache = APICache(directoryURL: directory, maxMemoryEntries: 10, timeProvider: clock)

        await cache.insert("one", forKey: "k1", ttl: 300)
        await cache.insert("two", forKey: "k2", ttl: 300)
        await cache.insert("three", forKey: "k3", ttl: 300)

        await cache.removeValue(forKey: "k1")
        #expect(await cache.value(forKey: "k1", as: String.self) == nil)
        #expect(!FileManager.default.fileExists(atPath: expectedSHA256FileURL(in: directory, forKey: "k1").path(percentEncoded: false)))
        #expect(await cache.value(forKey: "k2", as: String.self) == "two")

        await cache.removeAll()
        #expect(await cache.value(forKey: "k2", as: String.self) == nil)
        #expect(await cache.value(forKey: "k3", as: String.self) == nil)
        let remaining = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        #expect(remaining.isEmpty)
    }
}
