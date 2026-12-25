import LeafspanShared
import PDFKit
import SwiftUI

enum IPadPDFJumpResolution: Equatable {
    case matchedAnchor(page: Int)
    case movedFallback(page: Int)
    case pageOnly(page: Int)
    case invalidPage(requestedPage: Int)
}

enum IPadPDFAnchorHelper {
    static func sourceAnchor(
        for page: PDFPage,
        bounds: CGRect,
        pageNumber: Int
    ) -> LeafspanPDFSourceAnchor? {
        guard pageNumber > 0,
              bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 1, bounds.height > 1 else {
            return nil
        }
        let pageBounds = page.bounds(for: .cropBox)
        guard pageBounds.width.isFinite, pageBounds.height.isFinite,
              pageBounds.width > 0, pageBounds.height > 0 else {
            return nil
        }
        let clipped = bounds.intersection(pageBounds)
        guard !clipped.isNull, !clipped.isEmpty,
              clipped.width > 0, clipped.height > 0 else {
            return nil
        }
        guard let selectedText = page.selection(for: clipped)?.string,
              let fingerprint = LeafspanPDFSourceAnchor.fingerprint(for: selectedText) else {
            return nil
        }
        let normX = max(0, min(1, (clipped.minX - pageBounds.minX) / pageBounds.width))
        let normY = max(0, min(1, (clipped.minY - pageBounds.minY) / pageBounds.height))
        let normW = min(1 - normX, clipped.width / pageBounds.width)
        let normH = min(1 - normY, clipped.height / pageBounds.height)
        guard normW > 0, normH > 0 else { return nil }
        return LeafspanPDFSourceAnchor(
            page: pageNumber,
            normalizedRects: [CGRect(x: normX, y: normY, width: normW, height: normH)],
            fingerprint: fingerprint
        )
    }

    static func resolveNavigationTarget(
        _ target: LeafspanPDFNavigationTarget,
        in document: PDFDocument
    ) -> (resolution: IPadPDFJumpResolution, selection: PDFSelection?) {
        guard target.page >= 1,
              target.page <= document.pageCount,
              let page = document.page(at: target.page - 1) else {
            return (.invalidPage(requestedPage: target.page), nil)
        }
        guard let anchor = target.anchor else {
            return (.pageOnly(page: target.page), nil)
        }
        let pageBounds = page.bounds(for: .cropBox)
        let selections = anchor.rects(in: pageBounds).compactMap { page.selection(for: $0) }
        guard selections.count == anchor.normalizedRects.count,
              let combined = selections.first else {
            return (.movedFallback(page: target.page), nil)
        }
        for selection in selections.dropFirst() {
            combined.add(selection)
        }
        guard let resolvedText = combined.string,
              anchor.matches(text: resolvedText) else {
            return (.movedFallback(page: target.page), nil)
        }
        combined.color = UIColor.systemYellow.withAlphaComponent(0.45)
        return (.matchedAnchor(page: target.page), combined)
    }

    @MainActor
    static func resolveStudyNoteJump(
        for link: URL,
        pdfURL: URL,
        studyNoteURL: URL?,
        workspaceRoot: URL?,
        workspace: IPadWorkspaceCoordinator,
        document: PDFDocument?
    ) -> (page: Int, selection: PDFSelection?, resolution: IPadPDFJumpResolution)? {
        guard let target = IPadPDFDocumentHelpers.matchingStudyNotePDFTarget(
            for: link,
            pdfURL: pdfURL,
            studyNoteURL: studyNoteURL,
            workspaceRoot: workspaceRoot,
            workspace: workspace
        ) else { return nil }
        guard let document else {
            let page = max(1, target.page)
            return (page, nil, .pageOnly(page: page))
        }
        let resolved = resolveNavigationTarget(target, in: document)
        switch resolved.resolution {
        case .matchedAnchor(let page):
            return (page, resolved.selection, resolved.resolution)
        case .movedFallback(let page), .pageOnly(let page):
            return (page, nil, resolved.resolution)
        case .invalidPage:
            return (max(1, min(target.page, max(1, document.pageCount))), nil, resolved.resolution)
        }
    }

    static func bannerMessage(for resolution: IPadPDFJumpResolution) -> (message: String, symbolName: String, isWarning: Bool) {
        switch resolution {
        case .matchedAnchor(let page):
            return (
                String(format: String(localized: "Jumped to cited passage · p. %d"), page),
                "mappin.and.ellipse",
                false
            )
        case .movedFallback(let page):
            return (
                String(format: String(localized: "Cited passage moved · p. %d"), page),
                "exclamationmark.triangle",
                true
            )
        case .pageOnly(let page):
            return (
                String(format: String(localized: "Jumped to p. %d"), page),
                "arrow.turn.down.right",
                false
            )
        case .invalidPage(let requestedPage):
            return (
                String(format: String(localized: "Page %d is out of range"), requestedPage),
                "exclamationmark.triangle",
                true
            )
        }
    }
}

struct IPadPDFJumpPulseOverlay: View {
    let active: Bool

    var body: some View {
        if active {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Color.accentColor.opacity(0.65), lineWidth: 2.5)
                .padding(4)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }
}

struct IPadPDFJumpArrivalBanner: View {
    let message: String
    let symbolName: String
    let isWarning: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbolName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isWarning ? Color.orange : Color.accentColor)
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay(
            Capsule().strokeBorder(
                (isWarning ? Color.orange : Color.accentColor).opacity(0.28),
                lineWidth: 0.8
            )
        )
        .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
        .padding(.top, 12)
        .allowsHitTesting(false)
        .transition(.opacity.combined(with: .move(edge: .top)))
        .accessibilityIdentifier("leafspan.pdf.jumpBanner")
    }
}

struct IPadPDFJumpFeedbackModifier: ViewModifier {
    let url: URL
    let navigationToken: UInt64
    let resolution: IPadPDFJumpResolution?

    @State private var bannerInfo: (message: String, symbolName: String, isWarning: Bool)?
    @State private var jumpPulseActive = false
    @State private var feedbackTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .overlay {
                IPadPDFJumpPulseOverlay(active: jumpPulseActive)
            }
            .overlay(alignment: .top) {
                if let bannerInfo {
                    IPadPDFJumpArrivalBanner(
                        message: bannerInfo.message,
                        symbolName: bannerInfo.symbolName,
                        isWarning: bannerInfo.isWarning
                    )
                }
            }
            .animation(.easeOut(duration: 0.22), value: bannerInfo?.message)
            .animation(.easeOut(duration: 0.25), value: jumpPulseActive)
            .onChange(of: navigationToken) { _, newToken in
                guard newToken > 0, let resolution else { return }
                presentFeedback(for: resolution)
            }
            .onChange(of: url) { _, _ in
                feedbackTask?.cancel()
                feedbackTask = nil
                bannerInfo = nil
                jumpPulseActive = false
            }
            .onDisappear {
                feedbackTask?.cancel()
                feedbackTask = nil
            }
    }

    private func presentFeedback(for resolution: IPadPDFJumpResolution) {
        feedbackTask?.cancel()
        bannerInfo = IPadPDFAnchorHelper.bannerMessage(for: resolution)
        if case .invalidPage = resolution {
            jumpPulseActive = false
        } else {
            jumpPulseActive = true
        }
        feedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            jumpPulseActive = false
            try? await Task.sleep(for: .milliseconds(2000))
            guard !Task.isCancelled else { return }
            bannerInfo = nil
        }
    }
}

struct IPadPDFHighlightsPopoverContent: View {
    let document: PDFDocument
    let pdfURL: URL
    let workspaceRoot: URL?
    @ObservedObject var annotations: IPadPDFAnnotationSession
    @ObservedObject var highlightsFollowUp: IPadPDFHighlightsFollowUpController
    @Binding var currentPage: Int
    @Binding var showsPDFHighlights: Bool
    let isCompact: Bool
    let theme: IPadActiveTheme
    let onPresentNoteEditor: (IPadPDFNoteDraft, String) -> Void
    let onSave: (PDFDocument) -> Void
    let onQuoteToNote: (String, Int, LeafspanPDFSourceAnchor?) -> Void
    let onCopyAll: () -> Void

    var body: some View {
        IPadPDFHighlightsSheet(
            highlights: annotations.highlights,
            theme: theme,
            formatCitation: { item in
                let anchor = item.annotation.type == "Text"
                    ? nil
                    : IPadPDFAnchorHelper.sourceAnchor(
                        for: item.page,
                        bounds: item.annotation.bounds,
                        pageNumber: item.pageNumber
                    )
                return IPadPDFDocumentHelpers.formattedCitation(
                    url: pdfURL,
                    workspaceRoot: workspaceRoot,
                    excerpt: item.excerpt,
                    pageNumber: item.pageNumber,
                    anchor: anchor
                )
            },
            onSelectHighlight: { item in
                highlightsFollowUp.cancelPending()
                currentPage = item.pageNumber
                annotations.selectedAnnotation = IPadSelectedPDFAnnotation(
                    page: item.page,
                    annotation: item.annotation,
                    excerpt: item.excerpt
                )
                showsPDFHighlights = false
            },
            onEditNote: { item in
                highlightsFollowUp.requestNoteEdit(
                    for: item,
                    isCompact: isCompact,
                    dismissHighlights: { showsPDFHighlights = false },
                    presentNoteEditor: onPresentNoteEditor
                )
            },
            onQuoteToNote: { item in
                let anchor = item.annotation.type == "Text"
                    ? nil
                    : IPadPDFAnchorHelper.sourceAnchor(
                        for: item.page,
                        bounds: item.annotation.bounds,
                        pageNumber: item.pageNumber
                    )
                highlightsFollowUp.requestDeferredAction(
                    isCompact: isCompact,
                    dismissHighlights: { showsPDFHighlights = false },
                    perform: { onQuoteToNote(item.excerpt, item.pageNumber, anchor) }
                )
            },
            onDeleteHighlight: { item in
                annotations.removeAnnotation(
                    page: item.page,
                    annotation: item.annotation,
                    in: document,
                    onSave: onSave
                )
            },
            onCopyAll: {
                highlightsFollowUp.requestDeferredAction(
                    isCompact: isCompact,
                    dismissHighlights: { showsPDFHighlights = false },
                    perform: onCopyAll
                )
            }
        )
    }
}

enum IPadPDFActionPillVisibilityPolicy {
    static func shouldShow(
        isCompact: Bool,
        isCompactHUDVisible: Bool,
        isPDFInkMode: Bool,
        isRegionExcerptMode: Bool,
        hasSelectedAnnotation: Bool,
        isSearchPresented: Bool,
        isHighlightsPresented: Bool,
        isOutlinePresented: Bool,
        isDictationPresented: Bool = false
    ) -> Bool {
        guard isCompact else { return true }
        return isCompactHUDVisible
            || isPDFInkMode
            || isRegionExcerptMode
            || hasSelectedAnnotation
            || isSearchPresented
            || isHighlightsPresented
            || isOutlinePresented
            || isDictationPresented
    }
}

enum IPadPDFModalKind: Equatable {
    case outline
    case highlights
    case search
    case dictation
}

enum IPadPDFModalCoordinationPolicy {
    static func clearCompetingModals(
        for active: IPadPDFModalKind,
        isOutlinePresented: inout Bool,
        showsHighlights: inout Bool,
        showsSearch: inout Bool,
        showsDictation: inout Bool
    ) {
        if active != .outline && isOutlinePresented { isOutlinePresented = false }
        if active != .highlights && showsHighlights { showsHighlights = false }
        if active != .search && showsSearch { showsSearch = false }
        if active != .dictation && showsDictation { showsDictation = false }
    }

    static func resetAll(
        showsHighlights: inout Bool,
        showsSearch: inout Bool,
        showsDictation: inout Bool
    ) {
        showsHighlights = false
        showsSearch = false
        showsDictation = false
    }
}
