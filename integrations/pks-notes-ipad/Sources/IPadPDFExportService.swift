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
    private static func sharedMode(_ mode: IPadPDFExportMode) -> LeafspanPDFExportMode {
        mode == .flattened ? .flattened : .editable
    }

    private static func sharedScope(_ scope: IPadPDFExportPageScope) -> LeafspanPDFExportPageScope {
        switch scope {
        case .allPages: return .allPages
        case .currentPage: return .currentPage
        case .customRange: return .customRange
        }
    }

    private static func mapSharedError(_ error: Error) -> Error {
        guard let shared = error as? LeafspanPDFExportError else { return error }
        switch shared {
        case .invalidDocument: return IPadPDFExportError.invalidDocument
        case .emptyPageSelection: return IPadPDFExportError.emptyPageSelection
        case .invalidPageRange: return IPadPDFExportError.invalidPageRange
        case .cloudUnavailable: return IPadPDFExportError.cloudUnavailable
        case .writeFailed: return IPadPDFExportError.writeFailed
        }
    }

    static func parsePageRange(_ raw: String, pageCount: Int) -> ClosedRange<Int>? {
        LeafspanPDFExportEngine.parsePageRange(raw, pageCount: pageCount)
    }

    static func parsePageIndices(_ raw: String, pageCount: Int) -> [Int]? {
        LeafspanPDFExportEngine.parsePageIndices(raw, pageCount: pageCount)
    }

    static func resolvePageIndices(
        scope: IPadPDFExportPageScope,
        currentPage: Int,
        customRangeText: String,
        pageCount: Int
    ) throws -> [Int] {
        do {
            return try LeafspanPDFExportEngine.resolvePageIndices(
                scope: sharedScope(scope),
                currentPage: currentPage,
                customRangeText: customRangeText,
                pageCount: pageCount
            )
        } catch {
            throw mapSharedError(error)
        }
    }

    static func flattenedPageBox(mediaBox: CGRect, rotation: Int) -> CGRect {
        LeafspanPDFExportEngine.flattenedPageBox(cropBox: mediaBox, rotation: rotation)
    }

    static func sanitizedFileName(baseName: String, mode: IPadPDFExportMode) -> String {
        LeafspanPDFExportEngine.sanitizedFileName(baseName: baseName, mode: sharedMode(mode))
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
        do {
            return try LeafspanPDFExportEngine.exportPDF(
                document: document,
                baseName: baseName,
                mode: sharedMode(mode),
                scope: sharedScope(scope),
                currentPage: currentPage,
                customRangeText: customRangeText,
                includeAnnotations: includeAnnotations,
                outputDirectory: outputDirectory
            )
        } catch {
            throw mapSharedError(error)
        }
    }

    private static func makeStagingURL(in directory: URL) -> URL {
        LeafspanPDFExportEngine.makeStagingURL(in: directory)
    }

    private static func commitStagedExport(from stagingURL: URL, to outputURL: URL) throws -> URL {
        do {
            return try LeafspanPDFExportEngine.commitStagedExport(from: stagingURL, to: outputURL)
        } catch {
            throw mapSharedError(error)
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
