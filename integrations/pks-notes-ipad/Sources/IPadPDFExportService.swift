import CoreGraphics
import Foundation
import LeafspanShared
import PDFKit
import PencilKit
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
    case cloudUnavailable
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .invalidDocument:
            return String(localized: "Could not read this PDF document.")
        case .emptyPageSelection:
            return String(localized: "No pages were selected for export.")
        case .invalidPageRange:
            return String(localized: "Enter a valid page range such as 1-3, 5 or 2.")
        case .cloudUnavailable:
            return String(localized: "This file is stored in iCloud and has not finished downloading.")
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
        let stagingURL = makeStagingURL(in: directory)
        defer { try? FileManager.default.removeItem(at: stagingURL) }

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

    private static func exportEditablePDF(
        document: PDFDocument,
        pageIndices: [Int],
        includeAnnotations: Bool,
        stagingURL: URL,
        outputURL: URL
    ) throws -> URL {
        let outputDocument = PDFDocument()
        for sourceIndex in pageIndices {
            guard let sourcePage = document.page(at: sourceIndex),
                  let pageCopy = sourcePage.copy() as? PDFPage
            else {
                throw IPadPDFExportError.invalidDocument
            }
            if !includeAnnotations {
                stripAnnotations(from: pageCopy)
            }
            outputDocument.insert(pageCopy, at: outputDocument.pageCount)
        }
        guard outputDocument.pageCount == pageIndices.count, outputDocument.write(to: stagingURL) else {
            throw IPadPDFExportError.writeFailed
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
            throw IPadPDFExportError.writeFailed
        }

        var pdfClosed = false
        defer {
            if !pdfClosed {
                context.closePDF()
            }
        }

        var renderedCount = 0
        for sourceIndex in pageIndices {
            guard let sourcePage = document.page(at: sourceIndex) else {
                throw IPadPDFExportError.invalidDocument
            }
            let pageToDraw: PDFPage
            if includeAnnotations {
                pageToDraw = sourcePage
            } else {
                guard let copy = sourcePage.copy() as? PDFPage else {
                    throw IPadPDFExportError.invalidDocument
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
        pdfClosed = true
        guard renderedCount == pageIndices.count, FileManager.default.fileExists(atPath: stagingURL.path) else {
            throw IPadPDFExportError.writeFailed
        }
        return try commitStagedExport(from: stagingURL, to: outputURL)
    }

    private static func makeStagingURL(in directory: URL) -> URL {
        directory.appendingPathComponent(".leafspan-export-\(UUID().uuidString).pdf")
    }

    private static func commitStagedExport(from stagingURL: URL, to outputURL: URL) throws -> URL {
        let fm = FileManager.default
        let normalizedStaging = stagingURL.standardizedFileURL
        let normalizedOutput = outputURL.standardizedFileURL
        let fileSize = (try? fm.attributesOfItem(atPath: normalizedStaging.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard fileSize > 0 else {
            throw IPadPDFExportError.writeFailed
        }
        if LeafspanPathSecurity.isSymbolicLink(at: normalizedOutput, fileManager: fm) {
            throw IPadPDFExportError.writeFailed
        }
        if !fm.fileExists(atPath: normalizedOutput.path),
           LeafspanCloudFileInspector.hasEvictedPlaceholder(at: normalizedOutput, fileManager: fm) {
            throw IPadPDFExportError.cloudUnavailable
        }
        let parent = normalizedOutput.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            try LeafspanCoordinatedFileIO.coordinatedCreateDirectory(
                at: parent,
                withIntermediateDirectories: true,
                fileManager: fm
            )
        }
        do {
            try replaceOrMoveStagedFile(from: normalizedStaging, to: normalizedOutput, fileManager: fm)
            return outputURL
        } catch let exportError as IPadPDFExportError {
            throw exportError
        } catch {
            throw IPadPDFExportError.writeFailed
        }
    }

    private static func replaceOrMoveStagedFile(
        from stagingURL: URL,
        to outputURL: URL,
        fileManager: FileManager
    ) throws {
        let performCommit: (URL) throws -> Void = { destination in
            if LeafspanPathSecurity.isSymbolicLink(at: destination, fileManager: fileManager) {
                throw IPadPDFExportError.writeFailed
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
                    throw IPadPDFExportError.cloudUnavailable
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

    // MARK: - Handwritten Notebook PDF Export

    struct HandwrittenPageColor: Sendable, Equatable {
        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat
        let alpha: CGFloat

        init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1.0) {
            self.red = red
            self.green = green
            self.blue = blue
            self.alpha = alpha
        }

        init(uiColor: UIColor) {
            var r: CGFloat = 1
            var g: CGFloat = 1
            var b: CGFloat = 1
            var a: CGFloat = 1
            uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
            self.red = r
            self.green = g
            self.blue = b
            self.alpha = a
        }

        var cgColor: CGColor {
            CGColor(red: red, green: green, blue: blue, alpha: alpha)
        }

        func withOpacity(_ factor: CGFloat) -> CGColor {
            CGColor(red: red, green: green, blue: blue, alpha: max(0, min(1, alpha * factor)))
        }
    }

    struct HandwrittenPageInput: Sendable {
        let size: CGSize
        let template: LeafspanInkPaperTemplate
        let backgroundColor: HandwrittenPageColor
        let patternColor: HandwrittenPageColor
        let drawingPayload: Data
        let nodes: [LeafspanCanvasNode]
        let connectors: [LeafspanCanvasConnector]
        let customBackgroundPDFData: Data?

        init(
            size: CGSize,
            template: LeafspanInkPaperTemplate,
            backgroundColor: HandwrittenPageColor,
            patternColor: HandwrittenPageColor,
            drawingPayload: Data,
            nodes: [LeafspanCanvasNode],
            connectors: [LeafspanCanvasConnector],
            customBackgroundPDFData: Data? = nil
        ) {
            self.size = size
            self.template = template
            self.backgroundColor = backgroundColor
            self.patternColor = patternColor
            self.drawingPayload = drawingPayload
            self.nodes = nodes
            self.connectors = connectors
            self.customBackgroundPDFData = customBackgroundPDFData
        }
    }

    @discardableResult
    static func drawPDFBackground(
        in context: CGContext,
        rect: CGRect,
        pdfData: Data
    ) -> Bool {
        guard let provider = CGDataProvider(data: pdfData as CFData),
              let doc = CGPDFDocument(provider),
              let page = doc.page(at: 1) else {
            return false
        }
        let mediaBox = page.getBoxRect(.mediaBox)
        guard mediaBox.width > 0, mediaBox.height > 0, rect.width > 0, rect.height > 0 else {
            return false
        }
        let scale = min(rect.width / mediaBox.width, rect.height / mediaBox.height)
        let drawWidth = mediaBox.width * scale
        let drawHeight = mediaBox.height * scale
        let drawX = rect.minX + (rect.width - drawWidth) * 0.5
        let drawY = rect.minY + (rect.height - drawHeight) * 0.5

        context.saveGState()
        context.clip(to: rect)
        // Undo the top-left flip so CGPDFPage renders upright.
        context.translateBy(x: drawX, y: drawY + drawHeight)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -mediaBox.minX, y: -mediaBox.minY)
        context.drawPDFPage(page)
        context.restoreGState()
        return true
    }

    static func drawPaperPattern(
        in context: CGContext,
        rect: CGRect,
        template: LeafspanInkPaperTemplate,
        color: HandwrittenPageColor
    ) {
        context.saveGState()
        defer { context.restoreGState() }

        switch template {
        case .blank:
            break
        case .dotGrid:
            let step: CGFloat = 28
            let dotR: CGFloat = 1.0
            context.setFillColor(color.cgColor)
            var y = rect.minY + step
            while y < rect.maxY {
                var x = rect.minX + step
                while x < rect.maxX {
                    context.fillEllipse(in: CGRect(x: x - dotR, y: y - dotR, width: dotR * 2, height: dotR * 2))
                    x += step
                }
                y += step
            }
        case .lined:
            let step: CGFloat = 34
            let insetX: CGFloat = 20
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(0.75)
            context.beginPath()
            var y = rect.minY + step * 1.6
            let endY = rect.maxY - step * 0.5
            while y < endY {
                context.move(to: CGPoint(x: rect.minX + insetX, y: y))
                context.addLine(to: CGPoint(x: rect.maxX - insetX, y: y))
                y += step
            }
            context.strokePath()
        case .grid:
            let step: CGFloat = 28
            context.setStrokeColor(color.withOpacity(0.75))
            context.setLineWidth(0.6)
            context.beginPath()
            var x = rect.minX + step
            while x < rect.maxX {
                context.move(to: CGPoint(x: x, y: rect.minY))
                context.addLine(to: CGPoint(x: x, y: rect.maxY))
                x += step
            }
            var y = rect.minY + step
            while y < rect.maxY {
                context.move(to: CGPoint(x: rect.minX, y: y))
                context.addLine(to: CGPoint(x: rect.maxX, y: y))
                y += step
            }
            context.strokePath()
        case .cornell:
            let step: CGFloat = 32
            let headerY = rect.minY + rect.height * 0.10
            let summaryY = rect.maxY - rect.height * 0.16
            let cueX = rect.minX + rect.width * 0.28
            let insetX: CGFloat = 20

            context.setStrokeColor(color.withOpacity(0.8))
            context.setLineWidth(0.7)
            context.beginPath()
            var y = headerY + step
            while y < summaryY - step * 0.3 {
                context.move(to: CGPoint(x: rect.minX + insetX, y: y))
                context.addLine(to: CGPoint(x: rect.maxX - insetX, y: y))
                y += step
            }
            context.strokePath()

            context.setStrokeColor(color.withOpacity(1.25))
            context.setLineWidth(1.15)
            context.beginPath()
            context.move(to: CGPoint(x: rect.minX + insetX, y: headerY))
            context.addLine(to: CGPoint(x: rect.maxX - insetX, y: headerY))
            context.move(to: CGPoint(x: rect.minX + insetX, y: summaryY))
            context.addLine(to: CGPoint(x: rect.maxX - insetX, y: summaryY))
            context.move(to: CGPoint(x: cueX, y: headerY))
            context.addLine(to: CGPoint(x: cueX, y: summaryY))
            context.strokePath()
        }
    }

    static func exportNotebookPDF(
        pages: [HandwrittenPageInput],
        baseName: String,
        scope: IPadPDFExportPageScope,
        currentPage: Int,
        customRangeText: String = "",
        includePaperTemplate: Bool = true,
        outputDirectory: URL? = nil
    ) throws -> URL {
        let pageIndices = try resolvePageIndices(
            scope: scope,
            currentPage: currentPage,
            customRangeText: customRangeText,
            pageCount: pages.count
        )
        guard !pageIndices.isEmpty else {
            throw IPadPDFExportError.emptyPageSelection
        }

        let directory = outputDirectory ?? FileManager.default.temporaryDirectory
        let outputURL = directory.appendingPathComponent(
            sanitizedFileName(baseName: baseName, mode: .flattened)
        )
        let stagingURL = makeStagingURL(in: directory)
        defer { try? FileManager.default.removeItem(at: stagingURL) }

        let auxiliaryInfo: [CFString: Any] = [
            kCGPDFContextTitle: baseName.isEmpty ? "Document" : baseName
        ]
        guard let pdfContext = CGContext(stagingURL as CFURL, mediaBox: nil, auxiliaryInfo as CFDictionary) else {
            throw IPadPDFExportError.writeFailed
        }

        var pdfClosed = false
        defer {
            if !pdfClosed {
                pdfContext.closePDF()
            }
        }

        var renderedCount = 0
        for sourceIndex in pageIndices {
            let page = pages[sourceIndex]
            let drawing: PKDrawing?
            if page.drawingPayload.isEmpty {
                drawing = nil
            } else {
                do {
                    drawing = try PKDrawing(data: page.drawingPayload)
                } catch {
                    throw IPadPDFExportError.invalidDocument
                }
            }
            renderNotebookPage(
                page,
                drawing: drawing,
                in: pdfContext,
                includePaperTemplate: includePaperTemplate
            )
            renderedCount += 1
        }

        pdfContext.closePDF()
        pdfClosed = true
        guard renderedCount == pageIndices.count, FileManager.default.fileExists(atPath: stagingURL.path) else {
            throw IPadPDFExportError.writeFailed
        }
        return try commitStagedExport(from: stagingURL, to: outputURL)
    }

    private static func renderNotebookPage(
        _ page: HandwrittenPageInput,
        drawing: PKDrawing?,
        in pdfContext: CGContext,
        includePaperTemplate: Bool
    ) {
        let validSize = CGSize(
            width: page.size.width > 0 ? page.size.width : 612,
            height: page.size.height > 0 ? page.size.height : 792
        )
        let pageRect = CGRect(origin: .zero, size: validSize)

        autoreleasepool {
            var mediaBox = pageRect
            let boxData = Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)
            pdfContext.beginPDFPage([kCGPDFContextMediaBox as String: boxData] as CFDictionary)
            pdfContext.saveGState()
            pdfContext.translateBy(x: 0, y: validSize.height)
            pdfContext.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(pdfContext)

            if includePaperTemplate {
                pdfContext.setFillColor(page.backgroundColor.cgColor)
                pdfContext.fill(pageRect)
                let drewCustomPDF = page.customBackgroundPDFData.map {
                    drawPDFBackground(in: pdfContext, rect: pageRect, pdfData: $0)
                } ?? false
                if !drewCustomPDF {
                    drawPaperPattern(
                        in: pdfContext,
                        rect: pageRect,
                        template: page.template,
                        color: page.patternColor
                    )
                }
            } else {
                UIColor.white.setFill()
                pdfContext.fill(pageRect)
            }

            if let drawing {
                let inkScale: CGFloat = validSize.width > 2000 ? 1.0 : 2.0
                let inkImage = drawing.image(from: pageRect, scale: inkScale)
                inkImage.draw(in: pageRect)
            }

            if !page.nodes.isEmpty || !page.connectors.isEmpty {
                LeafspanSketchCGContextRenderer.drawDiagram(
                    nodes: page.nodes,
                    connectors: page.connectors,
                    in: pdfContext,
                    scale: 1.0,
                    originOffset: .zero,
                    compactThumbnail: false
                )
            }

            UIGraphicsPopContext()
            pdfContext.restoreGState()
            pdfContext.endPDFPage()
        }
    }
}
