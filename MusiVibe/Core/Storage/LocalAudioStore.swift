import AVFoundation
import CoreMedia
import Foundation

/// Immutable metadata draft produced after copying a local audio file into MusiVibe's sandbox storage.
struct ImportedLocalAudioDraft: Equatable, Sendable {
    let trackID: String
    let title: String
    let artistName: String
    let durationSeconds: Double?
    let relativeFileName: String
}

/// Storage contract managing local imported audio files with relative container-safe filenames.
protocol LocalAudioStoring: Sendable {
    func fileURL(forRelativeFileName relativeFileName: String) -> URL?
    func importAudioFiles(from urls: [URL]) async -> [ImportedLocalAudioDraft]
    func deleteAudioFile(relativeFileName: String)
}

/// File-backed store persisting user-imported audio files inside `Application Support/MusiVibe/ImportedAudio/`.
struct LocalAudioStore: LocalAudioStoring {
    static let supportedExtensions: Set<String> = [
        "mp3", "m4a", "wav", "flac", "aac", "aiff", "caf", "mp4"
    ]
    static let directoryName = "ImportedAudio"
    private static let appDirectoryName = "MusiVibe"

    let baseDirectoryURL: URL
    private let defaultArtistName: String

    init(
        directoryURL: URL? = nil,
        defaultArtistName: String? = nil
    ) {
        self.baseDirectoryURL = directoryURL ?? Self.defaultBaseDirectoryURL
        self.defaultArtistName = defaultArtistName
            ?? String(localized: "library.local_audio.unknown_artist")
    }

    static var defaultBaseDirectoryURL: URL {
        let fileManager = FileManager.default
        if let appSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first {
            return appSupport
                .appendingPathComponent(appDirectoryName, isDirectory: true)
                .appendingPathComponent(directoryName, isDirectory: true)
        }
        return fileManager.temporaryDirectory
            .appendingPathComponent(appDirectoryName, isDirectory: true)
            .appendingPathComponent(directoryName, isDirectory: true)
    }

    func fileURL(forRelativeFileName relativeFileName: String) -> URL? {
        guard !relativeFileName.isEmpty,
              relativeFileName != ".",
              relativeFileName != "..",
              !relativeFileName.contains("/"),
              !relativeFileName.contains("\\"),
              !relativeFileName.contains(".."),
              !relativeFileName.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0)
              })
        else {
            return nil
        }

        let candidate = baseDirectoryURL.appendingPathComponent(
            relativeFileName,
            isDirectory: false
        )
        guard let validated = try? URLValidator.validate(candidate, policy: .directAudio()) else {
            return nil
        }

        let normalizedBase = baseDirectoryURL.standardizedFileURL
            .path(percentEncoded: false)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let normalizedParent = validated.deletingLastPathComponent().standardizedFileURL
            .path(percentEncoded: false)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard normalizedParent == normalizedBase else {
            return nil
        }

        return validated
    }

    func importAudioFiles(from urls: [URL]) async -> [ImportedLocalAudioDraft] {
        guard !urls.isEmpty else {
            return []
        }

        guard ensureBaseDirectoryExists() else {
            return []
        }

        var drafts: [ImportedLocalAudioDraft] = []
        drafts.reserveCapacity(urls.count)

        for sourceURL in urls {
            guard let copied = copySourceFileToSandbox(from: sourceURL) else {
                continue
            }

            let metadata = await extractMetadata(at: copied.destinationURL)

            let resolvedTitle: String
            if let metaTitle = metadata.title, !metaTitle.isEmpty {
                resolvedTitle = metaTitle
            } else if !copied.fallbackTitle.isEmpty {
                resolvedTitle = copied.fallbackTitle
            } else {
                resolvedTitle = "Audio"
            }

            let resolvedArtist: String
            if let metaArtist = metadata.artistName, !metaArtist.isEmpty {
                resolvedArtist = metaArtist
            } else {
                resolvedArtist = defaultArtistName
            }

            drafts.append(
                ImportedLocalAudioDraft(
                    trackID: "local:\(copied.uuid)",
                    title: resolvedTitle,
                    artistName: resolvedArtist,
                    durationSeconds: metadata.durationSeconds,
                    relativeFileName: copied.relativeFileName
                )
            )
        }

        return drafts
    }

    func deleteAudioFile(relativeFileName: String) {
        guard let targetURL = fileURL(forRelativeFileName: relativeFileName) else {
            return
        }
        let fileManager = FileManager.default
        let path = targetURL.path(percentEncoded: false)
        guard fileManager.fileExists(atPath: path) else {
            return
        }
        try? fileManager.removeItem(at: targetURL)
    }

    // MARK: - Private Helpers

    private struct CopiedAudioFile: Sendable {
        let uuid: String
        let relativeFileName: String
        let destinationURL: URL
        let fallbackTitle: String
    }

    private struct ExtractedMetadata: Sendable {
        let title: String?
        let artistName: String?
        let durationSeconds: Double?
    }

    private func ensureBaseDirectoryExists() -> Bool {
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(
                at: baseDirectoryURL,
                withIntermediateDirectories: true
            )
            let protectionAttributes: [FileAttributeKey: Any] = [
                .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
            ]
            try? fileManager.setAttributes(
                protectionAttributes,
                ofItemAtPath: baseDirectoryURL.path(percentEncoded: false)
            )
            return true
        } catch {
            return false
        }
    }

    private func copySourceFileToSandbox(from sourceURL: URL) -> CopiedAudioFile? {
        guard sourceURL.isFileURL else {
            return nil
        }

        let hasAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if hasAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        let sourcePath = sourceURL.path(percentEncoded: false)
        guard fileManager.fileExists(atPath: sourcePath, isDirectory: &isDirectory),
              !isDirectory.boolValue
        else {
            return nil
        }

        let rawExtension = sourceURL.pathExtension.lowercased()
        let resolvedExtension: String
        if Self.supportedExtensions.contains(rawExtension) {
            resolvedExtension = rawExtension
        } else if rawExtension.isEmpty {
            resolvedExtension = "m4a"
        } else {
            return nil
        }

        let uuid = UUID().uuidString
        let relativeFileName = "\(uuid).\(resolvedExtension)"
        guard let destinationURL = fileURL(forRelativeFileName: relativeFileName) else {
            return nil
        }

        do {
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
            let protectionAttributes: [FileAttributeKey: Any] = [
                .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
            ]
            try? fileManager.setAttributes(
                protectionAttributes,
                ofItemAtPath: destinationURL.path(percentEncoded: false)
            )
        } catch {
            return nil
        }

        let fallbackTitle = sourceURL
            .deletingPathExtension()
            .lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return CopiedAudioFile(
            uuid: uuid,
            relativeFileName: relativeFileName,
            destinationURL: destinationURL,
            fallbackTitle: fallbackTitle
        )
    }

    private func extractMetadata(at fileURL: URL) async -> ExtractedMetadata {
        let asset = AVURLAsset(url: fileURL)
        var extractedTitle: String?
        var extractedArtist: String?

        if let commonMetadata = try? await asset.load(.commonMetadata) {
            for item in commonMetadata {
                guard let commonKey = item.commonKey else {
                    continue
                }
                if commonKey == .commonKeyTitle, extractedTitle == nil {
                    if let value = try? await item.load(.stringValue) {
                        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            extractedTitle = trimmed
                        }
                    }
                } else if commonKey == .commonKeyArtist, extractedArtist == nil {
                    if let value = try? await item.load(.stringValue) {
                        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            extractedArtist = trimmed
                        }
                    }
                }
            }
        }

        let durationSeconds: Double?
        if let duration = try? await asset.load(.duration),
           duration.isNumeric,
           !duration.isIndefinite {
            let seconds = CMTimeGetSeconds(duration)
            if seconds.isFinite, seconds > 0 {
                durationSeconds = seconds
            } else {
                durationSeconds = nil
            }
        } else {
            durationSeconds = nil
        }

        return ExtractedMetadata(
            title: extractedTitle,
            artistName: extractedArtist,
            durationSeconds: durationSeconds
        )
    }
}
