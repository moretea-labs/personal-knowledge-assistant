import CoreGraphics
import Foundation
import PDFKit
import UIKit

enum IPadPDFExportMode: String, CaseIterable, Identifiable, Sendable {
    case flattened
    case editable

    var id: String { rawValue }

    var title: String {
        switch self {
        case .flattened:
            return String(localized: "Flattened PDF")
        case .editable:
            return String(localized: "Editable PDF")
        }
    }

    var subtitle: String {
        switch self {
        case .flattened:
            return String(localized: "Burns highlights, notes, and ink into page content for sharing or printing.")
        case .editable:
            return String(localized: "Keeps PDF annotations editable in compatible readers.")
        }
    }
}

enum IPadPDFExportPageScope: String, CaseIterable, Identifiable, Sendable {
    case allPages
    case currentPage
    case customRange

    var id: String { rawValue }

    var title: String {
        switch self {
        case .allPages:
            return String(localized: "All Pages")
        case .currentPage:
            return String(localized: "Current Page")
        case .customRange:
            return String(localized: "Page Range")
        }
    }
}

enum IPadPDFExportError: LocalizedError, Equatable {
    case invalidDocument
    case emptyPageSelection
    case invalidPageRange
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .invalidDocument:
            return String(localized: "Could not read this PDF document.")
        case .emptyPageSelection:
            return String(localized: "No pages were selected for export.")
        case .invalidPageRange:
            return String(localized: "Enter a valid page range such as 1-3, 5 or 2.")
        case .writeFailed:
            return String(localized: "Could not create PDF export file.")
        }
    }
}

enum IPadPDFExportService {
    static func parsePageRange(_ raw: String, pageCount: Int) -> ClosedRange<Int>? {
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

    static func parsePageIndices(_ raw: String, pageCount: Int) -> [Int]? {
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

    static func resolvePageIndices(
        scope: IPadPDFExportPageScope,
        currentPage: Int,
        customRangeText: String,
        pageCount: Int
    ) throws -> [Int] {
        guard pageCount > 0 else { throw IPadPDFExportError.emptyPageSelection }
        switch scope {
        case .allPages:
            return Array(0..<pageCount)
        case .currentPage:
            let clamped = min(max(1, currentPage), pageCount)
            return [clamped - 1]
        case .customRange:
            guard let indices = parsePageIndices(customRangeText, pageCount: pageCount) else {
                throw IPadPDFExportError.invalidPageRange
            }
            return indices
        }
    }

    static func flattenedPageBox(mediaBox: CGRect, rotation: Int) -> CGRect {
        let validMediaBox = (mediaBox.width > 0 && mediaBox.height > 0)
            ? mediaBox
            : CGRect(x: 0, y: 0, width: 612, height: 792)
        let normalizedRotation = ((rotation % 360) + 360) % 360
        let swapsDimensions = normalizedRotation == 90 || normalizedRotation == 270
        return CGRect(
            origin: .zero,
            size: swapsDimensions
                ? CGSize(width: validMediaBox.height, height: validMediaBox.width)
                : validMediaBox.size
        )
    }

    static func sanitizedFileName(baseName: String, mode: IPadPDFExportMode) -> String {
        let raw = baseName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let stem = raw.isEmpty ? "Document" : raw
        let suffix = mode == .flattened ? "-flattened" : "-export"
        return "\(stem)\(suffix).pdf"
    }

    static func exportPDF(
        document: PDFDocument,
        baseName: String,
        mode: IPadPDFExportMode,
        scope: IPadPDFExportPageScope,
        currentPage: Int,
        customRangeText: String = "",
        includeAnnotations: Bool = true,
        outputDirectory: URL? = nil
    ) throws -> URL {
        let pageIndices = try resolvePageIndices(
            scope: scope,
            currentPage: currentPage,
            customRangeText: customRangeText,
            pageCount: document.pageCount
        )
        guard !pageIndices.isEmpty else {
            throw IPadPDFExportError.emptyPageSelection
        }

        let directory = outputDirectory ?? FileManager.default.temporaryDirectory
        let outputURL = directory.appendingPathComponent(
            sanitizedFileName(baseName: baseName, mode: mode)
        )
        try? FileManager.default.removeItem(at: outputURL)

        switch mode {
        case .editable:
            let outputDocument = PDFDocument()
            for (insertIndex, sourceIndex) in pageIndices.enumerated() {
                guard let sourcePage = document.page(at: sourceIndex),
                      let pageCopy = sourcePage.copy() as? PDFPage
                else {
                    continue
                }
                if !includeAnnotations {
                    stripAnnotations(from: pageCopy)
                }
                outputDocument.insert(pageCopy, at: insertIndex)
            }
            guard outputDocument.pageCount > 0, outputDocument.write(to: outputURL) else {
                throw IPadPDFExportError.writeFailed
            }
            return outputURL

        case .flattened:
            let auxiliaryInfo: [CFString: Any] = [
                kCGPDFContextTitle: baseName.isEmpty ? "Document" : baseName
            ]
            guard let context = CGContext(outputURL as CFURL, mediaBox: nil, auxiliaryInfo as CFDictionary) else {
                throw IPadPDFExportError.writeFailed
            }

            var renderedCount = 0
            for sourceIndex in pageIndices {
                guard let sourcePage = document.page(at: sourceIndex) else { continue }
                let pageToDraw: PDFPage
                if includeAnnotations {
                    pageToDraw = sourcePage
                } else {
                    guard let copy = sourcePage.copy() as? PDFPage else {
                        throw IPadPDFExportError.writeFailed
                    }
                    stripAnnotations(from: copy)
                    pageToDraw = copy
                }

                var outputMediaBox = flattenedPageBox(
                    mediaBox: pageToDraw.bounds(for: .mediaBox),
                    rotation: pageToDraw.rotation
                )
                let pageInfo: [CFString: Any] = [
                    kCGPDFContextMediaBox: Data(bytes: &outputMediaBox, count: MemoryLayout<CGRect>.size)
                ]
                context.beginPDFPage(pageInfo as CFDictionary)
                context.saveGState()
                context.setFillColor(UIColor.white.cgColor)
                context.fill(outputMediaBox)
                pageToDraw.draw(with: .mediaBox, to: context)
                context.restoreGState()
                context.endPDFPage()
                renderedCount += 1
            }

            context.closePDF()
            guard renderedCount > 0, FileManager.default.fileExists(atPath: outputURL.path) else {
                throw IPadPDFExportError.writeFailed
            }
            return outputURL
        }
    }

    private static func stripAnnotations(from page: PDFPage) {
        let existing = page.annotations
        for annotation in existing {
            page.removeAnnotation(annotation)
        }
    }

    @MainActor
    @discardableResult
    static func presentPrint(
        url: URL,
        jobName: String,
        completion: ((Bool, Error?) -> Void)? = nil
    ) -> Bool {
        guard UIPrintInteractionController.isPrintingAvailable else {
            return false
        }
        let printInfo = UIPrintInfo(dictionary: nil)
        printInfo.outputType = .general
        printInfo.jobName = jobName.isEmpty ? url.deletingPathExtension().lastPathComponent : jobName

        let controller = UIPrintInteractionController.shared
        controller.printInfo = printInfo
        controller.printingItem = url
        controller.present(animated: true) { _, completed, error in
            completion?(completed, error)
        }
        return true
    }
}
