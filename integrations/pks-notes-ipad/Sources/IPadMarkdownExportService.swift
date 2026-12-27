import Foundation
import LeafspanShared
import UIKit
import WebKit

enum IPadMarkdownExportFormat: String, CaseIterable, Identifiable, Sendable {
    case pdf
    case html

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pdf:
            return String(localized: "PDF")
        case .html:
            return String(localized: "HTML")
        }
    }

    var subtitle: String {
        switch self {
        case .pdf:
            return String(localized: "Renders formatted Markdown, tables, math, and diagrams into a print-ready PDF.")
        case .html:
            return String(localized: "Saves a standalone HTML file with embedded styles and offline rich assets.")
        }
    }
}

enum IPadMarkdownExportError: LocalizedError, Equatable {
    case unreadableDocument
    case emptyPDFOutput
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .unreadableDocument:
            return String(localized: "Could not read this Markdown document.")
        case .emptyPDFOutput:
            return String(localized: "Could not render PDF output for this document.")
        case .writeFailed:
            return String(localized: "Could not create export file.")
        }
    }
}

/// Renders Leafspan Markdown into standalone HTML, print-ready PDF, or AirPrint on iPadOS/iOS
/// using `LeafspanMarkdownHTMLExporter` and bundled offline KaTeX/Mermaid assets.
@MainActor
final class IPadMarkdownExportService: NSObject, WKNavigationDelegate {
    static let shared = IPadMarkdownExportService()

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
        cancelActiveWork()

        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        let view = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 794, height: 1123),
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

        let pdfData = try await view.pdf(configuration: WKPDFConfiguration())
        guard !pdfData.isEmpty else {
            throw IPadMarkdownExportError.emptyPDFOutput
        }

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
