import CryptoKit
import Foundation

/// Two-tier actor cache combining an in-memory LRU store with SHA-256-keyed atomic disk persistence.
actor APICache {
    private struct MemoryEntry: Sendable {
        let envelope: CacheEnvelope
        var lastAccessedTick: UInt64
    }

    private struct CacheEnvelope: Codable, Sendable {
        let storedAt: Date
        let expiresAt: Date
        let payload: Data
    }

    private let directoryURL: URL?
    private let maxMemoryEntries: Int
    private let timeProvider: any TimeProviding
    private var memory: [String: MemoryEntry] = [:]
    private var accessCounter: UInt64 = 0

    init(
        directoryURL: URL? = nil,
        maxMemoryEntries: Int = 100,
        timeProvider: any TimeProviding = SystemTimeProvider()
    ) {
        self.directoryURL = directoryURL
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
                .first?
                .appendingPathComponent("MusiVibeAPICache", isDirectory: true)
        self.maxMemoryEntries = max(1, maxMemoryEntries)
        self.timeProvider = timeProvider
    }

    /// Reads a cached value from memory or disk, enforcing TTL expiration and self-healing corrupted files.
    func value<Value: Codable & Sendable>(
        forKey key: String,
        as type: Value.Type = Value.self
    ) -> Value? {
        let now = timeProvider.now()
        let decoder = JSONDecoder()

        if let entry = memory[key] {
            guard entry.envelope.expiresAt > now else {
                memory.removeValue(forKey: key)
                deleteDiskFile(forKey: key)
                return nil
            }
            guard let decoded = try? decoder.decode(type, from: entry.envelope.payload) else {
                memory.removeValue(forKey: key)
                deleteDiskFile(forKey: key)
                return nil
            }
            memory[key] = MemoryEntry(envelope: entry.envelope, lastAccessedTick: nextTick())
            return decoded
        }

        guard let fileURL = diskFileURL(forKey: key),
              FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else {
            return nil
        }

        guard let data = try? Data(contentsOf: fileURL),
              let envelope = try? decoder.decode(CacheEnvelope.self, from: data),
              envelope.expiresAt > now,
              let decoded = try? decoder.decode(type, from: envelope.payload) else {
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }

        storeInMemory(envelope, forKey: key)
        return decoded
    }

    /// Encodes `value` and stores it in both LRU memory and atomic SHA-256 disk storage for `ttl` seconds.
    func insert<Value: Codable & Sendable>(
        _ value: Value,
        forKey key: String,
        ttl: TimeInterval
    ) {
        guard ttl.isFinite, ttl > 0 else {
            return
        }

        let now = timeProvider.now()
        let expiresAt = now.addingTimeInterval(ttl)
        guard expiresAt.timeIntervalSinceReferenceDate.isFinite else {
            return
        }

        let encoder = JSONEncoder()
        guard let payload = try? encoder.encode(value) else {
            return
        }

        let envelope = CacheEnvelope(storedAt: now, expiresAt: expiresAt, payload: payload)
        guard let envelopeData = try? encoder.encode(envelope) else {
            return
        }

        storeInMemory(envelope, forKey: key)
        writeEnvelopeData(envelopeData, forKey: key)
    }

    /// Removes a single entry from both memory and disk.
    func removeValue(forKey key: String) {
        memory.removeValue(forKey: key)
        deleteDiskFile(forKey: key)
    }

    /// Removes all expired memory entries and deletes any expired or corrupted `.json` files on disk.
    func purgeExpired() {
        let now = timeProvider.now()
        memory = memory.filter { $0.value.envelope.expiresAt > now }

        let fileManager = FileManager.default
        let decoder = JSONDecoder()
        for fileURL in diskCacheFileURLs() {
            let isValidFreshEnvelope: Bool
            if let data = try? Data(contentsOf: fileURL),
               let envelope = try? decoder.decode(CacheEnvelope.self, from: data) {
                isValidFreshEnvelope = envelope.expiresAt > now
            } else {
                isValidFreshEnvelope = false
            }

            if !isValidFreshEnvelope {
                try? fileManager.removeItem(at: fileURL)
            }
        }
    }

    /// Clears all in-memory entries and removes all `.json` cache files in the cache directory.
    func removeAll() {
        memory.removeAll()

        let fileManager = FileManager.default
        for fileURL in diskCacheFileURLs() {
            try? fileManager.removeItem(at: fileURL)
        }
    }

    private func diskCacheFileURLs() -> [URL] {
        guard let directoryURL else {
            return []
        }

        guard let fileURLs = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey]
        ) else {
            return []
        }

        return fileURLs.filter { fileURL in
            guard fileURL.pathExtension.lowercased() == "json" else {
                return false
            }
            let isDirectory = (try? fileURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return !isDirectory
        }
    }

    private func nextTick() -> UInt64 {
        accessCounter += 1
        return accessCounter
    }

    private func storeInMemory(_ envelope: CacheEnvelope, forKey key: String) {
        memory[key] = MemoryEntry(envelope: envelope, lastAccessedTick: nextTick())
        while memory.count > maxMemoryEntries {
            guard let lruKey = memory.min(by: { $0.value.lastAccessedTick < $1.value.lastAccessedTick })?.key else {
                break
            }
            memory.removeValue(forKey: lruKey)
        }
    }

    private func writeEnvelopeData(_ data: Data, forKey key: String) {
        guard let directoryURL, let fileURL = diskFileURL(forKey: key) else {
            return
        }

        do {
            try FileManager.default.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true
            )
            do {
                try data.write(
                    to: fileURL,
                    options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
                )
            } catch {
                try data.write(to: fileURL, options: [.atomic])
            }
        } catch {
            // Disk persistence is best-effort; remove any stale file so disk cannot serve an older value.
            deleteDiskFile(forKey: key)
        }
    }

    private func deleteDiskFile(forKey key: String) {
        guard let fileURL = diskFileURL(forKey: key) else {
            return
        }
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func diskFileURL(forKey key: String) -> URL? {
        directoryURL?.appendingPathComponent(Self.cacheFileName(forKey: key), isDirectory: false)
    }

    private static func cacheFileName(forKey key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8))
        var hex = String()
        hex.reserveCapacity(69)
        for byte in digest {
            if byte < 16 {
                hex.append("0")
            }
            hex.append(String(byte, radix: 16, uppercase: false))
        }
        hex.append(".json")
        return hex
    }
}
