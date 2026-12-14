import Foundation
import SwiftData

/// SwiftData entity persisting an imported local audio file using a container-relative filename.
@Model
final class ImportedTrackEntity {
    @Attribute(.unique) var trackID: String
    var title: String
    var artistName: String
    var durationSeconds: Double?
    var relativeFileName: String
    var importedAt: Date

    init(
        trackID: String,
        title: String,
        artistName: String,
        durationSeconds: Double?,
        relativeFileName: String,
        importedAt: Date
    ) {
        self.trackID = trackID
        self.title = title
        self.artistName = artistName
        self.durationSeconds = durationSeconds
        self.relativeFileName = relativeFileName
        self.importedAt = importedAt
    }

    convenience init(from draft: ImportedLocalAudioDraft, importedAt: Date) {
        self.init(
            trackID: draft.trackID,
            title: draft.title,
            artistName: draft.artistName,
            durationSeconds: draft.durationSeconds,
            relativeFileName: draft.relativeFileName,
            importedAt: importedAt
        )
    }

    func toTrack(resolvingFileURL: (String) -> URL?) -> Track? {
        guard !trackID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let fileURL = resolvingFileURL(relativeFileName)
        else {
            return nil
        }

        return Track(
            id: trackID,
            title: title,
            artistName: artistName,
            artistChannelID: nil,
            artworkURL: nil,
            durationSeconds: durationSeconds,
            isEmbeddable: true,
            source: .directAudio(url: fileURL)
        )
    }
}
