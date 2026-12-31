import Foundation
import LeafspanShared
import UIKit
import WebKit

enum IPadMarkdownExportFormat: String, CaseIterable, Identifiable, Sendable {
    case pdf
    case html
    case png

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pdf:
            return String(localized: "PDF")
        case .html:
            return String(localized: "HTML")
        case .png:
            return String(localized: "PNG")
        }
    }

    var subtitle: String {
        switch self {
        case .pdf:
            return String(localized: "Renders formatted Markdown, tables, math, and diagrams into a print-ready PDF.")
        case .html:
            return String(localized: "Saves a standalone HTML file with embedded styles and offline rich assets.")
        case .png:
            return String(localized: "Renders the entire Markdown note as a single continuous long-image PNG.")
        }
    }

    var shareActionTitle: String {
        switch self {
        case .pdf:
            return String(localized: "Export & Share PDF")
        case .html:
            return String(localized: "Export & Share HTML")
        case .png:
            return String(localized: "Export & Share Long Image")
        }
    }
}

enum IPadMarkdownExportError: LocalizedError, Equatable {
    case unreadableDocument
    case cloudUnavailable
    case emptyPDFOutput
    case emptyPNGOutput
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .unreadableDocument:
            return String(localized: "Could not read this Markdown document.")
        case .cloudUnavailable:
            return String(localized: "This file is stored in iCloud and has not finished downloading.")
        case .emptyPDFOutput:
            return String(localized: "Could not render PDF output for this document.")
        case .emptyPNGOutput:
            return String(localized: "Could not render long-image PNG output for this document.")
        case .writeFailed:
            return String(localized: "Could not create export file.")
        }
    }
}

/// Renders Leafspan Markdown into standalone HTML, print-ready PDF, long-image PNG, or AirPrint on iPadOS/iOS
/// using `LeafspanMarkdownHTMLExporter` and bundled offline KaTeX/Mermaid assets.
@MainActor
final class IPadMarkdownExportService: NSObject, WKNavigationDelegate {
    static let shared = IPadMarkdownExportService()
    nonisolated static let defaultLongImageWidth: CGFloat = 794
    nonisolated static let defaultLongImageScale: CGFloat = 2.0
    nonisolated static let defaultLongImageMaxPixelHeight: CGFloat = 16_384

    private var webView: WKWebView?
    private var readyPollTask: Task<Void, Never>?
    private var navigationContinuation: CheckedContinuation<Void, Error>?
    private var didResumeNavigation = false
    private var activeGeneration: UInt64 = 0

    nonisolated static func sanitizedBaseName(title: String, sourceURL: URL?) -> String {
        let candidate = (sourceURL?.deletingPathExtension().lastPathComponent ?? title)
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        return LeafspanWorkspacePathUtilities.sanitizedPathComponent(
            candidate,
            fallback: "Leafspan-Document"
        )
    }

    nonisolated static func readExportableMarkdown(
        at url: URL,
        isEvicted: (URL) -> Bool = { IPadCoordinatedFileReader.isEvictedPlaceholder(at: $0) },
        triggerDownload: (URL) -> Void = {
            let target = LeafspanCloudFileInspector.downloadTargetURL(for: $0)
            try? FileManager.default.startDownloadingUbiquitousItem(at: target)
        }
    ) throws -> String {
        let standardized = url.standardizedFileURL
        guard !LeafspanPathSecurity.isSymbolicLink(at: standardized) else {
            throw IPadMarkdownExportError.unreadableDocument
        }
        if isEvicted(standardized) {
            triggerDownload(standardized)
            throw IPadMarkdownExportError.cloudUnavailable
        }
        return try IPadCoordinatedFileReader.loadMarkdown(from: standardized).draft
    }

    static func loadFreshMarkdownForExport(
        document: LeafspanDocument,
        flushPendingEdits: @MainActor (LeafspanDocument) async -> Void = {
            await IPadWorkspaceSaveLifecycle.flushPendingEditsAndWait(for: $0)
        },
        serializedRead: @MainActor (URL, @escaping @Sendable (URL) throws -> String) async throws -> String = { url, operation in
            try await IPadMarkdownSaveCoordinator.shared.performSerializedMutation(
                at: url,
                mutatesDocument: false,
                operation: operation
            )
        }
    ) async throws -> String {
        await flushPendingEdits(document)
        try Task.checkCancellation()
        return try await serializedRead(document.url.standardizedFileURL) { targetURL in
            try Self.readExportableMarkdown(at: targetURL)
        }
    }

    nonisolated static func renderStandaloneHTML(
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
                richAssetsDirectory: LeafspanRichRenderAssets.directoryURL,
                inlineRichAssets: true
            )
        )
    }

    nonisolated static func renderWebViewHTML(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil,
        isDark: Bool = false
    ) -> String {
        // WKWebView PDF/PNG rendering loads KaTeX/Mermaid from `baseURL` in the app bundle,
        // so local note images must still be inlined to avoid cross-directory file:// sandbox blocks.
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

    nonisolated static func exportHTML(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil,
        isDark: Bool = false,
        outputDirectory: URL? = nil
    ) throws -> URL {
        let html = renderStandaloneHTML(
            markdown: markdown,
            title: title,
            sourceURL: sourceURL,
            theme: theme,
            isDark: isDark
        )
        let outputURL = try exportDestinationURL(
            title: title,
            sourceURL: sourceURL,
            pathExtension: "html",
            outputDirectory: outputDirectory
        )
        return try writeExportData(Data(html.utf8), to: outputURL)
    }

    nonisolated static func exportDestinationURL(
        title: String,
        sourceURL: URL?,
        pathExtension: String,
        outputDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        let directory = outputDirectory ?? fileManager.temporaryDirectory
            .appendingPathComponent("LeafspanMarkdownExports", isDirectory: true)
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw IPadMarkdownExportError.writeFailed
        }
        let baseName = sanitizedBaseName(title: title, sourceURL: sourceURL)
        let outputURL = directory.appendingPathComponent(baseName + "." + pathExtension)
        guard !LeafspanPathSecurity.isSymbolicLink(at: outputURL, fileManager: fileManager) else {
            throw IPadMarkdownExportError.writeFailed
        }
        return outputURL
    }

    private nonisolated static func writeExportData(_ data: Data, to outputURL: URL) throws -> URL {
        guard !LeafspanPathSecurity.isSymbolicLink(at: outputURL) else {
            throw IPadMarkdownExportError.writeFailed
        }
        do {
            try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: outputURL)
            return outputURL
        } catch {
            throw IPadMarkdownExportError.writeFailed
        }
    }

    func exportPDF(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil,
        isDark: Bool = false,
        outputDirectory: URL? = nil
    ) async throws -> URL {
        let pdfData = try await renderPDFData(
            markdown: markdown,
            title: title,
            sourceURL: sourceURL,
            theme: theme,
            isDark: isDark,
            continuousSinglePage: false
        )
        try Task.checkCancellation()

        let outputURL = try Self.exportDestinationURL(
            title: title,
            sourceURL: sourceURL,
            pathExtension: "pdf",
            outputDirectory: outputDirectory
        )
        return try Self.writeExportData(pdfData, to: outputURL)
    }

    nonisolated static func resolvedLongImageBackgroundColor(
        theme: LeafspanCommunityTheme?,
        isDark: Bool
    ) -> UIColor {
        if let pair = theme?.colors.canvas {
            let hex = isDark ? pair.dark : pair.light
            if hex.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) != nil {
                return IPadThemePreset.hexColor(hex)
            }
        }
        return isDark
            ? UIColor(red: 0x11 / 255.0, green: 0x13 / 255.0, blue: 0x18 / 255.0, alpha: 1.0)
            : .white
    }

    func exportLongImagePNG(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil,
        isDark: Bool = false,
        scale: CGFloat = IPadMarkdownExportService.defaultLongImageScale,
        maxPixelHeight: CGFloat = IPadMarkdownExportService.defaultLongImageMaxPixelHeight,
        outputDirectory: URL? = nil
    ) async throws -> URL {
        let pdfData = try await renderPDFData(
            markdown: markdown,
            title: title,
            sourceURL: sourceURL,
            theme: theme,
            isDark: isDark,
            continuousSinglePage: true
        )
        let backgroundColor = Self.resolvedLongImageBackgroundColor(theme: theme, isDark: isDark)
        let pngData = try await Task.detached(priority: .userInitiated) {
            try Self.rasterizePDFToLongPNG(
                pdfData: pdfData,
                scale: scale,
                maxPixelHeight: maxPixelHeight,
                backgroundColor: backgroundColor
            )
        }.value
        try Task.checkCancellation()

        let outputURL = try Self.exportDestinationURL(
            title: title,
            sourceURL: sourceURL,
            pathExtension: "png",
            outputDirectory: outputDirectory
        )
        return try Self.writeExportData(pngData, to: outputURL)
    }

    /// Rasterizes one or more PDF pages into a single continuous top-to-bottom PNG image,
    /// clamping scale when needed so the output stays within `maxPixelHeight`.
    nonisolated static func rasterizePDFToLongPNG(
        pdfData: Data,
        scale: CGFloat = defaultLongImageScale,
        maxPixelHeight: CGFloat = defaultLongImageMaxPixelHeight,
        backgroundColor: UIColor = .white
    ) throws -> Data {
        guard !pdfData.isEmpty,
              let provider = CGDataProvider(data: pdfData as CFData),
              let document = CGPDFDocument(provider),
              document.numberOfPages > 0 else {
            throw IPadMarkdownExportError.emptyPNGOutput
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
            throw IPadMarkdownExportError.emptyPNGOutput
        }

        let safeScale = (scale.isFinite && scale > 0) ? max(1.0, scale) : defaultLongImageScale
        let safeMaxPixelHeight = (maxPixelHeight.isFinite && maxPixelHeight > 0)
            ? maxPixelHeight
            : defaultLongImageMaxPixelHeight
        var effectiveScale = safeScale
        if totalHeight * effectiveScale > safeMaxPixelHeight {
            effectiveScale = max(0.25, safeMaxPixelHeight / totalHeight)
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = effectiveScale
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: totalWidth, height: totalHeight),
            format: format
        )
        let image = renderer.image { rendererContext in
            let cgContext = rendererContext.cgContext
            backgroundColor.setFill()
            cgContext.fill(CGRect(x: 0, y: 0, width: totalWidth, height: totalHeight))

            var currentY: CGFloat = 0
            for entry in pages {
                let offsetX = (totalWidth - entry.box.width) / 2.0
                cgContext.saveGState()
                cgContext.translateBy(x: offsetX - entry.box.minX, y: currentY + entry.box.height + entry.box.minY)
                cgContext.scaleBy(x: 1.0, y: -1.0)
                cgContext.drawPDFPage(entry.page)
                cgContext.restoreGState()
                currentY += entry.box.height
            }
        }

        guard let pngData = image.pngData(), !pngData.isEmpty else {
            throw IPadMarkdownExportError.emptyPNGOutput
        }
        return pngData
    }

    private func renderPDFData(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme?,
        isDark: Bool,
        continuousSinglePage: Bool
    ) async throws -> Data {
        try Task.checkCancellation()
        cancelActiveWork()
        activeGeneration &+= 1
        let generation = activeGeneration

        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        let view = WKWebView(
            frame: CGRect(x: 0, y: 0, width: Self.defaultLongImageWidth, height: 1123),
            configuration: config
        )
        view.navigationDelegate = self
        self.webView = view

        defer {
            cancelWorkIfCurrent(generation: generation)
        }

        let html = Self.renderWebViewHTML(
            markdown: markdown,
            title: title,
            sourceURL: sourceURL,
            theme: theme,
            isDark: isDark
        )
        let baseURL = LeafspanRichRenderAssets.directoryURL ?? sourceURL?.deletingLastPathComponent()

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                guard generation == self.activeGeneration, !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                self.navigationContinuation = continuation
                self.didResumeNavigation = false
                view.loadHTMLString(html, baseURL: baseURL)
            }
        } onCancel: {
            Task { @MainActor in
                self.cancelWorkIfCurrent(generation: generation)
            }
        }

        try Task.checkCancellation()
        guard generation == activeGeneration, self.webView === view else {
            throw CancellationError()
        }

        // Poll briefly for offline KaTeX & Mermaid rendering to finish (max ~3 seconds).
        await waitForExportReady(in: view)

        try Task.checkCancellation()
        guard generation == activeGeneration, self.webView === view else {
            throw CancellationError()
        }

        let pdfConfiguration = WKPDFConfiguration()
        if continuousSinglePage {
            let measuredHeight = (try? await view.evaluateJavaScript(
                "Math.ceil(Math.max(document.body ? document.body.scrollHeight : 0, document.documentElement ? document.documentElement.scrollHeight : 0))"
            )) as? NSNumber
            try Task.checkCancellation()
            guard generation == activeGeneration, self.webView === view else {
                throw CancellationError()
            }
            let rawHeight = measuredHeight?.doubleValue ?? 1123
            let contentHeight = min(40_000, max(100, CGFloat(rawHeight.isFinite ? rawHeight : 1123)))
            view.frame = CGRect(x: 0, y: 0, width: Self.defaultLongImageWidth, height: contentHeight)
            pdfConfiguration.rect = CGRect(x: 0, y: 0, width: Self.defaultLongImageWidth, height: contentHeight)
        }

        let pdfData = try await view.pdf(configuration: pdfConfiguration)
        try Task.checkCancellation()
        guard generation == activeGeneration else {
            throw CancellationError()
        }
        guard !pdfData.isEmpty else {
            throw IPadMarkdownExportError.emptyPDFOutput
        }
        return pdfData
    }

    private func waitForExportReady(in view: WKWebView) async {
        readyPollTask?.cancel()
        let task = Task { @MainActor in
            for _ in 0..<30 {
                if Task.isCancelled { return }
                let ready = (try? await view.evaluateJavaScript("Boolean(window.__leafspanExportReady)")) as? Bool
                if ready == true {
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        readyPollTask = task
        await task.value
    }

    func resumeNavigationIfCurrent(for sourceWebView: WKWebView, result: Result<Void, Error>) {
        guard self.webView === sourceWebView else { return }
        resumeNavigation(with: result)
    }

    private func resumeNavigation(with result: Result<Void, Error>) {
        guard !didResumeNavigation, let continuation = navigationContinuation else { return }
        didResumeNavigation = true
        navigationContinuation = nil
        continuation.resume(with: result)
    }

    private func cancelWorkIfCurrent(generation: UInt64) {
        guard generation == activeGeneration else { return }
        cancelActiveWork()
    }

    private func cancelActiveWork() {
        readyPollTask?.cancel()
        readyPollTask = nil
        if let continuation = navigationContinuation, !didResumeNavigation {
            didResumeNavigation = true
            navigationContinuation = nil
            continuation.resume(throwing: CancellationError())
        }
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.resumeNavigationIfCurrent(for: webView, result: .success(()))
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            self.resumeNavigationIfCurrent(for: webView, result: .failure(error))
        }
    }

    nonisolated func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        Task { @MainActor in
            self.resumeNavigationIfCurrent(for: webView, result: .failure(error))
        }
    }

    nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Task { @MainActor in
            self.resumeNavigationIfCurrent(for: webView, result: .failure(IPadMarkdownExportError.emptyPDFOutput))
        }
    }
}
