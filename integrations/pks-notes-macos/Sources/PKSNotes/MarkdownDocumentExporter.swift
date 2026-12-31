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
            destinationURL: destination,
            onComplete: onComplete
        )
    }

    func beginPDFExport(
        markdown: String,
        title: String,
        sourceURL: URL?,
        theme: LeafspanCommunityTheme? = nil,
        destinationURL: URL,
        onComplete: @escaping (Result<URL, Error>) -> Void
    ) {
        loadForWebRender(
            markdown: markdown,
            title: title,
            sourceURL: sourceURL,
            theme: theme,
            action: .pdf(destinationURL: destinationURL, onComplete: onComplete)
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
        action: PendingAction
    ) {
        cancelActiveRender()
        pendingAction = action

        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 794, height: 1123), configuration: config)
        view.navigationDelegate = self
        self.renderWebView = view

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

        case .print(let window, let onComplete):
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
        case .print(_, let onComplete):
            onComplete(.failure(error))
        }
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
