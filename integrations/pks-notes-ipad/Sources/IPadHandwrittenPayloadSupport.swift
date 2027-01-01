import LeafspanShared
import PDFKit
import PencilKit
import SwiftUI
import UIKit
import Vision

struct IPadInkPagePayloadCache {
    let maxEntries: Int
    private var payloads: [LeafspanInkLayerID: Data] = [:]
    private var order: [LeafspanInkLayerID] = []

    init(maxEntries: Int = 6) {
        self.maxEntries = max(1, maxEntries)
    }

    func contains(layerID: LeafspanInkLayerID) -> Bool {
        payloads[layerID] != nil
    }

    func snapshot() -> [LeafspanInkLayerID: Data] {
        payloads
    }

    mutating func payload(for layerID: LeafspanInkLayerID) -> Data? {
        guard let value = payloads[layerID] else { return nil }
        touch(layerID)
        return value
    }

    mutating func set(_ payload: Data, for layerID: LeafspanInkLayerID) {
        payloads[layerID] = payload
        touch(layerID)
        while order.count > maxEntries {
            let evicted = order.removeFirst()
            payloads.removeValue(forKey: evicted)
        }
    }

    mutating func remove(layerID: LeafspanInkLayerID) {
        payloads.removeValue(forKey: layerID)
        order.removeAll { $0 == layerID }
    }

    mutating func removeAll() {
        payloads.removeAll()
        order.removeAll()
    }

    private mutating func touch(_ layerID: LeafspanInkLayerID) {
        order.removeAll { $0 == layerID }
        order.append(layerID)
    }

    static func neighborIndices(around currentIndex: Int, pageCount: Int) -> [Int] {
        guard pageCount > 0 else { return [] }
        return [currentIndex - 1, currentIndex + 1].filter { $0 >= 0 && $0 < pageCount }
    }
}

enum IPadInkPagePayloadLoadResult: Equatable {
    case loaded(Data)
    case failed(message: String, isCloudEvicted: Bool)
}

enum IPadInkPagePayloadLoader {
    static func fetchPayload(
        load: () async throws -> Data?
    ) async -> IPadInkPagePayloadLoadResult {
        do {
            let payload = try await load() ?? Data()
            return .loaded(payload)
        } catch let failure as LeafspanInkPackageStore.Failure where failure == .cloudPlaceholderEvicted {
            return .failed(
                message: String(localized: "This page's ink is stored in iCloud and not yet downloaded."),
                isCloudEvicted: true
            )
        } catch {
            return .failed(
                message: error.localizedDescription,
                isCloudEvicted: false
            )
        }
    }

    static func shouldClearIntegrityReport(
        currentReport: LeafspanInkPackageIntegrityReport?,
        reverifiedReport: LeafspanInkPackageIntegrityReport?
    ) -> Bool {
        guard currentReport != nil, let reverifiedReport else { return false }
        return reverifiedReport.isComplete
    }

    static func reconcileIntegrityReportAfterPageLoad(
        currentReport: LeafspanInkPackageIntegrityReport?,
        verifyIntegrity: () async throws -> LeafspanInkPackageIntegrityReport
    ) async -> LeafspanInkPackageIntegrityReport? {
        guard let currentReport else { return nil }
        guard let reverified = try? await verifyIntegrity() else { return currentReport }
        return shouldClearIntegrityReport(currentReport: currentReport, reverifiedReport: reverified)
            ? nil
            : reverified
    }
}

enum IPadHandwrittenPageTurnAction: Equatable {
    case none
    case previousPage(targetIndex: Int)
    case nextPage(targetIndex: Int)
    case appendNewPage
}

enum IPadHandwrittenPageTurnPolicy {
    static let swipeDistanceThreshold: CGFloat = 72
    static let predictedSwipeThreshold: CGFloat = 140
    static let pullToAddDistanceThreshold: CGFloat = 96

    static func resolveHorizontalSwipe(
        translationX: CGFloat,
        translationY: CGFloat,
        predictedTranslationX: CGFloat,
        currentIndex: Int,
        pageCount: Int,
        canAppendPage: Bool,
        isInfiniteCanvas: Bool
    ) -> IPadHandwrittenPageTurnAction {
        guard !isInfiniteCanvas, pageCount > 0 else { return .none }
        let absX = abs(translationX)
        let absY = abs(translationY)
        guard absX > absY * 1.35 else { return .none }
        let qualifiesLeft = translationX <= -swipeDistanceThreshold || predictedTranslationX <= -predictedSwipeThreshold
        let qualifiesRight = translationX >= swipeDistanceThreshold || predictedTranslationX >= predictedSwipeThreshold
        if qualifiesRight {
            return currentIndex > 0 ? .previousPage(targetIndex: currentIndex - 1) : .none
        }
        if qualifiesLeft {
            if currentIndex + 1 < pageCount {
                return .nextPage(targetIndex: currentIndex + 1)
            }
            if canAppendPage && (translationX <= -pullToAddDistanceThreshold || predictedTranslationX <= -predictedSwipeThreshold) {
                return .appendNewPage
            }
        }
        return .none
    }

    static func edgePullProgress(
        translationX: CGFloat,
        translationY: CGFloat,
        currentIndex: Int,
        pageCount: Int,
        canAppendPage: Bool,
        isInfiniteCanvas: Bool
    ) -> Double {
        guard !isInfiniteCanvas,
              canAppendPage,
              pageCount > 0,
              currentIndex == pageCount - 1,
              translationX < 0,
              abs(translationX) > abs(translationY) * 1.25 else {
            return 0
        }
        return min(1, max(0, Double(-translationX / pullToAddDistanceThreshold)))
    }
}

extension LeafspanInkPaperTemplate {
    var localizedTitle: String {
        switch self {
        case .dotGrid: String(localized: "Dot Grid")
        case .lined: String(localized: "Lined")
        case .grid: String(localized: "Grid")
        case .cornell: String(localized: "Cornell")
        case .blank: String(localized: "Blank")
        }
    }

    var symbolName: String {
        switch self {
        case .dotGrid: "circle.grid.3x3"
        case .lined: "line.3.horizontal"
        case .grid: "squareshape.split.3x3"
        case .cornell: "rectangle.split.2x1"
        case .blank: "rectangle"
        }
    }
}

extension LeafspanInkPaperColorStyle {
    var localizedTitle: String {
        switch self {
        case .theme: String(localized: "Theme")
        case .ivory: String(localized: "Ivory")
        case .white: String(localized: "White")
        case .coolGray: String(localized: "Cool Gray")
        case .dark: String(localized: "Dark")
        }
    }

    func canvasColor(for theme: IPadActiveTheme) -> Color {
        switch self {
        case .theme: theme.canvas
        case .ivory: Color(red: 0.985, green: 0.968, blue: 0.925)
        case .white: Color.white
        case .coolGray: Color(red: 0.945, green: 0.953, blue: 0.965)
        case .dark: Color(red: 0.118, green: 0.125, blue: 0.141)
        }
    }

    func patternColor(for theme: IPadActiveTheme) -> Color {
        switch self {
        case .theme: theme.hairline.opacity(0.9)
        case .ivory: Color(red: 0.56, green: 0.50, blue: 0.40).opacity(0.28)
        case .white: Color.black.opacity(0.14)
        case .coolGray: Color(red: 0.35, green: 0.40, blue: 0.48).opacity(0.22)
        case .dark: Color.white.opacity(0.16)
        }
    }

    var swatchSymbolName: String {
        self == .theme ? "circle.lefthalf.filled" : "circle.fill"
    }
}

enum IPadHandwrittenToolStyleHelper {
    static func inkSwatchLabel(for name: String) -> String {
        switch name {
        case "Ink": return String(localized: "Ink Black")
        case "Blue": return String(localized: "Blue")
        case "Emerald": return String(localized: "Green")
        case "Amber": return String(localized: "Orange")
        case "Crimson": return String(localized: "Red")
        case "Violet": return String(localized: "Violet")
        default: return name
        }
    }

    static func inkStrokeLabel(for tier: Int) -> String {
        switch tier {
        case 0: return String(localized: "Fine Stroke")
        case 1: return String(localized: "Medium Stroke")
        default: return String(localized: "Bold Stroke")
        }
    }

    static func inkBrushLabel(for style: LeafspanInkBrushStyle) -> String {
        switch style {
        case .ballpoint:
            return String(localized: "Ballpoint")
        case .fountainPen:
            return String(localized: "Fountain Pen")
        case .pencil:
            return String(localized: "Pencil")
        case .watercolor:
            return String(localized: "Watercolor")
        case .monoline:
            return String(localized: "Monoline")
        }
    }

    static func inkSwatches(for colorScheme: ColorScheme) -> [(name: String, color: LeafspanInkColor, display: Color)] {
        let primaryInk: LeafspanInkColor = colorScheme == .dark
            ? LeafspanInkColor(red: 0.92, green: 0.93, blue: 0.95)
            : LeafspanInkColor(red: 0.14, green: 0.16, blue: 0.20)
        return [
            ("Ink", primaryInk, Color(red: primaryInk.red, green: primaryInk.green, blue: primaryInk.blue)),
            ("Blue", LeafspanInkColor(red: 0.18, green: 0.36, blue: 0.58), Color(red: 0.18, green: 0.36, blue: 0.58)),
            ("Emerald", LeafspanInkColor(red: 0.16, green: 0.52, blue: 0.41), Color(red: 0.16, green: 0.52, blue: 0.41)),
            ("Amber", LeafspanInkColor(red: 0.78, green: 0.44, blue: 0.16), Color(red: 0.78, green: 0.44, blue: 0.16)),
            ("Crimson", LeafspanInkColor(red: 0.76, green: 0.25, blue: 0.25), Color(red: 0.76, green: 0.25, blue: 0.25)),
            ("Violet", LeafspanInkColor(red: 0.44, green: 0.32, blue: 0.72), Color(red: 0.44, green: 0.32, blue: 0.72)),
        ]
    }

    static func presetDisplayName(_ preset: LeafspanInkPaperPreset) -> String {
        switch preset {
        case .a4: return "A4"
        case .a3: return "A3"
        case .b5: return "B5"
        case .widescreen16x9: return "16:9"
        case .infinite: return String(localized: "Infinite")
        }
    }

    static func paperSizeLabel(for descriptor: LeafspanInkDocumentDescriptor?, isCompact: Bool) -> String {
        guard let descriptor else { return "A4" }
        if descriptor.canvasMode == .infinite {
            return String(localized: "Infinite")
        }
        let sizeTag: String
        switch descriptor.paperPreset {
        case .a4: sizeTag = "A4"
        case .a3: sizeTag = "A3"
        case .b5: sizeTag = "B5"
        case .widescreen16x9: sizeTag = "16:9"
        case .infinite: return String(localized: "Infinite")
        }
        if isCompact { return sizeTag }
        let orientTag = descriptor.orientation == .landscape
            ? String(localized: "Landscape")
            : String(localized: "Portrait")
        return "\(sizeTag) · \(orientTag)"
    }

    static func brushPresetLabel(
        for preset: LeafspanInkBrushPreset,
        swatches: [(name: String, color: LeafspanInkColor, display: Color)]
    ) -> String {
        let safeIdx = min(max(preset.swatchIndex, 0), max(0, swatches.count - 1))
        let colorName = swatches.isEmpty ? "" : inkSwatchLabel(for: swatches[safeIdx].name)
        let widthName = inkStrokeLabel(for: preset.widthTier)
        let toolName = preset.kind == .highlighter
            ? String(localized: "Highlighter")
            : inkBrushLabel(for: preset.brushStyle)
        return "\(toolName) · \(colorName) · \(widthName)"
    }
}

enum IPadHandwrittenCompositeRenderer {
    static func renderCompositePageImage(
        page: LeafspanInkPageDescriptor,
        payload: Data,
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector]
    ) async -> UIImage {
        let size = CGSize(
            width: max(320, page.coordinateSpace.canvasSize.width),
            height: max(320, page.coordinateSpace.canvasSize.height)
        )
        let inkRenderer = IPadPencilKitInkPreviewRenderer()
        let inkImage: UIImage?
        if !payload.isEmpty,
           let pngData = try? await inkRenderer.render(
               payload: payload,
               format: .pencilKitDrawingV1,
               page: page,
               output: .png
           ) {
            inkImage = UIImage(data: pngData)
        } else {
            inkImage = nil
        }

        return await Task.detached(priority: .userInitiated) {
            let format = UIGraphicsImageRendererFormat()
            format.scale = size.width > 2000 ? 1.0 : 2.0
            let renderer = UIGraphicsImageRenderer(size: size, format: format)
            return renderer.image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))

                if let inkImage {
                    inkImage.draw(in: CGRect(origin: .zero, size: size))
                }

                LeafspanSketchCGContextRenderer.drawDiagram(
                    nodes: nodes,
                    connectors: connectors,
                    in: ctx.cgContext,
                    scale: 1.0,
                    originOffset: .zero,
                    compactThumbnail: false
                )
            }
        }.value
    }

    static func writeCompositePagePNG(
        page: LeafspanInkPageDescriptor,
        payload: Data,
        nodes: [LeafspanCanvasNode],
        connectors: [LeafspanCanvasConnector],
        noteURL: URL,
        pageNumber: Int
    ) async throws -> URL {
        let image = await renderCompositePageImage(
            page: page,
            payload: payload,
            nodes: nodes,
            connectors: connectors
        )
        try Task.checkCancellation()
        return try await Task.detached(priority: .userInitiated) { () throws -> URL in
            try Task.checkCancellation()
            guard let data = image.pngData(), !data.isEmpty else {
                throw CocoaError(.fileWriteUnknown)
            }
            let exportDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("LeafspanHandwrittenExports", isDirectory: true)
            try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
            let safeBase = LeafspanWorkspacePathUtilities.sanitizedPathComponent(
                noteURL.deletingPathExtension().lastPathComponent,
                fallback: "Leafspan-Note"
            )
            let candidateURL = exportDir.appendingPathComponent("\(safeBase)-p\(pageNumber).png")
            guard !LeafspanPathSecurity.isSymbolicLink(at: candidateURL) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: candidateURL)
            return candidateURL
        }.value
    }
}

struct IPadImportedCustomPDFTemplate {
    let name: String
    let data: Data
    let firstPage: PDFPage
}

enum IPadCustomPDFTemplateLoader {
    /// Safely validates and loads a user-picked PDF background template, rejecting symlinks,
    /// password-locked PDFs, and oversized files while hydrating evicted iCloud items and
    /// stripping `.icloud` placeholder wrappers from the persisted template name.
    static func loadTemplate(
        from sourceURL: URL,
        fileManager: FileManager = .default,
        readData: (URL) throws -> Data = { try IPadCoordinatedFileReader.readData(from: $0) }
    ) throws -> IPadImportedCustomPDFTemplate {
        let candidate = sourceURL.standardizedFileURL
        let accessed = candidate.startAccessingSecurityScopedResource()
        defer {
            if accessed { candidate.stopAccessingSecurityScopedResource() }
        }

        guard !LeafspanPathSecurity.isSymbolicLink(at: candidate, fileManager: fileManager) else {
            throw LeafspanInkPackageStore.Failure.invalidTemplatePDF
        }

        let logicalURL: URL
        let isEvictedStubURL: Bool
        if let logicalFilename = LeafspanCloudFileInspector.logicalFilename(
            forEvictedPlaceholderNamed: candidate.lastPathComponent
        ) {
            logicalURL = candidate.deletingLastPathComponent()
                .appendingPathComponent(logicalFilename, isDirectory: false)
            isEvictedStubURL = true
        } else {
            logicalURL = candidate
            isEvictedStubURL = false
        }

        if logicalURL != candidate,
           LeafspanPathSecurity.isSymbolicLink(at: logicalURL, fileManager: fileManager) {
            throw LeafspanInkPackageStore.Failure.invalidTemplatePDF
        }

        let wasEvictedBeforeRead = isEvictedStubURL
            || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: logicalURL, fileManager: fileManager)
            || LeafspanCloudFileInspector.isDataless(logicalURL)

        if isEvictedStubURL && !fileManager.fileExists(atPath: logicalURL.path) {
            try? fileManager.startDownloadingUbiquitousItem(at: candidate)
            throw LeafspanInkPackageStore.Failure.cloudPlaceholderEvicted
        }

        if fileManager.fileExists(atPath: logicalURL.path),
           !LeafspanCloudFileInspector.isDataless(logicalURL) {
            let values = try? logicalURL.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            )
            guard values?.isSymbolicLink != true, values?.isRegularFile == true else {
                throw LeafspanInkPackageStore.Failure.invalidTemplatePDF
            }
            if let size = values?.fileSize,
               size > LeafspanInkPackageStore.maxBackgroundTemplateBytes {
                throw LeafspanInkPackageStore.Failure.templateTooLarge
            }
        }

        let data: Data
        do {
            data = try readData(logicalURL)
        } catch let failure as LeafspanInkPackageStore.Failure {
            throw failure
        } catch {
            if wasEvictedBeforeRead
                || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: logicalURL, fileManager: fileManager) {
                throw LeafspanInkPackageStore.Failure.cloudPlaceholderEvicted
            }
            throw error
        }

        guard data.count <= LeafspanInkPackageStore.maxBackgroundTemplateBytes else {
            throw LeafspanInkPackageStore.Failure.templateTooLarge
        }
        guard !data.isEmpty,
              data.starts(with: Array("%PDF-".utf8)),
              let doc = PDFDocument(data: data),
              !doc.isLocked,
              let page = doc.page(at: 0) else {
            throw LeafspanInkPackageStore.Failure.invalidTemplatePDF
        }

        return IPadImportedCustomPDFTemplate(
            name: logicalURL.lastPathComponent,
            data: data,
            firstPage: page
        )
    }

    static func localizedErrorMessage(for error: Error) -> String {
        guard let failure = error as? LeafspanInkPackageStore.Failure else {
            return String(localized: "Could not import PDF template.")
        }
        switch failure {
        case .templateTooLarge:
            return String(localized: "PDF template exceeds the 25 MB limit.")
        case .cloudPlaceholderEvicted:
            return String(localized: "This file is stored in iCloud and has not finished downloading.")
        default:
            return String(localized: "Could not import PDF template.")
        }
    }
}

enum IPadHandwrittenAsyncActionPolicy {
    static func matchesContext(
        expectedURL: URL,
        currentURL: URL,
        expectedGeneration: Int,
        currentGeneration: Int,
        expectedRoot: URL?,
        currentRoot: URL?
    ) -> Bool {
        LeafspanWorkspacePathUtilities.isSamePath(expectedURL, currentURL)
            && expectedGeneration == currentGeneration
            && LeafspanWorkspacePathUtilities.isSamePath(expectedRoot, currentRoot)
    }

    static func canStartPageExport(
        isProtected: Bool,
        isExporting: Bool,
        suppressDisappearSave: Bool,
        hasLoadedPage: Bool,
        hasPageLoadError: Bool,
        hasValidPage: Bool
    ) -> Bool {
        !isProtected
            && !isExporting
            && !suppressDisappearSave
            && hasLoadedPage
            && !hasPageLoadError
            && hasValidPage
    }

    static func canCommitPackageMutation(
        isCancelled: Bool,
        expectedURL: URL,
        currentURL: URL,
        expectedGeneration: Int,
        currentGeneration: Int,
        expectedRoot: URL?,
        currentRoot: URL?,
        suppressDisappearSave: Bool,
        isProtected: Bool
    ) -> Bool {
        !isCancelled
            && !suppressDisappearSave
            && !isProtected
            && matchesContext(
                expectedURL: expectedURL,
                currentURL: currentURL,
                expectedGeneration: expectedGeneration,
                currentGeneration: currentGeneration,
                expectedRoot: expectedRoot,
                currentRoot: currentRoot
            )
    }

    static func canStartTemplateImport(
        isProtected: Bool,
        isReadOnly: Bool,
        suppressDisappearSave: Bool
    ) -> Bool {
        !isProtected && !isReadOnly && !suppressDisappearSave
    }

    static func canApplyPackageLoadResult(
        isCancelled: Bool,
        expectedURL: URL,
        currentURL: URL,
        expectedGeneration: Int,
        currentGeneration: Int,
        expectedRoot: URL?,
        currentRoot: URL?
    ) -> Bool {
        !isCancelled
            && matchesContext(
                expectedURL: expectedURL,
                currentURL: currentURL,
                expectedGeneration: expectedGeneration,
                currentGeneration: currentGeneration,
                expectedRoot: expectedRoot,
                currentRoot: currentRoot
            )
    }

    static func shouldIgnorePackageLoadError(
        _ error: Error,
        isCancelled: Bool,
        expectedURL: URL,
        currentURL: URL,
        expectedGeneration: Int,
        currentGeneration: Int,
        expectedRoot: URL?,
        currentRoot: URL?
    ) -> Bool {
        if error is CancellationError {
            return true
        }
        return !canApplyPackageLoadResult(
            isCancelled: isCancelled,
            expectedURL: expectedURL,
            currentURL: currentURL,
            expectedGeneration: expectedGeneration,
            currentGeneration: currentGeneration,
            expectedRoot: expectedRoot,
            currentRoot: currentRoot
        )
    }
}

enum IPadHandwrittenOCRRunner {
    static func recognizeText(
        from drawing: PKDrawing,
        maxPixelDimension: CGFloat,
        priority: TaskPriority
    ) async -> Result<String, Error> {
        guard !drawing.strokes.isEmpty,
              let renderSpec = IPadHandwrittenOCRGeometry.renderSpec(
                  for: drawing.bounds,
                  maxPixelDimension: maxPixelDimension
              ) else {
            return .success("")
        }
        let bounds = renderSpec.bounds
        let renderScale = renderSpec.scale
        let worker = Task.detached(priority: priority) { () -> Result<String, Error> in
            let cgImage: CGImage? = autoreleasepool {
                let format = UIGraphicsImageRendererFormat()
                format.scale = renderScale
                let renderer = UIGraphicsImageRenderer(size: bounds.size, format: format)
                let snapshot = renderer.image { ctx in
                    UIColor.white.setFill()
                    ctx.fill(CGRect(origin: .zero, size: bounds.size))
                    drawing.image(from: bounds, scale: renderScale)
                        .draw(in: CGRect(origin: .zero, size: bounds.size))
                }
                return snapshot.cgImage
            }
            guard !Task.isCancelled else { return .failure(CancellationError()) }
            guard let cgImage else { return .success("") }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "ja-JP", "en-US"]
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
                guard !Task.isCancelled else { return .failure(CancellationError()) }
                let lines = (request.results ?? [])
                    .compactMap { $0.topCandidates(1).first?.string }
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                return .success(lines.joined(separator: "\n"))
            } catch {
                return .failure(error)
            }
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}

struct IPadHandwrittenDiagramSnapshot {
    let nodes: [LeafspanCanvasNode]
    let connectors: [LeafspanCanvasConnector]
}

struct IPadHandwrittenPageClearSnapshot {
    let inkPayload: Data
    let diagram: IPadHandwrittenDiagramSnapshot
    let ocrState: LeafspanDiagramMutator.PageOCRState
}

enum IPadHandwrittenEditHistorySource {
    case ink
    case diagram
    case pageClear
}

struct IPadHandwrittenPageEditHistory {
    var diagramUndoStack: [IPadHandwrittenDiagramSnapshot] = []
    var diagramRedoStack: [IPadHandwrittenDiagramSnapshot] = []
    var pageClearUndoStack: [IPadHandwrittenPageClearSnapshot] = []
    var pageClearRedoStack: [IPadHandwrittenPageClearSnapshot] = []
    var editUndoOrder: [IPadHandwrittenEditHistorySource] = []
    var editRedoOrder: [IPadHandwrittenEditHistorySource] = []
}
