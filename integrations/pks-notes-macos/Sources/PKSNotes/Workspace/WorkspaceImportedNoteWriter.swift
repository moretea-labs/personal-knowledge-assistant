import Foundation
import LeafspanShared
import Darwin

/// Disk-only writer used by asynchronous structured imports.
///
/// It owns no NotesModel state. The caller validates the workspace/destination on
/// MainActor, this writer performs the O_EXCL note/attachment transaction off-main,
/// and the caller later publishes index/tree/navigation state.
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

        let descriptor = noteURL.path.withCString {
            Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o644))
        }
        guard descriptor >= 0 else {
            if errno == EEXIST { throw Failure.destinationExists }
            throw Failure.writeFailed
        }

        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        let folder = noteURL.deletingLastPathComponent()
        var createdAttachments: [(url: URL, data: Data)] = []

        do {
            var content = initialContent
            for image in importedImages {
                guard content.contains(image.marker),
                      let relative = WorkspaceFiles.storeAttachment(
                          image.png,
                          for: noteURL,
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
                          for: noteURL,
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
            try handle.close()
            return Result(
                noteURL: noteURL,
                attachmentURLs: createdAttachments.map(\.url)
            )
        } catch {
            try? handle.close()
            for attachment in createdAttachments {
                if !WorkspaceFiles.isDataless(attachment.url),
                   !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: attachment.url),
                   (try? Data(contentsOf: attachment.url)) == attachment.data {
                    try? LeafspanCoordinatedFileIO.coordinatedRemove(at: attachment.url)
                }
            }
            try? LeafspanCoordinatedFileIO.coordinatedRemove(at: noteURL)
            throw error
        }
    }
}
