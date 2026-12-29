import AppKit
import Foundation
import LeafspanShared
import UniformTypeIdentifiers
import WebKit

/// Renders Leafspan Markdown into standalone HTML, print-ready PDF, or native macOS Print dialog
/// using the bundled offline KaTeX/Mermaid assets and active reading theme.
@MainActor
final class MarkdownDocumentExporter: NSObject, WKNavigationDelegate {
    static let shared = MarkdownDocumentExporter()

    private enum PendingAction {
        case pdf(destinationURL: URL, onComplete: (Result<URL, Error>) -> Void)
        case print(window: NSWindow?, onComplete: (Result<Void, Error>) -> Void)
    }

    private var webView: WKWebView?
    private var pendingAction: PendingAction?
    private var activePrintOperation: NSPrintOperation?
    private var activePrintCompletion: ((Result<Void, Error>) -> Void)?
    private var readyPollTask: Task<Void, Never>?

    var hasActivePrintSessionForTesting: Bool {
        activePrintOperation != nil || activePrintCompletion != nil
    }

    func exportHTML(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil,
        language: AppLanguage = .current
    ) -> Result<URL, Error>? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = sanitizedBaseName(title: title, sourceURL: sourceURL) + ".html"
        panel.title = MarkdownExportCopy.exportHTMLPanelTitle(language)
        guard panel.runModal() == .OK, let destination = panel.url else {
            return nil
        }

        let html = LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: markdown,
            options: LeafspanMarkdownExportOptions(
                title: title,
                theme: theme,
                isDark: false,
                documentBaseURL: sourceURL,
                inlineRichAssets: true
            )
        )
        do {
            try LeafspanCoordinatedFileIO.coordinatedWrite(Data(html.utf8), to: destination)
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
        language: AppLanguage = .current,
        onComplete: @escaping (Result<URL, Error>) -> Void
    ) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = sanitizedBaseName(title: title, sourceURL: sourceURL) + ".pdf"
        panel.title = MarkdownExportCopy.exportPDFPanelTitle(language)
        guard panel.runModal() == .OK, let destination = panel.url else {
            return
        }

        loadForWebRender(
            markdown: markdown,
            title: title,
            sourceURL: sourceURL,
            theme: theme,
            action: .pdf(destinationURL: destination, onComplete: onComplete)
        )
    }

    func printMarkdown(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil,
        window: NSWindow? = nil,
        onComplete: @escaping (Result<Void, Error>) -> Void = { _ in }
    ) {
        let targetWindow = window ?? NSApp.keyWindow
        loadForWebRender(
            markdown: markdown,
            title: title,
            sourceURL: sourceURL,
            theme: theme,
            action: .print(window: targetWindow, onComplete: onComplete)
        )
    }

    private func loadForWebRender(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme?,
        action: PendingAction
    ) {
        readyPollTask?.cancel()
        readyPollTask = nil
        pendingAction = action

        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 794, height: 1123), configuration: config)
        view.navigationDelegate = self
        self.webView = view

        let html = Self.renderWebViewHTML(
            markdown: markdown,
            title: title,
            sourceURL: sourceURL,
            theme: theme
        )
        view.loadHTMLString(html, baseURL: LeafspanRichRenderAssets.directoryURL ?? sourceURL?.deletingLastPathComponent())
    }

    static func renderWebViewHTML(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil
    ) -> String {
        // Keep bundled KaTeX/Mermaid external via baseURL while inlining local note images.
        LeafspanMarkdownHTMLExporter.renderHTML(
            markdown: markdown,
            options: LeafspanMarkdownExportOptions(
                title: title,
                theme: theme,
                isDark: false,
                documentBaseURL: sourceURL,
                richAssetsDirectory: LeafspanRichRenderAssets.directoryURL,
                inlineRichAssets: false,
                inlineLocalImages: true
            )
        )
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            await self.waitForExportReadyAndExecute(webView: webView)
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            self.finishWithError(error)
        }
    }

    private func waitForExportReadyAndExecute(webView: WKWebView) async {
        readyPollTask?.cancel()
        readyPollTask = Task { @MainActor in
            // Poll briefly for offline KaTeX & Mermaid rendering to finish (max ~3 seconds).
            for _ in 0..<30 {
                if Task.isCancelled { return }
                let ready = (try? await webView.evaluateJavaScript("Boolean(window.__leafspanExportReady)")) as? Bool
                if ready == true {
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !Task.isCancelled else { return }
            executePendingAction(in: webView)
        }
    }

    private func executePendingAction(in webView: WKWebView) {
        guard let action = pendingAction else { return }
        pendingAction = nil

        switch action {
        case .pdf(let destinationURL, let onComplete):
            let pdfConfig = WKPDFConfiguration()
            webView.createPDF(configuration: pdfConfig) { [weak self] result in
                Task { @MainActor in
                    self?.webView = nil
                    switch result {
                    case .success(let data):
                        do {
                            try LeafspanCoordinatedFileIO.coordinatedWrite(data, to: destinationURL)
                            onComplete(.success(destinationURL))
                        } catch {
                            onComplete(.failure(error))
                        }
                    case .failure(let error):
                        onComplete(.failure(error))
                    }
                }
            }

        case .print(let window, let onComplete):
            let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo.shared
            printInfo.horizontalPagination = .fit
            printInfo.verticalPagination = .automatic
            printInfo.isHorizontallyCentered = true
            printInfo.isVerticallyCentered = false
            let operation = webView.printOperation(with: printInfo)
            operation.showsPrintPanel = true
            operation.showsProgressPanel = true
            if let window {
                // runModal(for:delegate:didRun:contextInfo:) returns immediately while the
                // print sheet stays open asynchronously; retain webView and operation until
                // printOperationDidRun fires so printing never reads a deallocated WKWebView.
                activePrintOperation = operation
                activePrintCompletion = onComplete
                operation.runModal(
                    for: window,
                    delegate: self,
                    didRun: #selector(printOperationDidRun(_:success:contextInfo:)),
                    contextInfo: nil
                )
            } else {
                operation.run()
                self.webView = nil
                onComplete(.success(()))
            }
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
        webView = nil
        completion?(.success(()))
    }

    private func finishWithError(_ error: Error) {
        guard let action = pendingAction else { return }
        pendingAction = nil
        webView = nil
        switch action {
        case .pdf(_, let onComplete):
            onComplete(.failure(error))
        case .print(_, let onComplete):
            onComplete(.failure(error))
        }
    }

    private func sanitizedBaseName(title: String, sourceURL: URL?) -> String {
        let candidate = sourceURL?.deletingPathExtension().lastPathComponent
            ?? title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = candidate
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Leafspan-Document" : cleaned
    }
}
