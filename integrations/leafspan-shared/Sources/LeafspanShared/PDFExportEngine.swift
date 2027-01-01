import CoreGraphics
import Foundation
import PDFKit

public enum LeafspanPDFExportMode: String, CaseIterable, Identifiable, Sendable {
    case flattened
    case editable

    public var id: String { rawValue }
}

public enum LeafspanPDFExportPageScope: String, CaseIterable, Identifiable, Sendable {
    case allPages
    case currentPage
    case customRange

    public var id: String { rawValue }
}

public enum LeafspanPDFExportError: LocalizedError, Equatable, Sendable {
    case invalidDocument
    case emptyPageSelection
    case invalidPageRange
    case cloudUnavailable
    case writeFailed

    public var errorDescription: String? {
        switch self {
        case .invalidDocument:
            return "Could not read this PDF document."
        case .emptyPageSelection:
            return "No pages were selected for export."
        case .invalidPageRange:
            return "Enter a valid page range such as 1-3, 5 or 2."
        case .cloudUnavailable:
            return "This file is stored in iCloud and has not finished downloading."
        case .writeFailed:
            return "Could not create PDF export file."
        }
    }
}

/// Platform-neutral PDF export engine shared by macOS and iPadOS.
/// Handles page range parsing, cropBox/rotation/non-zero-origin-safe flattening,
/// editable page extraction, and atomic staged + NSFileCoordinator commits.
public enum LeafspanPDFExportEngine {
    public static let fallbackPageSize = CGSize(width: 612, height: 792)

    public static func parsePageRange(_ raw: String, pageCount: Int) -> ClosedRange<Int>? {
        guard pageCount > 0 else { return nil }
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
        guard !normalized.isEmpty else { return nil }

        let parts = normalized
            .split(separator: "-", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        if parts.count == 1, let single = Int(parts[0]) {
            guard (1...pageCount).contains(single) else { return nil }
            return single...single
        }

        if parts.count == 2, let start = Int(parts[0]), let end = Int(parts[1]) {
            guard (1...pageCount).contains(start), (1...pageCount).contains(end), start <= end else {
                return nil
            }
            return start...end
        }

        return nil
    }

    public static func parsePageIndices(_ raw: String, pageCount: Int) -> [Int]? {
        guard pageCount > 0 else { return nil }
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "，", with: ",")
        guard !normalized.isEmpty else { return nil }

        let segments = normalized.split(separator: ",", omittingEmptySubsequences: false)
        var selected = Set<Int>()
        for segment in segments {
            let trimmedSegment = segment.trimmingCharacters(in: .whitespaces)
            guard !trimmedSegment.isEmpty,
                  let range = parsePageRange(trimmedSegment, pageCount: pageCount)
            else {
                return nil
            }
            for page in range {
                selected.insert(page - 1)
            }
        }
        guard !selected.isEmpty else { return nil }
        return selected.sorted()
    }

    public static func resolvePageIndices(
        scope: LeafspanPDFExportPageScope,
        currentPage: Int,
        customRangeText: String,
        pageCount: Int
    ) throws -> [Int] {
        guard pageCount > 0 else { throw LeafspanPDFExportError.emptyPageSelection }
        switch scope {
        case .allPages:
            return Array(0..<pageCount)
        case .currentPage:
            let clamped = min(max(1, currentPage), pageCount)
            return [clamped - 1]
        case .customRange:
            guard let indices = parsePageIndices(customRangeText, pageCount: pageCount) else {
                throw LeafspanPDFExportError.invalidPageRange
            }
            return indices
        }
    }

    public static func effectiveCropBox(for page: PDFPage) -> CGRect {
        let cropBox = page.bounds(for: .cropBox)
        if cropBox.width > 0 && cropBox.height > 0 {
            return cropBox
        }
        let mediaBox = page.bounds(for: .mediaBox)
        if mediaBox.width > 0 && mediaBox.height > 0 {
            return mediaBox
        }
        return CGRect(origin: .zero, size: fallbackPageSize)
    }

    public static func flattenedPageBox(cropBox: CGRect, rotation: Int) -> CGRect {
        let validBox = (cropBox.width > 0 && cropBox.height > 0)
            ? cropBox
            : CGRect(origin: .zero, size: fallbackPageSize)
        let normalizedRotation = ((rotation % 360) + 360) % 360
        let swapsDimensions = normalizedRotation == 90 || normalizedRotation == 270
        return CGRect(
            origin: .zero,
            size: swapsDimensions
                ? CGSize(width: validBox.height, height: validBox.width)
                : validBox.size
        )
    }

    public static func sanitizedFileName(baseName: String, mode: LeafspanPDFExportMode) -> String {
        let candidate = baseName
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        let stem = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            candidate,
            fallback: "Document"
        )
        let suffix = mode == .flattened ? "-flattened" : "-export"
        return "\(stem)\(suffix).pdf"
    }

    public static func buildEditableDocument(
        from document: PDFDocument,
        pageIndices: [Int],
        includeAnnotations: Bool
    ) throws -> PDFDocument {
        guard !pageIndices.isEmpty else {
            throw LeafspanPDFExportError.emptyPageSelection
        }
        let outputDocument = PDFDocument()
        for sourceIndex in pageIndices {
            guard let sourcePage = document.page(at: sourceIndex),
                  let pageCopy = sourcePage.copy() as? PDFPage
            else {
                throw LeafspanPDFExportError.invalidDocument
            }
            if !includeAnnotations {
                stripAnnotations(from: pageCopy)
            }
            outputDocument.insert(pageCopy, at: outputDocument.pageCount)
        }
        guard outputDocument.pageCount == pageIndices.count else {
            throw LeafspanPDFExportError.invalidDocument
        }
        return outputDocument
    }

    public static func exportPDF(
        document: PDFDocument,
        baseName: String,
        mode: LeafspanPDFExportMode,
        scope: LeafspanPDFExportPageScope,
        currentPage: Int,
        customRangeText: String = "",
        includeAnnotations: Bool = true,
        outputDirectory: URL? = nil
    ) throws -> URL {
        let directory = outputDirectory ?? FileManager.default.temporaryDirectory
        let outputURL = directory.appendingPathComponent(
            sanitizedFileName(baseName: baseName, mode: mode)
        )
        return try exportPDF(
            document: document,
            baseName: baseName,
            mode: mode,
            scope: scope,
            currentPage: currentPage,
            customRangeText: customRangeText,
            includeAnnotations: includeAnnotations,
            outputURL: outputURL
        )
    }

    public static func exportPDF(
        document: PDFDocument,
        baseName: String,
        mode: LeafspanPDFExportMode,
        scope: LeafspanPDFExportPageScope,
        currentPage: Int,
        customRangeText: String = "",
        includeAnnotations: Bool = true,
        outputURL: URL
    ) throws -> URL {
        let pageIndices = try resolvePageIndices(
            scope: scope,
            currentPage: currentPage,
            customRangeText: customRangeText,
            pageCount: document.pageCount
        )
        guard !pageIndices.isEmpty else {
            throw LeafspanPDFExportError.emptyPageSelection
        }

        let directory = outputURL.deletingLastPathComponent()
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
                at: directory,
                withIntermediateDirectories: true,
                fileManager: fm
            )
        }
        let stagingURL = makeStagingURL(in: directory)
        defer { try? fm.removeItem(at: stagingURL) }

        switch mode {
        case .editable:
            return try exportEditablePDF(
                document: document,
                pageIndices: pageIndices,
                includeAnnotations: includeAnnotations,
                stagingURL: stagingURL,
                outputURL: outputURL
            )

        case .flattened:
            return try exportFlattenedPDF(
                document: document,
                baseName: baseName,
                pageIndices: pageIndices,
                includeAnnotations: includeAnnotations,
                stagingURL: stagingURL,
                outputURL: outputURL
            )
        }
    }

    public static func makeStagingURL(in directory: URL) -> URL {
        directory.appendingPathComponent(".leafspan-export-\(UUID().uuidString).pdf")
    }

    public static func commitStagedExport(
        from stagingURL: URL,
        to outputURL: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        let normalizedStaging = stagingURL.standardizedFileURL
        let normalizedOutput = outputURL.standardizedFileURL
        let fileSize = (try? fileManager.attributesOfItem(atPath: normalizedStaging.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard fileSize > 0 else {
            throw LeafspanPDFExportError.writeFailed
        }
        if LeafspanPathSecurity.isSymbolicLink(at: normalizedOutput, fileManager: fileManager) {
            throw LeafspanPDFExportError.writeFailed
        }
        if !fileManager.fileExists(atPath: normalizedOutput.path),
           LeafspanCloudFileInspector.hasEvictedPlaceholder(at: normalizedOutput, fileManager: fileManager) {
            throw LeafspanPDFExportError.cloudUnavailable
        }
        let parent = normalizedOutput.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parent.path) {
            try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
                at: parent,
                withIntermediateDirectories: true,
                fileManager: fileManager
            )
        }
        do {
            try replaceOrMoveStagedFile(from: normalizedStaging, to: normalizedOutput, fileManager: fileManager)
            return outputURL
        } catch let exportError as LeafspanPDFExportError {
            throw exportError
        } catch {
            throw LeafspanPDFExportError.writeFailed
        }
    }

    private static func exportEditablePDF(
        document: PDFDocument,
        pageIndices: [Int],
        includeAnnotations: Bool,
        stagingURL: URL,
        outputURL: URL
    ) throws -> URL {
        let outputDocument = try buildEditableDocument(
            from: document,
            pageIndices: pageIndices,
            includeAnnotations: includeAnnotations
        )
        guard outputDocument.write(to: stagingURL) else {
            throw LeafspanPDFExportError.writeFailed
        }
        return try commitStagedExport(from: stagingURL, to: outputURL)
    }

    private static func exportFlattenedPDF(
        document: PDFDocument,
        baseName: String,
        pageIndices: [Int],
        includeAnnotations: Bool,
        stagingURL: URL,
        outputURL: URL
    ) throws -> URL {
        let auxiliaryInfo: [CFString: Any] = [
            kCGPDFContextTitle: baseName.isEmpty ? "Document" : baseName
        ]
        guard let context = CGContext(stagingURL as CFURL, mediaBox: nil, auxiliaryInfo as CFDictionary) else {
            throw LeafspanPDFExportError.writeFailed
        }

        var pdfClosed = false
        defer {
            if !pdfClosed {
                context.closePDF()
            }
        }

        let whiteColor = CGColor(gray: 1.0, alpha: 1.0)
        var renderedCount = 0
        for sourceIndex in pageIndices {
            guard let sourcePage = document.page(at: sourceIndex) else {
                throw LeafspanPDFExportError.invalidDocument
            }
            let pageToDraw: PDFPage
            if includeAnnotations {
                pageToDraw = sourcePage
            } else {
                guard let copy = sourcePage.copy() as? PDFPage else {
                    throw LeafspanPDFExportError.invalidDocument
                }
                stripAnnotations(from: copy)
                pageToDraw = copy
            }

            let cropBox = effectiveCropBox(for: pageToDraw)
            var outputMediaBox = flattenedPageBox(
                cropBox: cropBox,
                rotation: pageToDraw.rotation
            )
            let pageInfo: [CFString: Any] = [
                kCGPDFContextMediaBox: Data(bytes: &outputMediaBox, count: MemoryLayout<CGRect>.size)
            ]
            context.beginPDFPage(pageInfo as CFDictionary)
            context.saveGState()
            context.setFillColor(whiteColor)
            context.fill(outputMediaBox)
            context.clip(to: outputMediaBox)
            pageToDraw.draw(with: .cropBox, to: context)
            context.restoreGState()
            context.endPDFPage()
            renderedCount += 1
        }

        context.closePDF()
        pdfClosed = true
        guard renderedCount == pageIndices.count, FileManager.default.fileExists(atPath: stagingURL.path) else {
            throw LeafspanPDFExportError.writeFailed
        }
        return try commitStagedExport(from: stagingURL, to: outputURL)
    }

    private static func replaceOrMoveStagedFile(
        from stagingURL: URL,
        to outputURL: URL,
        fileManager: FileManager
    ) throws {
        let performCommit: (URL) throws -> Void = { destination in
            if LeafspanPathSecurity.isSymbolicLink(at: destination, fileManager: fileManager) {
                throw LeafspanPDFExportError.writeFailed
            }
            if fileManager.fileExists(atPath: destination.path) {
                _ = try fileManager.replaceItemAt(
                    destination,
                    withItemAt: stagingURL,
                    backupItemName: nil,
                    options: .usingNewMetadataOnly
                )
            } else {
                if LeafspanCloudFileInspector.hasEvictedPlaceholder(at: destination, fileManager: fileManager) {
                    throw LeafspanPDFExportError.cloudUnavailable
                }
                try fileManager.moveItem(at: stagingURL, to: destination)
            }
        }

        let needsCoordination = LeafspanCloudFileInspector.isCloudBackedURL(outputURL, fileManager: fileManager)
        guard needsCoordination else {
            try performCommit(outputURL)
            return
        }

        var coordinationError: NSError?
        var commitError: Error?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            writingItemAt: outputURL,
            options: [.forReplacing],
            error: &coordinationError
        ) { coordinatedURL in
            do {
                try performCommit(coordinatedURL)
            } catch {
                commitError = error
            }
        }
        if let commitError {
            throw commitError
        }
        if let coordinationError {
            throw coordinationError
        }
    }

    private static func stripAnnotations(from page: PDFPage) {
        let existing = page.annotations
        for annotation in existing {
            page.removeAnnotation(annotation)
        }
    }
}
