import Foundation
import LeafspanShared

/// Read-only XMind import from a bounded single ZIP entry. The original .xmind
/// archive is never extracted to disk or modified. Content remains a Markdown
/// outline once the user chooses to import it into Leafspan.
///
/// Parsing, Markdown outline emission, and bounded `ImageIO` PNG normalization
/// are delegated to `LeafspanXMindImport` in `LeafspanShared`.
enum XMindPackage {
    enum Failure: LocalizedError {
        case unsupported, malformed, missingEntry, tooLarge, tooDeep, failedToRead, unsupportedAttachment

        var errorDescription: String? {
            switch self {
            case .unsupported: "This is not an XMind archive with a supported content.json or content.xml."
            case .malformed: "This XMind document has no readable topic hierarchy."
            case .missingEntry: "The requested entry is missing from this XMind archive."
            case .tooLarge: "The XMind archive or its topic data exceeds the safe import limit."
            case .tooDeep: "This XMind map is nested too deeply (maximum 64 levels)."
            case .failedToRead: "The XMind archive could not be read. Try exporting it as OPML from XMind."
            case .unsupportedAttachment: "An embedded XMind image is missing, unsafe, or not a supported PNG, JPEG, or TIFF. The import was not written."
            }
        }
    }

    struct ImportedDocument {
        let markdown: String
        let images: [MindNodePackage.ImportedImage]
    }

    static func importOutline(from url: URL) throws -> String {
        try readDocument(from: url, includeImages: false).markdown
    }

    static func importDocument(from url: URL) throws -> ImportedDocument {
        try readDocument(from: url, includeImages: true)
    }

    private static func readDocument(from url: URL, includeImages: Bool) throws -> ImportedDocument {
        do {
            if includeImages {
                let imported = try LeafspanXMindImport.importDocument(
                    from: url,
                    allowEmptyTopicTitle: true
                )
                return ImportedDocument(
                    markdown: imported.markdown,
                    images: imported.images.map {
                        MindNodePackage.ImportedImage(
                            marker: $0.marker,
                            stem: $0.stem,
                            png: $0.pngData
                        )
                    }
                )
            } else {
                let markdown = try LeafspanXMindImport.markdown(
                    from: url,
                    allowEmptyTopicTitle: true,
                    resolveEmbeddedImage: nil
                )
                return ImportedDocument(markdown: markdown, images: [])
            }
        } catch let failure as Failure {
            throw failure
        } catch LeafspanXMindAttachmentFailure.unsupportedAttachment {
            throw Failure.unsupportedAttachment
        } catch let shared as LeafspanXMindImport.Failure {
            throw mapSharedFailure(shared)
        }
    }

    private static func mapSharedFailure(_ failure: LeafspanXMindImport.Failure) -> Failure {
        switch failure {
        case .unsupported: .unsupported
        case .malformed: .malformed
        case .missingEntry: .missingEntry
        case .tooLarge: .tooLarge
        case .tooDeep: .tooDeep
        case .failedToRead: .failedToRead
        }
    }
}
