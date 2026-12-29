import Foundation
import PDFKit
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct LeafspanPDFBookmark: Equatable, Codable, Identifiable, Sendable {
    public var id: Int { pageNumber }
    public let pageNumber: Int
    public var label: String?
    public let createdAt: TimeInterval

    public init(pageNumber: Int, label: String? = nil, createdAt: TimeInterval = Date().timeIntervalSince1970) {
        self.pageNumber = max(1, pageNumber)
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.label = (trimmed?.isEmpty == false) ? trimmed : nil
        self.createdAt = createdAt
    }
}

public enum LeafspanPDFPageOperations {
    /// Normalizes any integer degree angle into {0, 90, 180, 270}.
    public static func normalizedRotation(_ degrees: Int) -> Int {
        let mod = degrees % 360
        let positive = mod < 0 ? mod + 360 : mod
        let snapped = (Int((Double(positive) / 90.0).rounded()) * 90) % 360
        return snapped
    }

    @discardableResult
    public static func rotatePage(_ document: PDFDocument, at zeroBasedIndex: Int, clockwise: Bool) -> Bool {
        guard !document.isLocked,
              zeroBasedIndex >= 0, zeroBasedIndex < document.pageCount,
              let page = document.page(at: zeroBasedIndex) else {
            return false
        }
        let delta = clockwise ? 90 : -90
        page.rotation = normalizedRotation(page.rotation + delta)
        return true
    }

    /// Inserts a blank PDFPage after `zeroBasedIndex` (or at index 0 when `zeroBasedIndex < 0`).
    /// Returns the 1-based page number of the newly inserted page, or nil on failure.
    @discardableResult
    public static func insertBlankPage(
        in document: PDFDocument,
        after zeroBasedIndex: Int,
        size: CGSize? = nil
    ) -> Int? {
        guard !document.isLocked else { return nil }
        let targetIndex = min(max(0, zeroBasedIndex + 1), document.pageCount)
        let referencePage = (zeroBasedIndex >= 0 && zeroBasedIndex < document.pageCount)
            ? document.page(at: zeroBasedIndex)
            : document.page(at: 0)
        let referenceBounds = referencePage?.bounds(for: .mediaBox)
            ?? CGRect(x: 0, y: 0, width: 612, height: 792)
        let resolvedSize = size ?? referenceBounds.size
        let safeWidth = max(72, resolvedSize.width)
        let safeHeight = max(72, resolvedSize.height)

        let blankPage = makeBlankPDFPage(size: CGSize(width: safeWidth, height: safeHeight))
            ?? PDFPage()
        if blankPage.bounds(for: .mediaBox).size != CGSize(width: safeWidth, height: safeHeight) {
            blankPage.setBounds(CGRect(origin: .zero, size: CGSize(width: safeWidth, height: safeHeight)), for: .mediaBox)
        }
        document.insert(blankPage, at: targetIndex)
        return targetIndex + 1
    }

    /// Deletes the page at `zeroBasedIndex`, refusing to remove the final remaining page.
    @discardableResult
    public static func deletePage(in document: PDFDocument, at zeroBasedIndex: Int) -> Bool {
        guard !document.isLocked,
              document.pageCount > 1,
              zeroBasedIndex >= 0,
              zeroBasedIndex < document.pageCount else {
            return false
        }
        document.removePage(at: zeroBasedIndex)
        return true
    }

    /// Moves a page from `sourceIndex` to `destinationIndex` (both 0-based).
    @discardableResult
    public static func movePage(in document: PDFDocument, from sourceIndex: Int, to destinationIndex: Int) -> Bool {
        let count = document.pageCount
        guard !document.isLocked,
              sourceIndex >= 0, sourceIndex < count,
              destinationIndex >= 0, destinationIndex < count,
              sourceIndex != destinationIndex,
              let page = document.page(at: sourceIndex) else {
            return false
        }
        document.removePage(at: sourceIndex)
        document.insert(page, at: destinationIndex)
        return true
    }

    /// Builds standalone PDF data for the specified 1-based page numbers (deduplicated, preserving order)
    /// while stripping transient citation/sidecar overlay annotations.
    public static func extractedPDFData(
        from document: PDFDocument,
        oneBasedPages: [Int]
    ) -> Data? {
        guard !document.isLocked, document.pageCount > 0 else { return nil }

        var seen = Set<Int>()
        let validPages = oneBasedPages.filter { pageNumber in
            pageNumber >= 1 && pageNumber <= document.pageCount && seen.insert(pageNumber).inserted
        }
        guard !validPages.isEmpty else { return nil }

        let output = PDFDocument()
        for (insertIdx, pageNumber) in validPages.enumerated() {
            guard let sourcePage = document.page(at: pageNumber - 1),
                  let copied = sourcePage.copy() as? PDFPage else {
                continue
            }
            stripTransientOverlayAnnotations(from: copied)
            output.insert(copied, at: insertIdx)
        }
        guard output.pageCount > 0,
              let pdfData = output.dataRepresentation(),
              !pdfData.isEmpty else {
            return nil
        }
        return pdfData
    }

    /// Writes pre-rendered extracted PDF data exclusively to `destinationURL`, refusing symlinks,
    /// evicted iCloud placeholders, and pre-existing destinations.
    @discardableResult
    public static func writeExtractedPDFData(
        _ pdfData: Data,
        to destinationURL: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        tryWriteExtractedPDFData(pdfData, to: destinationURL, fileManager: fileManager) == .created
    }

    /// Writes pre-rendered extracted PDF data to a conflict-safe sibling URL next to `sourceURL`,
    /// retrying on atomic creation collisions.
    public static func extractPagesToUniqueSibling(
        pdfData: Data,
        nextTo sourceURL: URL,
        pages: [Int],
        maxAttempts: Int = 64,
        fileManager: FileManager = .default
    ) -> URL? {
        guard !pdfData.isEmpty else { return nil }
        let dir = sourceURL.deletingLastPathComponent().standardizedFileURL
        guard !isSymbolicLink(at: dir, fileManager: fileManager) else { return nil }
        let (baseName, suffix) = extractedNameParts(nextTo: sourceURL, pages: pages)
        let limit = max(1, maxAttempts)
        var suffixIndex = 1

        for _ in 0..<limit {
            let candidate = extractedCandidateURL(
                in: dir,
                baseName: baseName,
                suffix: suffix,
                attempt: suffixIndex
            )
            suffixIndex += 1
            if destinationOccupied(atPath: candidate.path, fileManager: fileManager) {
                continue
            }
            switch tryWriteExtractedPDFData(pdfData, to: candidate, fileManager: fileManager) {
            case .created:
                return candidate
            case .collision:
                continue
            case .failed:
                return nil
            }
        }
        return nil
    }

    /// Extracts the specified 1-based page numbers (in order, deduplicated preserving first occurrence)
    /// into a standalone PDF written exclusively to `destinationURL`.
    @discardableResult
    public static func extractPages(
        from document: PDFDocument,
        oneBasedPages: [Int],
        to destinationURL: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        guard let pdfData = extractedPDFData(from: document, oneBasedPages: oneBasedPages) else {
            return false
        }
        return writeExtractedPDFData(pdfData, to: destinationURL, fileManager: fileManager)
    }

    /// Builds a conflict-safe sibling URL for extracted PDF pages (e.g. `Lecture-p3.pdf` or `Lecture-p3-5.pdf`),
    /// avoiding regular files, symlinks, and evicted iCloud `.icloud` placeholders.
    public static func uniqueExtractedURL(
        nextTo sourceURL: URL,
        pages: [Int],
        fileExists: (String) -> Bool = { LeafspanPDFPageOperations.destinationOccupied(atPath: $0) }
    ) -> URL {
        let dir = sourceURL.deletingLastPathComponent()
        let (baseName, suffix) = extractedNameParts(nextTo: sourceURL, pages: pages)
        var attempt = 1
        var candidate = extractedCandidateURL(in: dir, baseName: baseName, suffix: suffix, attempt: attempt)
        while fileExists(candidate.path) {
            attempt += 1
            candidate = extractedCandidateURL(in: dir, baseName: baseName, suffix: suffix, attempt: attempt)
        }
        return candidate
    }

    private enum ExclusiveWriteOutcome {
        case created
        case collision
        case failed
    }

    private static func tryWriteExtractedPDFData(
        _ pdfData: Data,
        to destinationURL: URL,
        fileManager: FileManager
    ) -> ExclusiveWriteOutcome {
        guard !pdfData.isEmpty else { return .failed }
        let target = destinationURL.standardizedFileURL
        let parentDir = target.deletingLastPathComponent()
        guard !isSymbolicLink(at: target, fileManager: fileManager),
              !isSymbolicLink(at: parentDir, fileManager: fileManager),
              !LeafspanCloudFileInspector.hasEvictedPlaceholder(at: target, fileManager: fileManager),
              !destinationOccupied(atPath: target.path, fileManager: fileManager) else {
            return .collision
        }
        do {
            if !fileManager.fileExists(atPath: parentDir.path) {
                try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
                    at: parentDir,
                    withIntermediateDirectories: true,
                    fileManager: fileManager
                )
            }
            let outcome = try LeafspanCoordinatedFileIO.coordinatedCreateExclusive(
                at: target,
                fileManager: fileManager
            ) { handle, _ in
                try handle.write(contentsOf: pdfData)
            }
            switch outcome {
            case .created: return .created
            case .collision: return .collision
            case .failed: return .failed
            }
        } catch {
            return .failed
        }
    }

    private static func stripTransientOverlayAnnotations(from page: PDFPage) {
        let transient = page.annotations.filter { ann in
            guard let userName = ann.userName else { return false }
            return userName.hasPrefix(LeafspanPDFAnnotationInterop.citedRegionPrefix)
                || userName.hasPrefix(LeafspanPDFAnnotationInterop.sidecarOverlayPrefix)
        }
        for ann in transient {
            page.removeAnnotation(ann)
        }
    }

    private static func extractedNameParts(nextTo sourceURL: URL, pages: [Int]) -> (baseName: String, suffix: String) {
        let sorted = Array(Set(pages.filter { $0 >= 1 })).sorted()
        let fileName = sourceURL.lastPathComponent
        let rawStem: String
        if fileName.lowercased().hasSuffix(".pdf") {
            rawStem = String(fileName.dropLast(4))
        } else {
            rawStem = sourceURL.deletingPathExtension().lastPathComponent
        }
        let flattened = rawStem
            .unicodeScalars
            .map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }
            .joined()
        let baseName = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            flattened,
            fallback: "Document"
        )
        let suffix: String
        if sorted.count == 1 {
            suffix = "p\(sorted[0])"
        } else if let first = sorted.first, let last = sorted.last {
            suffix = "p\(first)-\(last)"
        } else {
            suffix = "extract"
        }
        return (baseName, suffix)
    }

    private static func extractedCandidateURL(
        in directory: URL,
        baseName: String,
        suffix: String,
        attempt: Int
    ) -> URL {
        let filename = attempt <= 1
            ? "\(baseName)-\(suffix).pdf"
            : "\(baseName)-\(suffix)-\(attempt).pdf"
        return directory.appendingPathComponent(filename, isDirectory: false)
    }

    // MARK: - Bookmark Rebasing

    public static func toggleBookmark(
        _ bookmarks: [LeafspanPDFBookmark],
        page: Int,
        label: String? = nil,
        createdAt: TimeInterval = Date().timeIntervalSince1970
    ) -> [LeafspanPDFBookmark] {
        guard page >= 1 else { return bookmarks }
        if let idx = bookmarks.firstIndex(where: { $0.pageNumber == page }) {
            var updated = bookmarks
            updated.remove(at: idx)
            return updated.sorted { $0.pageNumber < $1.pageNumber }
        }
        var updated = bookmarks
        updated.append(LeafspanPDFBookmark(pageNumber: page, label: label, createdAt: createdAt))
        return updated.sorted { $0.pageNumber < $1.pageNumber }
    }

    public static func updateBookmarkLabel(
        _ bookmarks: [LeafspanPDFBookmark],
        page: Int,
        label: String?
    ) -> [LeafspanPDFBookmark] {
        bookmarks.map { bookmark in
            guard bookmark.pageNumber == page else { return bookmark }
            return LeafspanPDFBookmark(pageNumber: bookmark.pageNumber, label: label, createdAt: bookmark.createdAt)
        }
    }

    /// Shifts bookmarks strictly after `afterOneBasedPage` forward by 1 when a blank page is inserted.
    public static func bookmarksAfterInsert(
        in bookmarks: [LeafspanPDFBookmark],
        afterOneBasedPage: Int
    ) -> [LeafspanPDFBookmark] {
        bookmarks.map { bookmark in
            guard bookmark.pageNumber > afterOneBasedPage else { return bookmark }
            return LeafspanPDFBookmark(
                pageNumber: bookmark.pageNumber + 1,
                label: bookmark.label,
                createdAt: bookmark.createdAt
            )
        }.sorted { $0.pageNumber < $1.pageNumber }
    }

    /// Drops any bookmark on `deletedOneBasedPage` and shifts subsequent bookmarks down by 1.
    public static func bookmarksAfterDelete(
        in bookmarks: [LeafspanPDFBookmark],
        deletedOneBasedPage: Int
    ) -> [LeafspanPDFBookmark] {
        bookmarks.compactMap { bookmark in
            if bookmark.pageNumber == deletedOneBasedPage {
                return nil
            }
            if bookmark.pageNumber > deletedOneBasedPage {
                return LeafspanPDFBookmark(
                    pageNumber: bookmark.pageNumber - 1,
                    label: bookmark.label,
                    createdAt: bookmark.createdAt
                )
            }
            return bookmark
        }.sorted { $0.pageNumber < $1.pageNumber }
    }

    /// Computes the updated 1-based page number of `pageNumber` after moving a page
    /// from `source` to `destination` (both 1-based).
    public static func pageNumberAfterMove(
        _ pageNumber: Int,
        fromOneBasedPage source: Int,
        toOneBasedPage destination: Int
    ) -> Int {
        guard pageNumber >= 1, source >= 1, destination >= 1, source != destination else {
            return max(1, pageNumber)
        }
        if pageNumber == source {
            return destination
        }
        if source < destination && pageNumber > source && pageNumber <= destination {
            return pageNumber - 1
        }
        if source > destination && pageNumber >= destination && pageNumber < source {
            return pageNumber + 1
        }
        return pageNumber
    }

    /// Computes the updated 1-based `currentPage` after deleting `deletedPage` (1-based)
    /// when `remainingPageCount` pages remain.
    public static func pageNumberAfterDelete(
        _ currentPage: Int,
        deletedOneBasedPage deletedPage: Int,
        remainingPageCount: Int
    ) -> Int {
        let safeRemaining = max(1, remainingPageCount)
        let clampedCurrent = min(max(1, currentPage), safeRemaining + 1)
        guard deletedPage >= 1 else {
            return min(clampedCurrent, safeRemaining)
        }
        if clampedCurrent > deletedPage {
            return min(clampedCurrent - 1, safeRemaining)
        }
        return min(clampedCurrent, safeRemaining)
    }

    /// Remaps bookmark page numbers when a page moves from `fromOneBasedPage` to `toOneBasedPage`.
    public static func bookmarksAfterMove(
        in bookmarks: [LeafspanPDFBookmark],
        fromOneBasedPage source: Int,
        toOneBasedPage destination: Int
    ) -> [LeafspanPDFBookmark] {
        guard source != destination else { return bookmarks }
        return bookmarks.map { bookmark in
            let next = pageNumberAfterMove(
                bookmark.pageNumber,
                fromOneBasedPage: source,
                toOneBasedPage: destination
            )
            return LeafspanPDFBookmark(pageNumber: next, label: bookmark.label, createdAt: bookmark.createdAt)
        }.sorted { $0.pageNumber < $1.pageNumber }
    }

    private static func makeBlankPDFPage(size: CGSize) -> PDFPage? {
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return nil
        }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(mediaBox)
        ctx.endPDFPage()
        ctx.closePDF()
        guard let tempDoc = PDFDocument(data: data as Data) else { return nil }
        return tempDoc.page(at: 0)
    }

    public static func destinationOccupied(atPath path: String, fileManager: FileManager = .default) -> Bool {
        if fileManager.fileExists(atPath: path) {
            return true
        }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        if isSymbolicLink(at: url, fileManager: fileManager) {
            return true
        }
        return LeafspanCloudFileInspector.hasEvictedPlaceholder(at: url, fileManager: fileManager)
    }

    private static func isSymbolicLink(at url: URL, fileManager: FileManager) -> Bool {
        if let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]),
           values.isSymbolicLink == true {
            return true
        }
        if let attrs = try? fileManager.attributesOfItem(atPath: url.path),
           let type = attrs[.type] as? FileAttributeType,
           type == .typeSymbolicLink {
            return true
        }
        return false
    }
}

public final class LeafspanPDFBookmarkStore: @unchecked Sendable {
    public static let shared = LeafspanPDFBookmarkStore()

    private let defaults: UserDefaults
    private let keyPrefix: String

    public init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "leafspan.pdf.bookmarks.v1."
    ) {
        self.defaults = defaults
        self.keyPrefix = keyPrefix
    }

    public func key(for pdfURL: URL) -> String {
        keyPrefix + pdfURL.standardizedFileURL.path
    }

    public func loadBookmarks(for pdfURL: URL) -> [LeafspanPDFBookmark] {
        guard let data = defaults.data(forKey: key(for: pdfURL)) else { return [] }
        guard let decoded = try? JSONDecoder().decode([LeafspanPDFBookmark].self, from: data) else {
            return []
        }
        return decoded
            .filter { $0.pageNumber >= 1 }
            .sorted { $0.pageNumber < $1.pageNumber }
    }

    public func saveBookmarks(_ bookmarks: [LeafspanPDFBookmark], for pdfURL: URL) {
        let normalized = bookmarks
            .filter { $0.pageNumber >= 1 }
            .sorted { $0.pageNumber < $1.pageNumber }
        let storageKey = key(for: pdfURL)
        if normalized.isEmpty {
            defaults.removeObject(forKey: storageKey)
            return
        }
        if let encoded = try? JSONEncoder().encode(normalized) {
            defaults.set(encoded, forKey: storageKey)
        }
    }

    public func migrateBookmarks(fromPath oldPath: String, toPath newPath: String?) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(keyPrefix) {
            let pdfPath = String(key.dropFirst(keyPrefix.count))
            let nextPDFPath = LeafspanWorkspacePathUtilities.rebasedPath(
                pdfPath,
                oldRootPath: oldPath,
                newRootPath: newPath
            )
            guard nextPDFPath != pdfPath else { continue }
            let data = defaults.data(forKey: key)
            defaults.removeObject(forKey: key)
            if let nextPDFPath, let data {
                defaults.set(data, forKey: keyPrefix + nextPDFPath)
            }
        }
    }

    @discardableResult
    public func pruneStaleBookmarks(
        workspaceRoot: URL,
        validDocumentPaths: Set<String>
    ) -> Int {
        let rootPath = workspaceRoot.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        var removed = 0
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(keyPrefix) {
            let docPath = String(key.dropFirst(keyPrefix.count))
            guard docPath.hasPrefix(prefix), !validDocumentPaths.contains(docPath) else {
                continue
            }
            defaults.removeObject(forKey: key)
            removed += 1
        }
        return removed
    }
}
