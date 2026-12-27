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
    case emptyPDFOutput
    case emptyPNGOutput
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .unreadableDocument:
            return String(localized: "Could not read this Markdown document.")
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
    static let defaultLongImageWidth: CGFloat = 794
    static let defaultLongImageScale: CGFloat = 2.0
    static let defaultLongImageMaxPixelHeight: CGFloat = 16_384

    private var webView: WKWebView?
    private var readyPollTask: Task<Void, Never>?
    private var navigationContinuation: CheckedContinuation<Void, Error>?
    private var didResumeNavigation = false

    static func sanitizedBaseName(title: String, sourceURL: URL?) -> String {
        let candidate = sourceURL?.deletingPathExtension().lastPathComponent
            ?? title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = candidate
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Leafspan-Document" : cleaned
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
                richAssetsDirectory: LeafspanRichRenderAssets.directoryURL,
                inlineRichAssets: true
            )
        )
    }

    static func exportHTML(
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
        let directory = outputDirectory ?? FileManager.default.temporaryDirectory
        let outputURL = directory.appendingPathComponent(
            sanitizedBaseName(title: title, sourceURL: sourceURL) + ".html"
        )
        try? FileManager.default.removeItem(at: outputURL)
        do {
            try html.write(to: outputURL, atomically: true, encoding: .utf8)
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

        let directory = outputDirectory ?? FileManager.default.temporaryDirectory
        let outputURL = directory.appendingPathComponent(
            Self.sanitizedBaseName(title: title, sourceURL: sourceURL) + ".pdf"
        )
        try? FileManager.default.removeItem(at: outputURL)
        do {
            try pdfData.write(to: outputURL, options: .atomic)
            return outputURL
        } catch {
            throw IPadMarkdownExportError.writeFailed
        }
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
        let backgroundColor = isDark
            ? UIColor(red: 0x11 / 255.0, green: 0x13 / 255.0, blue: 0x18 / 255.0, alpha: 1.0)
            : .white
        let pngData = try Self.rasterizePDFToLongPNG(
            pdfData: pdfData,
            scale: scale,
            maxPixelHeight: maxPixelHeight,
            backgroundColor: backgroundColor
        )

        let directory = outputDirectory ?? FileManager.default.temporaryDirectory
        let outputURL = directory.appendingPathComponent(
            Self.sanitizedBaseName(title: title, sourceURL: sourceURL) + ".png"
        )
        try? FileManager.default.removeItem(at: outputURL)
        do {
            try pngData.write(to: outputURL, options: .atomic)
            return outputURL
        } catch {
            throw IPadMarkdownExportError.writeFailed
        }
    }

    /// Rasterizes one or more PDF pages into a single continuous top-to-bottom PNG image,
    /// clamping scale when needed so the output stays within `maxPixelHeight`.
    static func rasterizePDFToLongPNG(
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

        var pages: [(page: CGPDFPage, rect: CGRect)] = []
        pages.reserveCapacity(document.numberOfPages)
        var totalWidth: CGFloat = 0
        var totalHeight: CGFloat = 0

        for index in 1...document.numberOfPages {
            guard let page = document.page(at: index) else { continue }
            let box = page.getBoxRect(.mediaBox)
            let pageWidth = max(1, abs(box.width))
            let pageHeight = max(1, abs(box.height))
            pages.append((page: page, rect: CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)))
            totalWidth = max(totalWidth, pageWidth)
            totalHeight += pageHeight
        }

        guard !pages.isEmpty, totalWidth > 0, totalHeight > 0 else {
            throw IPadMarkdownExportError.emptyPNGOutput
        }

        var effectiveScale = max(1.0, scale)
        if totalHeight * effectiveScale > maxPixelHeight {
            effectiveScale = max(0.25, maxPixelHeight / totalHeight)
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
                let offsetX = (totalWidth - entry.rect.width) / 2.0
                cgContext.saveGState()
                cgContext.translateBy(x: offsetX, y: currentY + entry.rect.height)
                cgContext.scaleBy(x: 1.0, y: -1.0)
                cgContext.drawPDFPage(entry.page)
                cgContext.restoreGState()
                currentY += entry.rect.height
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
        cancelActiveWork()

        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        let view = WKWebView(
            frame: CGRect(x: 0, y: 0, width: Self.defaultLongImageWidth, height: 1123),
            configuration: config
        )
        view.navigationDelegate = self
        self.webView = view

        defer {
            cancelActiveWork()
        }

        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: markdown,
            options: LeafspanMarkdownExportOptions(
                title: title,
                theme: theme,
                isDark: isDark,
                documentBaseURL: sourceURL,
                richAssetsDirectory: LeafspanRichRenderAssets.directoryURL,
                inlineRichAssets: false
            )
        )
        let baseURL = LeafspanRichRenderAssets.directoryURL ?? sourceURL?.deletingLastPathComponent()

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.navigationContinuation = continuation
            self.didResumeNavigation = false
            view.loadHTMLString(html, baseURL: baseURL)
        }

        // Poll briefly for offline KaTeX & Mermaid rendering to finish (max ~3 seconds).
        await waitForExportReady(in: view)

        let pdfConfiguration = WKPDFConfiguration()
        if continuousSinglePage {
            let measuredHeight = (try? await view.evaluateJavaScript(
                "Math.ceil(Math.max(document.body ? document.body.scrollHeight : 0, document.documentElement ? document.documentElement.scrollHeight : 0))"
            )) as? NSNumber
            let contentHeight = min(40_000, max(100, CGFloat(measuredHeight?.doubleValue ?? 1123)))
            view.frame = CGRect(x: 0, y: 0, width: Self.defaultLongImageWidth, height: contentHeight)
            pdfConfiguration.rect = CGRect(x: 0, y: 0, width: Self.defaultLongImageWidth, height: contentHeight)
        }

        let pdfData = try await view.pdf(configuration: pdfConfiguration)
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

    private func resumeNavigation(with result: Result<Void, Error>) {
        guard !didResumeNavigation, let continuation = navigationContinuation else { return }
        didResumeNavigation = true
        navigationContinuation = nil
        continuation.resume(with: result)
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
            self.resumeNavigation(with: .success(()))
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            self.resumeNavigation(with: .failure(error))
        }
    }

    nonisolated func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        Task { @MainActor in
            self.resumeNavigation(with: .failure(error))
        }
    }
}
