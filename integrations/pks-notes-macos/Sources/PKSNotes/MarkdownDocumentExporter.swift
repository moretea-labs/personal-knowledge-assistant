import AppKit
import CoreGraphics
import Foundation
import ImageIO
import LeafspanShared
import UniformTypeIdentifiers
import WebKit

/// Renders Leafspan Markdown into standalone HTML, print-ready PDF, or native macOS Print dialog
/// using the bundled offline KaTeX/Mermaid assets and active reading theme.
@MainActor
final class MarkdownDocumentExporter: NSObject, WKNavigationDelegate {
    static let shared = MarkdownDocumentExporter()

    enum ExportError: LocalizedError {
        case emptyPNGOutput

        var errorDescription: String? {
            switch self {
            case .emptyPNGOutput:
                return MarkdownExportCopy.pngRasterizeFailed(.current)
            }
        }
    }

    nonisolated static let defaultLongImageScale: CGFloat = 2.0
    nonisolated static let defaultLongImageMaxPixelHeight: CGFloat = 16_000

    private enum PendingAction {
        case pdf(destinationURL: URL, onComplete: (Result<URL, Error>) -> Void)
        case png(
            destinationURL: URL,
            theme: LeafspanCommunityTheme?,
            isDark: Bool,
            scale: CGFloat,
            maxPixelHeight: CGFloat,
            onComplete: (Result<URL, Error>) -> Void
        )
        case print(window: NSWindow?, onComplete: (Result<Void, Error>) -> Void)
    }

    private var renderWebView: WKWebView?
    private var printWebView: WKWebView?
    private var pendingAction: PendingAction?
    private var renderGeneration: UInt64 = 0
    private var activeWriteTask: Task<Void, Never>?
    private var activeWriteGeneration: UInt64 = 0
    private var activeWriteCompletion: ((Result<URL, Error>) -> Void)?
    private var activePrintOperation: NSPrintOperation?
    private var activePrintCompletion: ((Result<Void, Error>) -> Void)?
    private var readyPollTask: Task<Void, Never>?

    var hasActivePrintSessionForTesting: Bool {
        activePrintOperation != nil || activePrintCompletion != nil || printWebView != nil
    }

    var hasActiveRenderWebViewForTesting: Bool {
        renderWebView != nil || pendingAction != nil
    }

    var hasActivePDFWriteForTesting: Bool {
        activeWriteTask != nil || activeWriteCompletion != nil
    }

    static func renderStandaloneHTML(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil,
        isDark: Bool = false
    ) -> String {
        LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: markdown,
            options: LeafspanMarkdownExportOptions(
                title: title,
                theme: theme,
                isDark: isDark,
                documentBaseURL: sourceURL,
                inlineRichAssets: true
            )
        )
    }

    func exportHTML(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil,
        isDark: Bool = false,
        language: AppLanguage = .current
    ) -> Result<URL, Error>? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = Self.sanitizedBaseName(title: title, sourceURL: sourceURL) + ".html"
        panel.title = MarkdownExportCopy.exportHTMLPanelTitle(language)
        guard panel.runModal() == .OK, let destination = panel.url else {
            return nil
        }

        let html = Self.renderStandaloneHTML(
            markdown: markdown,
            title: title,
            sourceURL: sourceURL,
            theme: theme,
            isDark: isDark
        )
        do {
            try Self.writeWithSecurityScope(Data(html.utf8), to: destination)
            return .success(destination)
        } catch {
            return .failure(error)
        }
    }

    func exportPDF(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil,
        isDark: Bool = false,
        language: AppLanguage = .current,
        onStart: (() -> Void)? = nil,
        onComplete: @escaping (Result<URL, Error>) -> Void
    ) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = Self.sanitizedBaseName(title: title, sourceURL: sourceURL) + ".pdf"
        panel.title = MarkdownExportCopy.exportPDFPanelTitle(language)
        guard panel.runModal() == .OK, let destination = panel.url else {
            return
        }

        onStart?()
        beginPDFExport(
            markdown: markdown,
            title: title,
            sourceURL: sourceURL,
            theme: theme,
            isDark: isDark,
            destinationURL: destination,
            onComplete: onComplete
        )
    }

    func beginPDFExport(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil,
        isDark: Bool = false,
        destinationURL: URL,
        onComplete: @escaping (Result<URL, Error>) -> Void
    ) {
        loadForWebRender(
            markdown: markdown,
            title: title,
            sourceURL: sourceURL,
            theme: theme,
            isDark: isDark,
            action: .pdf(destinationURL: destinationURL, onComplete: onComplete)
        )
    }

    func exportLongImagePNG(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil,
        isDark: Bool = false,
        scale: CGFloat = defaultLongImageScale,
        maxPixelHeight: CGFloat = defaultLongImageMaxPixelHeight,
        language: AppLanguage = .current,
        onStart: (() -> Void)? = nil,
        onComplete: @escaping (Result<URL, Error>) -> Void
    ) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = Self.sanitizedBaseName(title: title, sourceURL: sourceURL) + ".png"
        panel.title = MarkdownExportCopy.exportPNGPanelTitle(language)
        guard panel.runModal() == .OK, let destination = panel.url else {
            return
        }

        onStart?()
        beginLongImagePNGExport(
            markdown: markdown,
            title: title,
            sourceURL: sourceURL,
            theme: theme,
            isDark: isDark,
            scale: scale,
            maxPixelHeight: maxPixelHeight,
            destinationURL: destination,
            onComplete: onComplete
        )
    }

    func beginLongImagePNGExport(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil,
        isDark: Bool = false,
        scale: CGFloat = defaultLongImageScale,
        maxPixelHeight: CGFloat = defaultLongImageMaxPixelHeight,
        destinationURL: URL,
        onComplete: @escaping (Result<URL, Error>) -> Void
    ) {
        loadForWebRender(
            markdown: markdown,
            title: title,
            sourceURL: sourceURL,
            theme: theme,
            isDark: isDark,
            action: .png(
                destinationURL: destinationURL,
                theme: theme,
                isDark: isDark,
                scale: scale,
                maxPixelHeight: maxPixelHeight,
                onComplete: onComplete
            )
        )
    }

    func printMarkdown(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil,
        isDark: Bool = false,
        window: NSWindow? = nil,
        onComplete: @escaping (Result<Void, Error>) -> Void = { _ in }
    ) {
        let targetWindow = window ?? NSApp.keyWindow
        loadForWebRender(
            markdown: markdown,
            title: title,
            sourceURL: sourceURL,
            theme: theme,
            isDark: isDark,
            action: .print(window: targetWindow, onComplete: onComplete)
        )
    }

    var activeRenderWebViewForTesting: WKWebView? {
        renderWebView
    }

    func installActivePrintSessionForTesting(
        webView: WKWebView? = nil,
        onComplete: ((Result<Void, Error>) -> Void)? = nil
    ) {
        printWebView = webView ?? WKWebView(frame: .zero)
        activePrintCompletion = onComplete
    }

    private func loadForWebRender(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme?,
        isDark: Bool,
        action: PendingAction
    ) {
        cancelActiveRender()
        pendingAction = action

        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 794, height: 1123), configuration: config)
        view.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        view.navigationDelegate = self
        self.renderWebView = view

        let html = Self.renderWebViewHTML(
            markdown: markdown,
            title: title,
            sourceURL: sourceURL,
            theme: theme,
            isDark: isDark
        )
        view.loadHTMLString(html, baseURL: LeafspanRichRenderAssets.directoryURL ?? sourceURL?.deletingLastPathComponent())
    }

    static func renderWebViewHTML(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil,
        isDark: Bool = false
    ) -> String {
        // Keep bundled KaTeX/Mermaid external via baseURL while inlining local note images.
        LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: markdown,
            options: LeafspanMarkdownExportOptions(
                title: title,
                theme: theme,
                isDark: isDark,
                documentBaseURL: sourceURL,
                richAssetsDirectory: LeafspanRichRenderAssets.directoryURL,
                inlineRichAssets: false,
                inlineLocalImages: true
            )
        )
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            await self.handleNavigationDidFinish(for: webView)
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            self.handleNavigationDidFail(for: webView, error: error)
        }
    }

    nonisolated func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        Task { @MainActor in
            self.handleNavigationDidFail(for: webView, error: error)
        }
    }

    nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Task { @MainActor in
            self.handleWebContentProcessDidTerminate(for: webView)
        }
    }

    func handleNavigationDidFinish(for sourceWebView: WKWebView) async {
        guard renderWebView === sourceWebView else { return }
        await waitForExportReadyAndExecute(webView: sourceWebView, generation: renderGeneration)
    }

    func handleNavigationDidFail(for sourceWebView: WKWebView, error: Error) {
        guard renderWebView === sourceWebView else { return }
        finishWithError(error)
    }

    func handleWebContentProcessDidTerminate(for sourceWebView: WKWebView) {
        guard renderWebView === sourceWebView else { return }
        let error = NSError(
            domain: WKErrorDomain,
            code: WKError.webContentProcessTerminated.rawValue
        )
        finishWithError(error)
    }

    private func waitForExportReadyAndExecute(webView: WKWebView, generation: UInt64) async {
        readyPollTask?.cancel()
        let task = Task { @MainActor in
            // Poll briefly for offline KaTeX & Mermaid rendering to finish (max ~3 seconds).
            for _ in 0..<30 {
                if Task.isCancelled { return }
                guard self.renderGeneration == generation, self.renderWebView === webView else { return }
                let ready = (try? await webView.evaluateJavaScript("Boolean(window.__leafspanExportReady)")) as? Bool
                if ready == true {
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !Task.isCancelled,
                  self.renderGeneration == generation,
                  self.renderWebView === webView else {
                return
            }
            self.executePendingAction(in: webView, generation: generation)
        }
        readyPollTask = task
        await task.value
    }

    private func executePendingAction(in webView: WKWebView, generation: UInt64) {
        guard renderGeneration == generation,
              renderWebView === webView,
              let action = pendingAction else {
            return
        }
        pendingAction = nil
        readyPollTask = nil

        switch action {
        case .pdf(let destinationURL, let onComplete):
            executePDFAction(in: webView, generation: generation, destinationURL: destinationURL, onComplete: onComplete)

        case .png(let destinationURL, let theme, let isDark, let scale, let maxPixelHeight, let onComplete):
            executePNGAction(
                in: webView,
                generation: generation,
                destinationURL: destinationURL,
                theme: theme,
                isDark: isDark,
                scale: scale,
                maxPixelHeight: maxPixelHeight,
                onComplete: onComplete
            )

        case .print(let window, let onComplete):
            executePrintAction(in: webView, window: window, onComplete: onComplete)
        }
    }

    private func executePDFAction(
        in webView: WKWebView,
        generation: UInt64,
        destinationURL: URL,
        onComplete: @escaping (Result<URL, Error>) -> Void
    ) {
        let pdfConfig = WKPDFConfiguration()
        webView.createPDF(configuration: pdfConfig) { [weak self] result in
            Task { @MainActor in
                guard let self,
                      self.renderGeneration == generation,
                      self.renderWebView === webView else {
                    onComplete(.failure(CancellationError()))
                    return
                }
                self.renderWebView?.navigationDelegate = nil
                self.renderWebView = nil
                switch result {
                case .success(let data):
                    self.commitPDFData(
                        data,
                        to: destinationURL,
                        generation: generation,
                        onComplete: onComplete
                    )
                case .failure(let error):
                    onComplete(.failure(error))
                }
            }
        }
    }

    private func executePNGAction(
        in webView: WKWebView,
        generation: UInt64,
        destinationURL: URL,
        theme: LeafspanCommunityTheme?,
        isDark: Bool,
        scale: CGFloat,
        maxPixelHeight: CGFloat,
        onComplete: @escaping (Result<URL, Error>) -> Void
    ) {
        let pdfConfig = WKPDFConfiguration()
        webView.createPDF(configuration: pdfConfig) { [weak self] result in
            Task { @MainActor in
                guard let self,
                      self.renderGeneration == generation,
                      self.renderWebView === webView else {
                    onComplete(.failure(CancellationError()))
                    return
                }
                self.renderWebView?.navigationDelegate = nil
                self.renderWebView = nil
                switch result {
                case .success(let pdfData):
                    let backgroundColor = Self.resolvedLongImageBackgroundColor(theme: theme, isDark: isDark)
                    self.commitPDFData(
                        pdfData,
                        to: destinationURL,
                        generation: generation,
                        writeOperation: { bytes, url in
                            let pngData = try Self.rasterizePDFToLongPNG(
                                pdfData: bytes,
                                scale: scale,
                                maxPixelHeight: maxPixelHeight,
                                backgroundColor: backgroundColor
                            )
                            try Self.writeWithSecurityScope(pngData, to: url)
                        },
                        onComplete: onComplete
                    )
                case .failure(let error):
                    onComplete(.failure(error))
                }
            }
        }
    }

    private func executePrintAction(
        in webView: WKWebView,
        window: NSWindow?,
        onComplete: @escaping (Result<Void, Error>) -> Void
    ) {
        let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo.shared
        printInfo.horizontalPagination = .fit
        printInfo.verticalPagination = .automatic
        printInfo.isHorizontallyCentered = true
        printInfo.isVerticallyCentered = false
        let operation = webView.printOperation(with: printInfo)
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        renderWebView = nil
        if let window {
            // runModal(for:delegate:didRun:contextInfo:) returns immediately while the
            // print sheet stays open asynchronously; retain printWebView and operation
            // independently of renderWebView until printOperationDidRun fires so printing
            // never reads a deallocated WKWebView even if another PDF export starts.
            if let displacedCompletion = activePrintCompletion {
                activePrintCompletion = nil
                activePrintOperation = nil
                printWebView?.navigationDelegate = nil
                printWebView = nil
                displacedCompletion(.failure(CancellationError()))
            }
            printWebView = webView
            activePrintOperation = operation
            activePrintCompletion = onComplete
            operation.runModal(
                for: window,
                delegate: self,
                didRun: #selector(printOperationDidRun(_:success:contextInfo:)),
                contextInfo: nil
            )
        } else {
            printWebView = webView
            operation.run()
            webView.navigationDelegate = nil
            printWebView = nil
            onComplete(.success(()))
        }
    }

    @objc private func printOperationDidRun(
        _ printOperation: NSPrintOperation,
        success: Bool,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        finishModalPrintSession()
    }

    func finishModalPrintSession() {
        let completion = activePrintCompletion
        activePrintCompletion = nil
        activePrintOperation = nil
        printWebView?.navigationDelegate = nil
        printWebView = nil
        completion?(.success(()))
    }

    func commitPDFData(
        _ data: Data,
        to destinationURL: URL,
        generation: UInt64? = nil,
        writeOperation: @escaping @Sendable (Data, URL) throws -> Void = { bytes, url in
            try MarkdownDocumentExporter.writeWithSecurityScope(bytes, to: url)
        },
        onComplete: @escaping (Result<URL, Error>) -> Void
    ) {
        if let generation, renderGeneration != generation {
            onComplete(.failure(CancellationError()))
            return
        }
        cancelActivePDFWrite()
        activeWriteGeneration &+= 1
        let writeGen = activeWriteGeneration
        activeWriteCompletion = onComplete

        activeWriteTask = Task { @MainActor [weak self] in
            let writeResult: Result<URL, Error> = await Task.detached(priority: .utility) {
                do {
                    try Task.checkCancellation()
                    try writeOperation(data, destinationURL)
                    return .success(destinationURL)
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self,
                  self.activeWriteGeneration == writeGen,
                  !Task.isCancelled else {
                return
            }
            self.activeWriteTask = nil
            let completion = self.activeWriteCompletion
            self.activeWriteCompletion = nil
            completion?(writeResult)
        }
    }

    private func cancelActivePDFWrite(error: Error = CancellationError()) {
        activeWriteGeneration &+= 1
        activeWriteTask?.cancel()
        activeWriteTask = nil
        if let supersededWrite = activeWriteCompletion {
            activeWriteCompletion = nil
            supersededWrite(.failure(error))
        }
    }

    private nonisolated static func writeWithSecurityScope(_ data: Data, to destinationURL: URL) throws {
        let accessed = destinationURL.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                destinationURL.stopAccessingSecurityScopedResource()
            }
        }
        try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: destinationURL)
    }

    private func cancelActiveRender(error: Error = CancellationError()) {
        renderGeneration &+= 1
        readyPollTask?.cancel()
        readyPollTask = nil
        cancelActivePDFWrite(error: error)
        let supersededAction = pendingAction
        pendingAction = nil
        renderWebView?.stopLoading()
        renderWebView?.navigationDelegate = nil
        renderWebView = nil
        if let supersededAction {
            Self.complete(supersededAction, with: error)
        }
    }

    private func finishWithError(_ error: Error) {
        cancelActiveRender(error: error)
    }

    private static func complete(_ action: PendingAction, with error: Error) {
        switch action {
        case .pdf(_, let onComplete):
            onComplete(.failure(error))
        case .png(_, _, _, _, _, let onComplete):
            onComplete(.failure(error))
        case .print(_, let onComplete):
            onComplete(.failure(error))
        }
    }

    nonisolated static func resolvedLongImageBackgroundColor(
        theme: LeafspanCommunityTheme?,
        isDark: Bool
    ) -> CGColor {
        if let pair = theme?.colors.canvas {
            let hex = isDark ? pair.dark : pair.light
            if let parsed = parseHexColor(hex) {
                return parsed
            }
        }
        return isDark
            ? CGColor(srgbRed: 0x11 / 255.0, green: 0x13 / 255.0, blue: 0x18 / 255.0, alpha: 1.0)
            : CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    }

    private nonisolated static func parseHexColor(_ hex: String) -> CGColor? {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 7, trimmed.hasPrefix("#") else { return nil }
        guard let value = UInt32(trimmed.dropFirst(), radix: 16) else { return nil }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return CGColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    /// Rasterizes one or more PDF pages into a single continuous top-to-bottom PNG image,
    /// clamping scale when needed so output height stays within `maxPixelHeight`.
    nonisolated static func rasterizePDFToLongPNG(
        pdfData: Data,
        scale: CGFloat = defaultLongImageScale,
        maxPixelHeight: CGFloat = defaultLongImageMaxPixelHeight,
        backgroundColor: CGColor = CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    ) throws -> Data {
        guard !pdfData.isEmpty,
              let provider = CGDataProvider(data: pdfData as CFData),
              let document = CGPDFDocument(provider),
              document.numberOfPages > 0 else {
            throw ExportError.emptyPNGOutput
        }

        var pages: [(page: CGPDFPage, box: CGRect)] = []
        pages.reserveCapacity(document.numberOfPages)
        var totalWidth: CGFloat = 0
        var totalHeight: CGFloat = 0

        for index in 1...document.numberOfPages {
            guard let page = document.page(at: index) else { continue }
            let box = page.getBoxRect(.mediaBox).standardized
            guard box.width.isFinite, box.height.isFinite,
                  box.minX.isFinite, box.minY.isFinite else { continue }
            let pageWidth = max(1, box.width)
            let pageHeight = max(1, box.height)
            pages.append((page: page, box: CGRect(x: box.minX, y: box.minY, width: pageWidth, height: pageHeight)))
            totalWidth = max(totalWidth, pageWidth)
            totalHeight += pageHeight
        }

        guard !pages.isEmpty, totalWidth.isFinite, totalHeight.isFinite, totalWidth > 0, totalHeight > 0 else {
            throw ExportError.emptyPNGOutput
        }

        let safeScale = (scale.isFinite && scale > 0) ? max(1.0, scale) : defaultLongImageScale
        let safeMaxPixelHeight = (maxPixelHeight.isFinite && maxPixelHeight > 0)
            ? maxPixelHeight
            : defaultLongImageMaxPixelHeight
        var effectiveScale = safeScale
        if totalHeight * effectiveScale > safeMaxPixelHeight {
            effectiveScale = safeMaxPixelHeight / totalHeight
        }

        let pixelWidth = max(1, Int((totalWidth * effectiveScale).rounded()))
        let pixelHeight = min(
            max(1, Int(safeMaxPixelHeight.rounded())),
            max(1, Int((totalHeight * effectiveScale).rounded()))
        )
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw ExportError.emptyPNGOutput
        }

        context.interpolationQuality = .high
        context.setFillColor(backgroundColor)
        context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        context.scaleBy(x: effectiveScale, y: effectiveScale)

        var currentYFromTop: CGFloat = 0
        for entry in pages {
            currentYFromTop += entry.box.height
            let offsetX = (totalWidth - entry.box.width) / 2.0
            let cgY = totalHeight - currentYFromTop
            let targetRect = CGRect(x: offsetX, y: cgY, width: entry.box.width, height: entry.box.height)
            context.saveGState()
            context.clip(to: targetRect)
            context.concatenate(
                entry.page.getDrawingTransform(
                    .mediaBox,
                    rect: targetRect,
                    rotate: 0,
                    preserveAspectRatio: true
                )
            )
            context.drawPDFPage(entry.page)
            context.restoreGState()
        }

        guard let cgImage = context.makeImage() else {
            throw ExportError.emptyPNGOutput
        }

        let outputData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            outputData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw ExportError.emptyPNGOutput
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination), outputData.length > 0 else {
            throw ExportError.emptyPNGOutput
        }
        return outputData as Data
    }

    static func sanitizedBaseName(title: String, sourceURL: URL?) -> String {
        let candidate = (sourceURL?.deletingPathExtension().lastPathComponent ?? title)
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        return LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            candidate,
            fallback: "Leafspan-Document"
        )
    }
}
