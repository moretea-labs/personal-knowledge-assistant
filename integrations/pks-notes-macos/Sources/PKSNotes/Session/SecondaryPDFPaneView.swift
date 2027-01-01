import PDFKit
import SwiftUI
import LeafspanShared

enum SecondaryPDFLoadPhase {
    case loading(isDownloading: Bool)
    case loaded(url: URL, document: PDFDocument)
    case failed(url: URL, failure: PDFDocumentLoadFailure)

    func resolvedForDisplay(activeURL: URL) -> SecondaryPDFLoadPhase {
        let standardized = activeURL.standardizedFileURL
        switch self {
        case .loading:
            return self
        case .loaded(let url, _), .failed(let url, _):
            return url.standardizedFileURL == standardized ? self : .loading(isDownloading: false)
        }
    }

    static func phase(
        for result: Result<PDFDocument, PDFDocumentLoadFailure>,
        url: URL,
        isTaskCancelled: Bool
    ) -> SecondaryPDFLoadPhase? {
        guard !isTaskCancelled else { return nil }
        let standardized = url.standardizedFileURL
        switch result {
        case .success(let document):
            return .loaded(url: standardized, document: document)
        case .failure(let failure):
            if failure == .cancelled {
                return nil
            }
            return .failed(url: standardized, failure: failure)
        }
    }

    @MainActor
    static func runLoad(
        url: URL,
        isCloudPlaceholder: (URL) -> Bool = {
            WorkspaceFiles.isDataless($0) || LeafspanCloudFileInspector.hasEvictedPlaceholder(at: $0)
        },
        load: (URL) async -> Result<PDFDocument, PDFDocumentLoadFailure> = {
            await PDFDocumentLoading.load($0)
        },
        onPhase: (SecondaryPDFLoadPhase) -> Void
    ) async {
        let standardized = url.standardizedFileURL
        onPhase(.loading(isDownloading: isCloudPlaceholder(standardized)))
        let result = await load(standardized)
        if let next = phase(for: result, url: standardized, isTaskCancelled: Task.isCancelled) {
            onPhase(next)
        }
    }
}

/// Hosts loading, iCloud hydration, failure recovery, and PDFKit rendering for
/// PDFs opened in the macOS trailing split pane.
struct SecondaryPDFPaneView: View {
    let url: URL
    let language: AppLanguage
    var controller: PDFReaderController? = nil
    var requestedPage: Int? = nil
    var requestedAnchor: PDFSourceAnchor? = nil
    var navigationSequence: Int = 0
    var isActive: Bool = false
    var onActivate: (() -> Void)? = nil

    @State private var phase: SecondaryPDFLoadPhase = .loading(isDownloading: false)
    @State private var reloadToken: UInt64 = 0
    @State private var showingPDFExportCenter = false
    @State private var pdfExportToast: String?

    var body: some View {
        let standardized = url.standardizedFileURL
        Group {
            switch phase.resolvedForDisplay(activeURL: standardized) {
            case .loaded(_, let document):
                StandaloneSecondaryPDFView(
                    url: standardized,
                    document: document,
                    controller: controller,
                    requestedPage: requestedPage,
                    requestedAnchor: requestedAnchor,
                    navigationSequence: navigationSequence,
                    onActivate: onActivate
                )
                .modifier(
                    MacPDFJumpFeedbackModifier(
                        url: standardized,
                        navigationSequence: UInt64(max(0, navigationSequence)),
                        requestedPage: requestedPage,
                        requestedAnchor: requestedAnchor,
                        invalidRequestedSelection: controller?.invalidRequestedSelection ?? false,
                        invalidRequestedPage: controller?.invalidRequestedPage,
                        citedPageCounts: controller?.citedPageCounts ?? [:],
                        language: language
                    )
                )
                .modifier(MacPDFExportPresenter(
                    url: standardized,
                    document: document,
                    currentPageIndex: controller?.currentPageIndex ?? 0,
                    isActive: isActive,
                    isInKeyWindow: controller?.isInKeyWindow ?? true,
                    language: language,
                    isPresented: $showingPDFExportCenter,
                    statusToast: $pdfExportToast
                ))
                .overlay(alignment: .bottom) {
                    if let toast = pdfExportToast { MacPDFRegionExcerptToast(message: toast) }
                }
            case .failed(_, let failure):
                MacPDFUnavailableView(
                    url: standardized,
                    loadFailureMessage: failure.message,
                    isCloudUnavailable: failure == .cloudUnavailable,
                    language: language,
                    onReload: { reloadToken &+= 1 }
                )
                .accessibilityIdentifier("pks-secondary-pdf-unavailable")
            case .loading(let isDownloading):
                ProgressView(language.text(isDownloading ? "Downloading PDF…" : "Opening PDF…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("pks-secondary-pdf-loading")
            }
        }
        .task(id: "\(standardized.path)#\(reloadToken)") {
            await SecondaryPDFLoadPhase.runLoad(url: standardized) { nextPhase in
                phase = nextPhase
            }
        }
    }
}
