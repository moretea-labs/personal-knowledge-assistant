import Foundation
import LeafspanShared

/// Disk-only writer used by asynchronous structured imports.
///
/// It owns no NotesModel state. The caller validates the workspace/destination on
/// MainActor, this writer performs the coordinated O_EXCL note/attachment
/// transaction off-main, and the caller later publishes index/tree/navigation state.
enum WorkspaceImportedNoteWriter {
    enum Failure: Error {
        case destinationExists
        case writeFailed
    }

    struct Result: Sendable {
        let noteURL: URL
        let attachmentURLs: [URL]
    }

    static func write(
        noteURL: URL,
        root: URL,
        initialContent: String,
        importedImages: [MindNodePackage.ImportedImage],
        importedPDFs: [MindNodePackage.ImportedPDF]
    ) throws -> Result {
        guard WorkspaceFiles.contains(noteURL, in: root) else {
            throw Failure.writeFailed
        }

        let folder = noteURL.deletingLastPathComponent()
        var createdAttachments: [(url: URL, data: Data)] = []

        do {
            let outcome = try LeafspanCoordinatedFileIO.coordinatedCreateExclusive(at: noteURL) { handle, coordinatedURL in
                var content = initialContent
                for image in importedImages {
                    guard content.contains(image.marker),
                          let relative = WorkspaceFiles.storeAttachment(
                              image.png,
                              for: coordinatedURL,
                              in: root,
                              stem: image.stem,
                              fileExtension: "png"
                          ) else {
                        throw Failure.writeFailed
                    }
                    createdAttachments.append((
                        folder.appendingPathComponent(relative).standardizedFileURL,
                        image.png
                    ))
                    content = content.replacingOccurrences(of: image.marker, with: relative)
                }

                for pdf in importedPDFs {
                    guard content.contains(pdf.marker),
                          let relative = WorkspaceFiles.storeAttachment(
                              pdf.data,
                              for: coordinatedURL,
                              in: root,
                              stem: pdf.stem,
                              fileExtension: "pdf"
                          ) else {
                        throw Failure.writeFailed
                    }
                    createdAttachments.append((
                        folder.appendingPathComponent(relative).standardizedFileURL,
                        pdf.data
                    ))
                    content = content.replacingOccurrences(of: pdf.marker, with: relative)
                }

                try handle.write(contentsOf: Data(content.utf8))
            }
            switch outcome {
            case .created:
                return Result(
                    noteURL: noteURL,
                    attachmentURLs: createdAttachments.map(\.url)
                )
            case .collision:
                throw Failure.destinationExists
            case .failed:
                throw Failure.writeFailed
            }
        } catch {
            for attachment in createdAttachments {
                if WorkspaceFiles.isRegularFile(attachment.url),
                   !WorkspaceFiles.isDataless(attachment.url),
                   !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: attachment.url),
                   (try? LeafspanCoordinatedFileIO.coordinatedRead(from: attachment.url)) == attachment.data {
                    try? LeafspanCoordinatedFileIO.coordinatedRemove(at: attachment.url)
                }
            }
            throw error
        }
    }
}
