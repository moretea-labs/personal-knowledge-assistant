import Foundation
#if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
import ImageIO
import UniformTypeIdentifiers

public struct LeafspanImportedXMindImage: Equatable, Sendable {
    public let marker: String
    public let stem: String
    public let pngData: Data

    public init(marker: String, stem: String, pngData: Data) {
        self.marker = marker
        self.stem = stem
        self.pngData = pngData
    }
}

public struct LeafspanXMindImportedDocument: Equatable, Sendable {
    public let markdown: String
    public let images: [LeafspanImportedXMindImage]

    public init(markdown: String, images: [LeafspanImportedXMindImage]) {
        self.markdown = markdown
        self.images = images
    }
}

public enum LeafspanXMindAttachmentFailure: LocalizedError, Equatable, Sendable {
    case unsupportedAttachment

    public var errorDescription: String? {
        localizedDescription(for: .resolve())
    }

    public func localizedDescription(for language: LeafspanStudyLanguage) -> String {
        switch self {
        case .unsupportedAttachment:
            language.localized(
                en: "An embedded XMind image is missing, unsafe, or not a supported PNG, JPEG, or TIFF. The import was not written.",
                zh: "XMind 嵌入图片缺失、不安全，或不是受支持的 PNG、JPEG、TIFF 格式，导入未写入。",
                ja: "XMind の埋め込み画像が見つからないか安全ではないか、対応する PNG・JPEG・TIFF 形式ではありません。読み込みは書き込まれませんでした。"
            )
        }
    }
}

extension LeafspanXMindImport {
    /// Imports an XMind archive into Markdown while extracting and normalizing
    /// bounded embedded PNG, JPEG, and TIFF image resources into PNG payloads.
    public static func importDocument(
        from url: URL,
        allowEmptyTopicTitle: Bool = false
    ) throws -> LeafspanXMindImportedDocument {
        let imageImporter = EmbeddedImageImporter()
        let markdown = try markdown(
            from: url,
            allowEmptyTopicTitle: allowEmptyTopicTitle,
            resolveEmbeddedImage: { source, archive in
                try imageImporter.marker(for: source, in: archive)
            }
        )
        return LeafspanXMindImportedDocument(
            markdown: markdown,
            images: imageImporter.images
        )
    }

    private static func readImageZipEntry(_ name: String, from bytes: Data) throws -> Data {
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
              ) != nil else {
            throw LeafspanXMindAttachmentFailure.unsupportedAttachment
        }
        return path
    }

    /// Preserve PNG bytes; normalize bounded single-frame JPEG/TIFF resources to
    /// PNG so Markdown attachment importers share one output format.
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
              ) else {
            return nil
        }

        if sourceType == UTType.png.identifier { return data }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, UTType.png.identifier as CFString, 1, nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination),
              output.length > 0, output.length <= 5 * 1024 * 1024 else {
            return nil
        }
        return output as Data
    }

    private final class EmbeddedImageImporter {
        private(set) var images: [LeafspanImportedXMindImage] = []
        private var markersByPath: [String: String] = [:]
        private var totalImageBytes = 0

        func marker(for source: String, in archive: Data) throws -> String? {
            guard let path = try LeafspanXMindImport.embeddedResourcePath(from: source) else {
                return nil
            }
            if let existing = markersByPath[path] {
                return existing
            }
            guard images.count < 64 else {
                throw Failure.tooLarge
            }

            let sourceImage: Data
            do {
                sourceImage = try LeafspanXMindImport.readImageZipEntry(path, from: archive)
            } catch Failure.tooLarge {
                throw Failure.tooLarge
            } catch {
                throw LeafspanXMindAttachmentFailure.unsupportedAttachment
            }
            guard sourceImage.count <= 5 * 1024 * 1024,
                  let png = LeafspanXMindImport.normalizedPNG(from: sourceImage) else {
                throw LeafspanXMindAttachmentFailure.unsupportedAttachment
            }
            guard png.count <= 20 * 1024 * 1024 - totalImageBytes else {
                throw Failure.tooLarge
            }

            let marker = "__LEAFSPAN_XMIND_IMAGE_\(UUID().uuidString)__"
            images.append(LeafspanImportedXMindImage(
                marker: marker,
                stem: "xmind-image-\(images.count + 1)",
                pngData: png
            ))
            markersByPath[path] = marker
            totalImageBytes += png.count
            return marker
        }
    }
}
#endif
