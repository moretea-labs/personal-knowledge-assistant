import Foundation
import ImageIO
import LeafspanShared
import PDFKit
import PencilKit
import UIKit

/// Memory-bounded, off-main-thread thumbnail and excerpt cache for Level-1 Library Hub cards.
///
/// Renders:
/// - Real Page-1 thumbnails for PDFs
/// - Real Page-1 PencilKit ink previews for `.leafnote` packages
/// - Fast ImageIO thumbnails for local images
/// - Fast head-only (first 640 bytes) cleaned text excerpts for Markdown notes
final class IPadShelfThumbnailCache: @unchecked Sendable {
    static let shared = IPadShelfThumbnailCache()

    private let imageCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 100
        cache.totalCostLimit = 28 * 1024 * 1024
        return cache
    }()

    private let excerptCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 200
        return cache
    }()

    func cachedImage(for url: URL) -> UIImage? {
        imageCache.object(forKey: cacheKey(for: url))
    }

    func cachedExcerpt(for url: URL) -> String? {
        excerptCache.object(forKey: cacheKey(for: url)) as String?
    }

    func loadThumbnail(for document: LeafspanDocument) async -> UIImage? {
        let key = cacheKey(for: document.url)
        if let existing = imageCache.object(forKey: key) {
            return existing
        }

        let url = document.url
        let kind = document.kind
        let generated: UIImage? = await Task.detached(priority: .utility) {
            switch kind {
            case .pdf:
                return Self.renderPDFThumbnail(url: url)
            case .image:
                return IPadCoordinatedFileReader.loadDownsampledImage(from: url, maxPixelSize: 360)
            case .handwritten:
                return await Self.renderHandwrittenThumbnail(url: url)
            case .markdown, .mindMap, .folder, .other:
                return nil
            }
        }.value

        if let generated {
            let cost = Int(generated.size.width * generated.size.height * generated.scale * 4)
            imageCache.setObject(generated, forKey: key, cost: max(1, cost))
        }
        return generated
    }

    func loadMarkdownExcerpt(for url: URL) async -> String? {
        let key = cacheKey(for: url)
        if let existing = excerptCache.object(forKey: key) {
            return existing as String
        }

        let extracted: String? = await Task.detached(priority: .utility) {
            Self.readMarkdownExcerpt(url: url)
        }.value

        if let extracted {
            excerptCache.setObject(extracted as NSString, forKey: key)
        }
        return extracted
    }

    private func cacheKey(for url: URL) -> NSString {
        url.standardizedFileURL.path as NSString
    }

    private nonisolated static func renderPDFThumbnail(url: URL) -> UIImage? {
        guard let pdf = IPadCoordinatedFileReader.loadPDF(from: url),
              let page = pdf.page(at: 0) else {
            return nil
        }
        return page.thumbnail(of: CGSize(width: 280, height: 340), for: .cropBox)
    }

    private nonisolated static func renderHandwrittenThumbnail(url: URL) async -> UIImage? {
        let store = LeafspanInkPackageStore(rootURL: url)
        guard let descriptor = try? await store.loadDocument(),
              let firstPage = descriptor.pages.first,
              let firstLayer = descriptor.layers.first(where: { $0.pageID == firstPage.id }),
              let payload = try? await store.loadPayload(for: firstLayer),
              let drawing = try? PKDrawing(data: payload),
              !drawing.bounds.isEmpty else {
            return nil
        }
        let canvasRect = CGRect(
            x: 0,
            y: 0,
            width: max(320, firstPage.coordinateSpace.canvasSize.width),
            height: max(400, firstPage.coordinateSpace.canvasSize.height)
        )
        return drawing.image(from: canvasRect, scale: 0.35)
    }

    private nonisolated static func readMarkdownExcerpt(url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 768), !data.isEmpty else {
            return nil
        }
        let raw = IPadCoordinatedFileReader.decodeText(from: data)
        var lines: [String] = []
        var inFrontmatter = false
        for (idx, rawLine) in raw.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if idx == 0 && trimmed == "---" {
                inFrontmatter = true
                continue
            }
            if inFrontmatter {
                if trimmed == "---" { inFrontmatter = false }
                continue
            }
            if trimmed.isEmpty || trimmed.hasPrefix("```") || trimmed.hasPrefix("---") {
                continue
            }
            var cleaned = trimmed
            while cleaned.hasPrefix("#") || cleaned.hasPrefix(">") || cleaned.hasPrefix("-") || cleaned.hasPrefix("*") {
                cleaned.removeFirst()
                cleaned = cleaned.trimmingCharacters(in: .whitespaces)
            }
            cleaned = cleaned
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "__", with: "")
                .replacingOccurrences(of: "`", with: "")
            if !cleaned.isEmpty {
                lines.append(cleaned)
                if lines.count >= 5 { break }
            }
        }
        let result = lines.joined(separator: "\n")
        return result.isEmpty ? nil : result
    }
}
