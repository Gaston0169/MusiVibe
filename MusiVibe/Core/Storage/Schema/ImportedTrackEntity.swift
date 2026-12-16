import Foundation
import SwiftData

/// SwiftData entity persisting an imported local audio file or user-added direct HTTPS audio stream.
@Model
final class ImportedTrackEntity {
    @Attribute(.unique) var trackID: String
    var title: String
    var artistName: String
    var durationSeconds: Double?
    var relativeFileName: String
    var artworkRelativeFileName: String?
    var remoteAudioURLString: String?
    var importedAt: Date

    init(
        trackID: String,
        title: String,
        artistName: String,
        durationSeconds: Double?,
        relativeFileName: String,
        artworkRelativeFileName: String? = nil,
        remoteAudioURLString: String? = nil,
        importedAt: Date
    ) {
        self.trackID = trackID
        self.title = title
        self.artistName = artistName
        self.durationSeconds = durationSeconds
        self.relativeFileName = relativeFileName
        self.artworkRelativeFileName = artworkRelativeFileName
        self.remoteAudioURLString = remoteAudioURLString
        self.importedAt = importedAt
    }

    convenience init(from draft: ImportedLocalAudioDraft, importedAt: Date) {
        self.init(
            trackID: draft.trackID,
            title: draft.title,
            artistName: draft.artistName,
            durationSeconds: draft.durationSeconds,
            relativeFileName: draft.relativeFileName,
            artworkRelativeFileName: draft.artworkRelativeFileName,
            remoteAudioURLString: nil,
            importedAt: importedAt
        )
    }

    convenience init(
        directStreamTrackID: String,
        title: String,
        artistName: String,
        remoteAudioURL: URL,
        importedAt: Date
    ) {
        self.init(
            trackID: directStreamTrackID,
            title: title,
            artistName: artistName,
            durationSeconds: nil,
            relativeFileName: "",
            artworkRelativeFileName: nil,
            remoteAudioURLString: remoteAudioURL.absoluteString,
            importedAt: importedAt
        )
    }

    func toTrack(
        resolvingFileURL: (String) -> URL?,
        resolvingArtworkURL: (String) -> URL? = { _ in nil }
    ) -> Track? {
        guard !trackID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return nil
        }

        let audioURL: URL
        if let remoteAudioURLString, !remoteAudioURLString.isEmpty {
            guard let validatedRemote = try? URLValidator.validate(
                remoteAudioURLString,
                policy: .directAudioPublicHTTPS
            ), !validatedRemote.isFileURL else {
                return nil
            }
            audioURL = validatedRemote
        } else {
            guard let localURL = resolvingFileURL(relativeFileName) else {
                return nil
            }
            audioURL = localURL
        }

        let artworkURL = artworkRelativeFileName.flatMap { resolvingArtworkURL($0) }

        return Track(
            id: trackID,
            title: title,
            artistName: artistName,
            artistChannelID: nil,
            artworkURL: artworkURL,
            durationSeconds: durationSeconds,
            isEmbeddable: true,
            source: .directAudio(url: audioURL)
        )
    }
}
