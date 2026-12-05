import Foundation
import ImageIO
import LeafspanShared
import PDFKit
import UIKit

/// Off-main-thread, `NSFileCoordinator`-backed file reader for iPadOS.
///
/// On physical iPad devices, workspaces opened from iCloud Drive or third-party
/// File Providers may contain evicted (dataless) placeholders or require
/// coordinated reads before bytes can be materialized.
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

        if let coordinationError {
            // Fallback direct read in case a local sandbox URL does not need coordination.
            if let direct = try? Data(contentsOf: url, options: [.mappedIfSafe]) {
                return direct
            }
            throw coordinationError
        }

        switch readResult {
        case .success(let data):
            return data
        case .failure(let error):
            throw error
        case nil:
            throw ReadError.unreadableFile(url.lastPathComponent)
        }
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
        var coordinationError: NSError?
        var loaded: PDFDocument?

        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            readingItemAt: url,
            options: [],
            error: &coordinationError
        ) { coordinatedURL in
            if let doc = PDFDocument(url: coordinatedURL), doc.pageCount > 0 {
                loaded = doc
            } else if let data = try? Data(contentsOf: coordinatedURL, options: [.mappedIfSafe]),
                      let doc = PDFDocument(data: data), doc.pageCount > 0 {
                loaded = doc
            }
        }

        if let loaded {
            return loaded
        }
        if let direct = PDFDocument(url: url), direct.pageCount > 0 {
            return direct
        }
        if let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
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

    static func scanWorkspace(root: URL) throws -> [LeafspanDocument] {
        var coordinationError: NSError?
        var scanResult: Result<[LeafspanDocument], Error>?

        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            readingItemAt: root,
            options: [.withoutChanges],
            error: &coordinationError
        ) { coordinatedRoot in
            scanResult = Result {
                try LeafspanWorkspaceScanner.scan(root: coordinatedRoot)
            }
        }

        if let scanResult {
            switch scanResult {
            case .success(let docs):
                return docs
            case .failure(let error):
                if let fallback = try? LeafspanWorkspaceScanner.scan(root: root) {
                    return fallback
                }
                throw error
            }
        }

        if let fallback = try? LeafspanWorkspaceScanner.scan(root: root) {
            return fallback
        }
        throw coordinationError ?? ReadError.unreadableFile(root.lastPathComponent)
    }
}
