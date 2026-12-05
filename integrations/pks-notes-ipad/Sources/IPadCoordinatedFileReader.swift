import Foundation
import ImageIO
import LeafspanShared
import PDFKit
import UIKit

/// Fast direct-first file reader for iPadOS with automatic iCloud Drive /
/// File Provider fallback.
///
/// Local/materialized files are read directly in <1ms without blocking on
/// `NSFileCoordinator`; coordinated reading + ubiquitous download is only
/// invoked when a direct read cannot access an evicted cloud placeholder.
enum IPadCoordinatedFileReader {
    enum ReadError: LocalizedError {
        case unreadableFile(String)
        case invalidPDF

        var errorDescription: String? {
            switch self {
            case .unreadableFile(let detail):
                return detail
            case .invalidPDF:
                return String(localized: "Unable to Open PDF")
            }
        }
    }

    static func readData(from url: URL) throws -> Data {
        // 1. Fast path: read directly if already materialized locally.
        if let direct = try? Data(contentsOf: url, options: [.mappedIfSafe]) {
            return direct
        }

        // 2. Try per-file security scope if needed.
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        if scoped, let direct = try? Data(contentsOf: url, options: [.mappedIfSafe]) {
            return direct
        }

        // 3. If evicted in iCloud Drive, trigger download before coordinated read.
        if let values = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
           values.ubiquitousItemDownloadingStatus == .notDownloaded {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        }

        // 4. Coordinated read fallback for File Providers / iCloud placeholders.
        var coordinationError: NSError?
        var readResult: Result<Data, Error>?

        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            readingItemAt: url,
            options: [],
            error: &coordinationError
        ) { coordinatedURL in
            readResult = Result {
                try Data(contentsOf: coordinatedURL, options: [.mappedIfSafe])
            }
        }

        if let readResult {
            switch readResult {
            case .success(let data):
                return data
            case .failure(let error):
                throw error
            }
        }

        if let coordinationError {
            throw coordinationError
        }
        throw ReadError.unreadableFile(url.lastPathComponent)
    }

    static func loadMarkdown(from url: URL) throws -> LeafspanMarkdownDocumentState {
        let data = try readData(from: url)
        let text = decodeText(from: data)
        return LeafspanMarkdownDocumentState(fileURL: url, draft: text)
    }

    static func decodeText(from data: Data) -> String {
        if let utf8 = String(data: data, encoding: .utf8) {
            return stripUTF8BOM(utf8)
        }
        if let utf16 = String(data: data, encoding: .utf16) {
            return utf16
        }
        let gb18030 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        if let gb = String(data: data, encoding: gb18030) {
            return gb
        }
        if let latin1 = String(data: data, encoding: .isoLatin1) {
            return latin1
        }
        return stripUTF8BOM(String(decoding: data, as: UTF8.self))
    }

    private static func stripUTF8BOM(_ text: String) -> String {
        if text.hasPrefix("\u{FEFF}") {
            return String(text.dropFirst())
        }
        return text
    }

    static func loadPDF(from url: URL) -> PDFDocument? {
        // 1. Fast direct path
        if let direct = PDFDocument(url: url), direct.pageCount > 0 {
            return direct
        }
        // 2. Fallback via readData (handles security scope + iCloud download)
        if let data = try? readData(from: url),
           let doc = PDFDocument(data: data), doc.pageCount > 0 {
            return doc
        }
        return nil
    }

    static func loadDownsampledImage(from url: URL, maxPixelSize: CGFloat = 2400) -> UIImage? {
        guard let data = try? readData(from: url) else { return nil }
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return UIImage(data: data)
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
            return UIImage(cgImage: cgImage)
        }
        return UIImage(data: data)
    }

    static func scanWorkspace(root: URL, recursive: Bool = true) throws -> [LeafspanDocument] {
        try LeafspanWorkspaceScanner.scan(root: root, recursive: recursive)
    }
}
