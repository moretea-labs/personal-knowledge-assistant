import Foundation
import LeafspanShared
import ImageIO
import UniformTypeIdentifiers

/// Read-only XMind import from a bounded single ZIP entry. The original .xmind
/// archive is never extracted to disk or modified. Content remains a Markdown
/// outline once the user chooses to import it into Leafspan.
///
/// Parsing and Markdown outline emission are delegated to `LeafspanXMindImport`
/// in `LeafspanShared`; this macOS wrapper adds bounded `ImageIO` PNG
/// normalization for embedded `resources/` and `attachments/` entries.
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
        let imageImporter = EmbeddedImageImporter(includeImages: includeImages)
        do {
            let markdown = try LeafspanXMindImport.markdown(
                from: url,
                allowEmptyTopicTitle: true,
                resolveEmbeddedImage: includeImages
                    ? { source, archive in try imageImporter.marker(for: source, in: archive) }
                    : nil
            )
            return ImportedDocument(markdown: markdown, images: imageImporter.images)
        } catch let failure as Failure {
            throw failure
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

    private static func readZipEntry(_ name: String, from bytes: Data) throws -> Data {
        do {
            return try LeafspanBoundedZipArchive.readEntry(name, from: bytes)
        } catch LeafspanBoundedZipArchive.Failure.tooLarge {
            throw Failure.tooLarge
        } catch LeafspanBoundedZipArchive.Failure.unsupported {
            throw Failure.unsupported
        } catch LeafspanBoundedZipArchive.Failure.notFound {
            throw Failure.missingEntry
        } catch LeafspanBoundedZipArchive.Failure.failedToRead {
            throw Failure.failedToRead
        } catch {
            throw Failure.malformed
        }
    }

    private static func embeddedResourcePath(from source: String) throws -> String? {
        let value = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = value.hasPrefix("xap:") ? String(value.dropFirst(4)) : value
        guard path.hasPrefix("resources/") || path.hasPrefix("attachments/") else { return nil }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 2,
              components[0] == "resources" || components[0] == "attachments",
              components[1].range(
                of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$"#,
                options: .regularExpression
              ) != nil else { throw Failure.unsupportedAttachment }
        return path
    }

    /// Preserve PNG bytes; normalize bounded single-frame JPEG/TIFF resources to
    /// PNG so the existing Markdown attachment writer remains the sole file writer.
    private static func normalizedPNG(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let sourceType = CGImageSourceGetType(source) as String?,
              [UTType.png.identifier, UTType.jpeg.identifier, UTType.tiff.identifier].contains(sourceType),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0,
              width <= 10_000, height <= 10_000,
              width <= 16_000_000 / height,
              let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCache: false] as CFDictionary
              ) else { return nil }

        if sourceType == UTType.png.identifier { return data }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, UTType.png.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination),
              output.length > 0, output.length <= 5 * 1024 * 1024 else { return nil }
        return output as Data
    }

    /// One bounded importer owns archive image validation, normalization and deduplication
    /// for both current JSON and legacy XML package formats.
    private final class EmbeddedImageImporter {
        let includeImages: Bool
        private(set) var images: [MindNodePackage.ImportedImage] = []
        private var markersByPath: [String: String] = [:]
        private var totalImageBytes = 0

        init(includeImages: Bool) {
            self.includeImages = includeImages
        }

        func marker(for source: String, in archive: Data) throws -> String? {
            guard includeImages,
                  let path = try XMindPackage.embeddedResourcePath(from: source) else { return nil }
            if let existing = markersByPath[path] { return existing }
            guard images.count < 64 else { throw Failure.tooLarge }

            let sourceImage: Data
            do {
                sourceImage = try XMindPackage.readZipEntry(path, from: archive)
            } catch Failure.tooLarge {
                throw Failure.tooLarge
            } catch {
                throw Failure.unsupportedAttachment
            }
            guard sourceImage.count <= 5 * 1024 * 1024,
                  let png = XMindPackage.normalizedPNG(from: sourceImage) else {
                throw Failure.unsupportedAttachment
            }
            guard png.count <= 20 * 1024 * 1024 - totalImageBytes else {
                throw Failure.tooLarge
            }

            let marker = "__LEAFSPAN_XMIND_IMAGE_\(UUID().uuidString)__"
            images.append(MindNodePackage.ImportedImage(
                marker: marker,
                stem: "xmind-image-\(images.count + 1)",
                png: png
            ))
            markersByPath[path] = marker
            totalImageBytes += png.count
            return marker
        }
    }
}
